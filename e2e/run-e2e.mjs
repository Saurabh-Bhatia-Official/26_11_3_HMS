import { spawn, spawnSync } from 'node:child_process';
import { createServer } from 'node:net';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const e2eDirectory = path.dirname(fileURLToPath(import.meta.url));
const playwrightCli = path.join(
  e2eDirectory,
  'node_modules',
  '@playwright',
  'test',
  'cli.js',
);
const databaseName = 'caresync_e2e';
const databaseUser = 'caresync';
const databasePassword = 'caresync_e2e_only';
const containerName = `caresync-e2e-${randomUUID().slice(0, 8)}`;
let containerStarted = false;

function runDocker(args, { allowFailure = false } = {}) {
  const result = spawnSync('docker', args, {
    encoding: 'utf8',
    windowsHide: true,
  });
  if (result.error) {
    if (allowFailure) {
      return {
        status: null,
        stdout: '',
        stderr: result.error.message,
      };
    }
    throw new Error(`Could not run Docker: ${result.error.message}`);
  }
  if (!allowFailure && result.status !== 0) {
    throw new Error(
      `docker ${args.join(' ')} failed (${result.status}):\n${result.stderr || result.stdout}`,
    );
  }
  return result;
}

async function findFreePort() {
  const server = createServer();
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  const address = server.address();
  if (!address || typeof address === 'string') {
    throw new Error('Could not allocate a local test port.');
  }
  await new Promise((resolve, reject) =>
    server.close((error) => (error ? reject(error) : resolve())),
  );
  return String(address.port);
}

function delay(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

async function startDatabase() {
  runDocker([
    'run',
    '--detach',
    '--name',
    containerName,
    '--publish',
    '127.0.0.1::5432',
    '--env',
    `POSTGRES_DB=${databaseName}`,
    '--env',
    `POSTGRES_USER=${databaseUser}`,
    '--env',
    `POSTGRES_PASSWORD=${databasePassword}`,
    'postgres:16-alpine',
  ]);
  containerStarted = true;

  const publishedPort = runDocker([
    'port',
    containerName,
    '5432/tcp',
  ]).stdout.match(/:(\d+)\s*$/m)?.[1];
  if (!publishedPort) {
    throw new Error('Docker did not publish the PostgreSQL port.');
  }

  for (let attempt = 0; attempt < 120; attempt += 1) {
    const readiness = runDocker(
      ['exec', containerName, 'pg_isready', '-U', databaseUser, '-d', databaseName],
      { allowFailure: true },
    );
    if (readiness.status === 0) {
      return `jdbc:postgresql://127.0.0.1:${publishedPort}/${databaseName}`;
    }
    await delay(500);
  }

  const logs = runDocker(['logs', containerName], { allowFailure: true });
  throw new Error(
    `PostgreSQL did not become ready in 60 seconds.\n${logs.stdout}\n${logs.stderr}`,
  );
}

function startPlaywright(environment) {
  return new Promise((resolve, reject) => {
    const child = spawn(
      process.execPath,
      [playwrightCli, 'test', ...process.argv.slice(2)],
      {
      cwd: e2eDirectory,
      env: environment,
      stdio: 'inherit',
      windowsHide: true,
      },
    );
    child.once('error', reject);
    child.once('exit', (code, signal) =>
      resolve(code ?? (signal ? 1 : 0)),
    );

    for (const signal of ['SIGINT', 'SIGTERM']) {
      process.once(signal, () => child.kill(signal));
    }
  });
}

async function main() {
  const environment = { ...process.env };

  if (environment.E2E_USE_EXTERNAL_DB === 'true') {
    if (
      !environment.SPRING_DATASOURCE_URL ||
      !environment.SPRING_DATASOURCE_USERNAME ||
      !environment.SPRING_DATASOURCE_PASSWORD
    ) {
      throw new Error(
        'External database mode requires SPRING_DATASOURCE_URL, SPRING_DATASOURCE_USERNAME, and SPRING_DATASOURCE_PASSWORD.',
      );
    }
    environment.E2E_DATABASE_PROFILE ??= 'postgres';
  } else {
    const dockerInfo = runDocker(
      ['info', '--format', '{{.ServerVersion}}'],
      { allowFailure: true },
    );
    if (dockerInfo.status === 0 && dockerInfo.stdout.trim()) {
      environment.SPRING_DATASOURCE_URL = await startDatabase();
      environment.SPRING_DATASOURCE_USERNAME = databaseUser;
      environment.SPRING_DATASOURCE_PASSWORD = databasePassword;
      environment.E2E_DATABASE_PROFILE = 'postgres';
    } else {
      const reason =
        dockerInfo.stderr.trim() ||
        dockerInfo.stdout.trim() ||
        'docker info returned no server version';
      console.warn(
        `Docker is unavailable (${reason}); using the isolated H2 test profile locally. CI runs PostgreSQL.`,
      );
      delete environment.SPRING_DATASOURCE_URL;
      delete environment.SPRING_DATASOURCE_USERNAME;
      delete environment.SPRING_DATASOURCE_PASSWORD;
      environment.E2E_DATABASE_PROFILE = 'test';
      environment.SPRING_DATASOURCE_URL =
        'jdbc:h2:mem:caresync_e2e;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE';
      environment.SPRING_DATASOURCE_USERNAME = 'sa';
      environment.SPRING_DATASOURCE_PASSWORD = '';
      environment.SPRING_DATASOURCE_DRIVER_CLASS_NAME = 'org.h2.Driver';
      environment.SPRING_JPA_DATABASE_PLATFORM = 'org.hibernate.dialect.H2Dialect';
      environment.SPRING_JPA_HIBERNATE_DDL_AUTO = 'create-drop';
      environment.SPRING_FLYWAY_ENABLED = 'false';
    }
  }

  environment.E2E_API_PORT ??= await findFreePort();
  environment.E2E_WEB_PORT ??= await findFreePort();
  environment.CARESYNC_SYNC_ENABLED = 'false';
  environment.CARESYNC_JWT_SECRET =
    'E2E-only-not-a-real-secret-key-1234567890';

  return await startPlaywright(environment);
}

try {
  process.exitCode = await main();
} catch (error) {
  console.error(error);
  process.exitCode = 1;
} finally {
  if (containerStarted) {
    const cleanup = runDocker(['rm', '--force', containerName], {
      allowFailure: true,
    });
    if (cleanup.status !== 0) {
      console.error(
        `Could not remove temporary PostgreSQL container ${containerName}:\n${cleanup.stderr || cleanup.stdout}`,
      );
      process.exitCode = 1;
    }
  }
}
