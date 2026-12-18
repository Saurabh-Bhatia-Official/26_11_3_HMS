# CareSync QA Phase 2 — Build and Baseline Testing

Date: 2026-11-30  
Branch: `trupti-2`

## Scope and safety

Phase 2 verification only. No application source or existing test assertions were changed. No database connection or migration was executed. Backend test configuration inspected for the focused tests uses isolated in-memory H2; the SQLite persistence test uses an in-memory SQLite URL. No Neon or shared database was selected. Flutter Web output was directed to a new directory so the existing `build/web` output was not overwritten.

The pre-existing worktree was already dirty and remains preserved. See final `git status` in the task report; this phase added only this report and generated build output in `frontend/build/phase2-web-20261130`.

## Toolchain and environment

- Java/Javac: Oracle JDK 21.0.12.
- Maven used: installed Maven 3.9.16 at `C:\Users\trupt\Downloads\apache-maven-3.9.16-bin\apache-maven-3.9.16\bin\mvn.cmd`.
- Maven local repository: `C:\Users\trupt\.m2\repository`.
- `backend/mvnw.cmd` could not start its configured Maven 3.10.0 distribution; Maven 3.9.16 was invoked directly.
- Test profile defaults to `jdbc:h2:mem:caresync_test`, `ddl-auto=create-drop`, Flyway disabled. `HospitalManagementControllerTests` also supplies an H2 in-memory datasource override. No shared database was used.
- Flutter SDK: 3.47.6; Dart SDK: 3.13.5. Flutter commands initially could not access the SDK lockfile under the SDK installation outside the workspace. The requested analyzer/test/build commands were subsequently run using the installed SDK with the required SDK file access; no system configuration was changed.

## Backend results

| Command | Exit | Result |
|---|---:|---|
| Maven 3.9.16, offline, existing repo, `-DskipTests compile` with isolated output settings | 0 | The first attempt said “Nothing to compile”; not counted as a fresh compile. |
| Maven 3.9.16, offline, isolated class output, `-DskipTests compile` | 1 | Javac attempted 258 main sources, then Maven compiler failed on `C:\Users\trupt\.m2\repository\org\springframework\spring-orm\7.0.10\spring-orm-7.0.10.jar`. No source diagnostic was emitted; the failure is an archive access/compiler-environment failure. |
| Maven 3.9.16, offline, isolated output, `test-compile` | 1 | Main compilation stopped on the same `spring-orm-7.0.10.jar` failure; test-source compilation did not begin. |
| Maven 3.9.16, offline, isolated output, focused `HospitalManagementControllerTests#approvalIsPlatformAdminOnlyAndAllocatesUniqueTwelveDigitId` | 1 | Main compilation stopped on the same archive failure. Zero tests executed. |
| Complete Maven suite | Not run | Blocked before test compilation by the same main-source compiler failure. No current-suite results are claimed. |

The archived SQL test issue was inspected. `AuthMigrationTests.archivedHardeningScriptPreservesExistingAuthRows` loads `db/migration-archive/auth_security_hardening.sql.reference`, but that resource is absent from test resources and is not tracked at that path. The versioned migration test separately runs V1–V4 against a uniquely named in-memory H2 database. Neither test was executed in this phase because test compilation was blocked. The missing resource was not restored or changed.

The bed-route mismatch remains inspection-only: Flutter sync calls `/api/admissions/beds` and `/api/admissions/beds/{bedNo}`; the backend controller is mapped to `/api/v1/facilities/beds` and UUID routes. No compatibility change was made.

## Flutter results

| Command | Exit | Result |
|---|---:|---|
| `dart pub deps --style=compact` | 1 | Dependency graph printed (Flutter 3.47.6 / Dart 3.13.5), then Dart could not delete its analytics log under the user profile (`PathAccessException: Access is denied`). Flutter test/build runs below confirmed the project dependencies were usable. |
| `flutter analyze --no-pub` | 1 | Completed. 80 issues: 0 errors, 23 warnings, 57 infos. Includes the deprecated legacy analyzer-plugin setting and existing lint findings. |
| `flutter test --no-pub test/unit/database test/unit/auth test/unit/data test/integration` | 1 | 94 tests: 86 passed, 8 failed, 0 skipped. All 8 failures were in `test/unit/auth/login_test.dart`; demo/local-login expectations received the remote “Invalid username or password for the selected hospital.” response. Database, API, synchronization, and file-backed Drift-upgrade cases in this run passed. |
| `flutter build web --release --no-pub --output=C:\Users\trupt\26_11_3_HMS2\frontend\build\phase2-web-20261130` | 0 | Release bundle built in 182.1 seconds. Wasm dry-run reported unsupported web interop imports from `flutter_secure_storage_web`; the standard JavaScript Web release build succeeded. A Cupertino icon-font warning was also printed. |

The first Flutter invocations stalled while the SDK lockfile was inaccessible from the restricted process. Running with access to the existing SDK lockfile allowed the analyzer, tests, and build to proceed. No source edits were made to address the eight authentication-test failures or analyzer warnings.

## Baseline interpretation and next actions

Fresh backend test results remain blocked: compile failed before tests could execute. Do not infer test outcomes from old Surefire XML. The Flutter baseline is mixed: database/API/sync tests and Web release succeeded, while eight login tests failed and analysis reported warnings/infos. The next safe step is to diagnose the `spring-orm` archive-access failure and rerun a fresh backend compile; then compile tests and run the focused hospital test, followed by the complete backend suite. Separately investigate the eight login expectations and analyzer issues without weakening assertions. Do not connect to Neon or execute migrations as part of that work.
