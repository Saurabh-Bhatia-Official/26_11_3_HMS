# Runtime Validation Report

**Generated**: 2026-12-10T17:30:41+05:30  
**Target**: `C:\Users\trupt\26_11_3_HMS2`

## Summary

| Step | Status | Exit Code | Details |
|---|---|---:|---|
| Startup | PASS | 0 | Backend health endpoint and Flutter web server became ready through Playwright webServer setup. |
| Integration | UNVERIFIED | N/A | No separate non-browser integration suite was run. Browser tests exercised registration/login APIs and read persisted hospital data back. |
| E2E | PASS | 0 | `npm --prefix e2e run e2e`: 3 tests passed, 0 failed. |

**Overall**: PASS for the tested onboarding journeys. Standalone integration testing and PostgreSQL-specific behavior were not verified locally.

## Environment and Verdict

```text
environment:
  docker: UNAVAILABLE — the E2E runner could not spawn a usable Docker CLI (`spawnSync docker ENOENT`); its local fallback selected H2.
  node: AVAILABLE — v22.23.3
  playwright: AVAILABLE — Chromium browser tests completed successfully.
  infra-tier: FALLBACK(embedded/in-memory) — local E2E used the isolated H2 test profile.
  browser-tier: PRIMARY(Playwright) — all three browser journeys ran.
startup: PASS — Playwright started Spring Boot and Flutter Web; backend readiness was /actuator/health.
integration: UNVERIFIED — exit_code: N/A; no separate non-browser integration suite was run. The browser tests did exercise API registration/login and persistence read-back.
e2e: PASS — exit_code: 0; passed: 3, failed: 0; registration, validation/auth failure, hospital ID uniqueness, login, and persistence journeys.
overall: PASS — all requested browser E2E journeys passed; local database coverage is H2 only.
```

## Test Evidence

- Full suite: `npm --prefix e2e run e2e` — exit code 0; 3 passed, 0 failed.
- Focused registration journey: `npm run e2e -- --grep "registers a hospital"` from `e2e` — exit code 0; 1 passed.
- Playwright HTML report: `e2e/playwright-report/index.html`
- The login failure path intentionally received HTTP 401 before a subsequent valid login.

## Coverage and Gaps

- Verified hospital registration, generated 12-digit ID format, super-admin creation, invalid credentials rejection, successful sign-in, hospital lookup persistence, required-field/password validation, and unique IDs for concurrent registrations.
- Docker/PostgreSQL could not be exercised locally. The E2E workflow is configured to run with PostgreSQL in CI; that CI run was not part of this validation.
- H2 does not verify PostgreSQL/Flyway behavior or PostgreSQL-specific SQL semantics.
- No separate backend integration test suite was run.
