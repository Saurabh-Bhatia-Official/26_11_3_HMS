import { defineConfig } from '@playwright/test';

const apiPort = process.env.E2E_API_PORT ?? '13223';
const webPort = process.env.E2E_WEB_PORT ?? '55101';
const databaseProfile = process.env.E2E_DATABASE_PROFILE ?? 'postgres';
const backendDirectory = '../backend';
const frontendDirectory = '../frontend';
const mavenWrapper =
  process.platform === 'win32' ? '.\\mvnw.cmd' : './mvnw';
const testClasspathOption =
  databaseProfile === 'test'
    ? ' "-Dspring-boot.run.useTestClasspath=true"'
    : '';

export default defineConfig({
  testDir: './tests',
  fullyParallel: true,
  forbidOnly: Boolean(process.env.CI),
  retries: 0,
  workers: 2,
  reporter: [
    ['list'],
    ['html', { outputFolder: 'playwright-report', open: 'never' }],
  ],
  timeout: 90_000,
  expect: { timeout: 15_000 },
  use: {
    baseURL: `http://127.0.0.1:${webPort}`,
    browserName: 'chromium',
    headless: true,
    viewport: { width: 1365, height: 1000 },
    screenshot: 'only-on-failure',
    trace: 'retain-on-failure',
  },
  webServer: [
    {
      command: `${mavenWrapper} spring-boot:run "-Dspring-boot.run.profiles=${databaseProfile}"${testClasspathOption} -DskipTests`,
      cwd: backendDirectory,
      url: `http://127.0.0.1:${apiPort}/actuator/health`,
      timeout: 240_000,
      reuseExistingServer: false,
      env: {
        ...process.env,
        SPRING_PROFILES_ACTIVE: databaseProfile,
        SERVER_PORT: apiPort,
        CARESYNC_SYNC_ENABLED: 'false',
        CARESYNC_CORS_ALLOWED_ORIGINS: `http://127.0.0.1:${webPort}`,
        CARESYNC_JWT_SECRET:
          process.env.CARESYNC_JWT_SECRET ??
          'E2E-only-not-a-real-secret-key-1234567890',
      },
    },
    {
      command: `flutter build web --release --dart-define=CARESYNC_E2E=true --dart-define=CARESYNC_API_BASE_URL=http://127.0.0.1:${apiPort} && flutter run -d web-server --release --web-hostname 127.0.0.1 --web-port ${webPort} --dart-define=CARESYNC_E2E=true --dart-define=CARESYNC_API_BASE_URL=http://127.0.0.1:${apiPort}`,
      cwd: frontendDirectory,
      url: `http://127.0.0.1:${webPort}`,
      timeout: 240_000,
      reuseExistingServer: false,
    },
  ],
});
