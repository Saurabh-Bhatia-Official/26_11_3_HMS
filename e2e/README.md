# Hospital onboarding E2E

This Playwright suite exercises hospital registration, initial Super Admin
provisioning and login, hospital persistence, and unique 12-digit hospital IDs
against the real Spring backend and PostgreSQL schema.

## Requirements

- Node.js 22+
- Java 21+
- Flutter (web support enabled)
- Docker running for local PostgreSQL (optional; H2 is used if Docker is unavailable)
- Chromium installed for Playwright

One-time setup from the repository root:

```powershell
npm ci --prefix e2e
npx --prefix e2e playwright install chromium
Set-Location frontend
flutter pub get
Set-Location ..
```

Run the complete flow from the repository root:

```powershell
npm --prefix e2e run e2e
```

The runner starts PostgreSQL 16 in a uniquely named temporary container when
Docker is usable. If Docker is unavailable, it explicitly reports that fact and
starts the backend with the isolated H2 `test` profile instead. In both cases,
it starts Flutter's web server, runs the same browser tests, and cleans up the
temporary database container when one was created. The local SQLite database
is not used. H2 fallback does not verify PostgreSQL/Flyway behavior.

CI runs the same `npm run e2e` script against a disposable PostgreSQL service.
Set `E2E_USE_EXTERNAL_DB=true` only when intentionally supplying an isolated
test database through `SPRING_DATASOURCE_URL`,
`SPRING_DATASOURCE_USERNAME`, and `SPRING_DATASOURCE_PASSWORD`.

The HTML report and failure traces are written to `playwright-report/` and
`test-results/`.
