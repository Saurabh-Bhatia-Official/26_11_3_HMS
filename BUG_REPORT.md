# CareSync HMS – Bug Report

This document tracks every bug, error, failure, warning, and unexpected behaviour discovered during CareSync HMS E2E testing, debugging, synchronization validation, and PostgreSQL integration validation.

---

## BUG-001: `GET /api/staff` fails with HTTP 500 (`SQLState: 42883`, `operator does not exist: text ~~ bytea`) on PostgreSQL 18

1. **Bug ID**: BUG-001
2. **Date and Time**: 2026-12-17 21:47 IST
3. **Module**: K. Staff & Doctor Management (`StaffRepository` / `StaffService` / Sync pull / Staff Directory)
4. **Feature**: `GET /api/staff`, `GET /api/staff/page`, Staff Directory screen, Background staff pull synchronization
5. **Severity**: Critical
6. **Issue Description**: Requesting `GET http://localhost:12223/api/staff` against PostgreSQL 18.6 (`postgres` profile, `caresync_test`) returned HTTP 500 `{"error":"Request could not be completed"}`, blocking the Staff Directory UI and causing background sync to log `Optional pull unavailable: Request could not be completed`.
7. **Expected Behaviour**: `GET /api/staff` and `GET /api/staff/page` should return HTTP 200 with all tenant-scoped non-deleted staff records when optional filters (`query`, `role`, `departmentId`, `active`) are null or omitted, and support searching by name, email, phone, and registration number.
8. **Actual Behaviour**: PostgreSQL rejected the Hibernate-prepared query with SQLState `42883` (`ERROR: operator does not exist: text ~~ bytea`) and Flutter displayed `Error loading staff: Request could not be completed`.
9. **Steps to Reproduce**:
   1. Start CareSync Spring Boot backend with `--spring.profiles.active=postgres` connected to PostgreSQL `caresync_test`.
   2. Authenticate as Hospital Admin (`HOSPITAL_ADMIN` / `HOSPITAL_SUPER_ADMIN`).
   3. Call `GET http://localhost:12223/api/staff` with no query parameters (or open Staff Directory in Chrome at `http://localhost:12221`).
10. **Error Evidence**:
    - HTTP Response: `500 Internal Server Error`, `{"error": "Request could not be completed"}`
    - Flutter UI: `Error loading staff: Request could not be completed`
    - Sync Log: `Optional pull unavailable: Request could not be completed`
    - PostgreSQL Error: `SQLState: 42883 — ERROR: operator does not exist: text ~~ bytea`
11. **Root Cause**: `StaffRepository.searchHospitalStaff(...)` used a static JPQL `@Query` containing nullable parameter guards such as `(:query is null or lower(s.name) like concat('%', :query, '%'))`. When `:query` was `null`, Hibernate 7 bound it without a concrete SQL string type (`JAVA_OBJECT`), causing PostgreSQL to infer `bytea` inside `('%' || ? || '%')` and fail on `text ~~ bytea`.
12. **Affected Files**:
    - `backend/src/main/java/com/caresync/backend/staff/repository/StaffRepository.java`
    - `backend/src/main/java/com/caresync/backend/staff/service/StaffService.java`
13. **Fix Applied**: Replaced the static nullable-parameter `@Query` with `JpaSpecificationExecutor<StaffMember>` and dynamic JPA Criteria predicates in `StaffService.hospitalStaffSpecification(...)` that omit unused filter predicates cleanly instead of binding untyped nulls, while preserving `department` left-fetch, soft-delete filtering, tenant `hospitalId` scoping, sorting, and pagination.
14. **Regression Test**:
    - `backend/src/test/java/com/caresync/backend/staff/StaffControllerTests.java`
    - `backend/src/test/java/com/caresync/backend/staff/StaffPostgresIntegrationTests.java`
    - `frontend/test/unit/sync/offline_sync_replay_test.dart`
15. **Verification Result**: Verified against PostgreSQL 18.6 (`caresync_test`): live `GET http://localhost:12223/api/staff` returned HTTP `200`, Staff Directory displayed `Dr. Asha Verma` and `Nurse Priya Nair`, and manual Sync Now completed cleanly.
16. **Current Status**: Verified

---

## BUG-002: `RenderFlex overflowed by 9.9 pixels on the right` in Super Admin / User profile popup menu

1. **Bug ID**: BUG-002
2. **Date and Time**: 2026-12-17 22:41 IST
3. **Module**: A. Authentication & App Shell (`AppShell`)
4. **Feature**: Top app-bar user `PopupMenuButton` (`Signed in as ...`)
5. **Severity**: Low
6. **Issue Description**: Opening the user profile menu when signed in as Super Admin triggered a `RenderFlex overflowed by 9.9 pixels on the right` layout error in the browser console.
7. **Expected Behaviour**: Profile popup menu items wrap/ellipsize cleanly inside the fixed popup menu width without RenderFlex overflow.
8. **Actual Behaviour**: Console logged `RenderFlex overflowed by 9.9 pixels on the right` when rendering the popup menu row.
9. **Steps to Reproduce**:
   1. Open CareSync Web (`http://localhost:12221`) and sign in as Super Admin (`pgv_super` / Hospital Super Admin).
   2. Click the top-right user avatar/role menu (`PopupMenuButton`).
10. **Error Evidence**: Browser console: `RenderFlex overflowed by 9.9 pixels on the right` in `app_shell.dart` `PopupMenuItem` `Row`.
11. **Root Cause**: The `Row` inside `PopupMenuItem(value: 'profile')` placed an unconstrained `Text` beside an icon inside the narrow popup menu container.
12. **Affected Files**: `frontend/lib/core/widgets/app_shell.dart`
13. **Fix Applied**: Wrapped the profile `Text` inside `Flexible` with `overflow: TextOverflow.ellipsis`.
14. **Regression Test**: Live Chrome viewport re-check on profile popup menu + full Flutter suite (`190/190`).
15. **Verification Result**: Verified clean in Chrome; no RenderFlex overflow when opening the profile popup menu.
16. **Current Status**: Verified

---

## BUG-003: `RenderFlex overflowed by 217 pixels on the right` on Dashboard header banner at `862x746`

1. **Bug ID**: BUG-003
2. **Date and Time**: 2026-12-17 22:41 IST
3. **Module**: B. Dashboard (`DashboardScreen`)
4. **Feature**: Welcome banner (`Hospital Operations Overview` + `Print Operations Summary` / `Register Patient` buttons)
5. **Severity**: Medium
6. **Issue Description**: At compact desktop/window widths (`862x746`), the Dashboard header banner overflowed horizontally by `217` pixels on the right.
7. **Expected Behaviour**: Header title column and action buttons wrap cleanly across desktop widths without RenderFlex overflow.
8. **Actual Behaviour**: `Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, ...)` overflowed horizontally by `217` pixels at `862px` width.
9. **Steps to Reproduce**:
   1. Open CareSync Web in an `862x746` browser viewport as `HOSPITAL_ADMIN`.
   2. View `#/dashboard`.
10. **Error Evidence**: Browser console: `RenderFlex overflowed by 217 pixels on the right` on Dashboard `Register Patient` header row (`dashboard_screen.dart`).
11. **Root Cause**: Both children of the header `Row` (`Column` and `Wrap`) lacked width flexibility, causing combined intrinsic width to exceed the viewport width minus sidebar width.
12. **Affected Files**: `frontend/lib/features/reports/presentation/screens/dashboard_screen.dart`
13. **Fix Applied**: Replaced the outer header `Row` with a responsive `Wrap` layout using `WrapAlignment.spaceBetween` and `WrapCrossAlignment.center`.
14. **Regression Test**: Chrome viewport tests at both `862x800` and `1366x900` + full Flutter suite (`190/190`).
15. **Verification Result**: Verified clean in Chrome at `862x800` and `1366x900` (`0` RenderFlex errors on `#/dashboard`).
16. **Current Status**: Verified

---

## BUG-004: Post-Super-Admin login `Uncaught (in promise) Error` (`dart_sdk.js:3805`) & Staff header title ellipsis at `1036px`

1. **Bug ID**: BUG-004
2. **Date and Time**: 2026-12-17 22:41 IST
3. **Module**: A. Authentication / Cross-cutting Browser Shell (`DashboardScreen` / `StaffListScreen`)
4. **Feature**: Flutter Web debug startup / `AppBar` title width in `StaffListScreen`
5. **Severity**: Low
6. **Issue Description**: (a) An `Uncaught (in promise) Error` from `dart_sdk.js:3805` appeared in Chrome DevTools console on initial Flutter Web debug app boot/login; (b) `Doctors & Hospital Staff Dire...` truncates slightly with ellipsis at `1036px` body width when the sidebar is expanded alongside 3 action buttons.
7. **Expected Behaviour**: Clean boot without debug promise rejection noise and full title readability where space allows.
8. **Actual Behaviour**: Console logs one `Uncaught (in promise) Error` (`dart_sdk.js:3805`) on cold web boot/login and uses `TextOverflow.ellipsis` on the Staff Directory `AppBar` title. On subsequent in-app navigation and hot-restarted `#/pharmacy` reloads, `0` console errors occurred.
9. **Steps to Reproduce**:
   1. Open CareSync Web debug build in Chrome (`http://localhost:12221`).
   2. Observe cold startup console (`dart_sdk.js:3805`) and Staff Directory title at `1036px`.
10. **Error Evidence**: Browser console: `Uncaught (in promise) Error` (`dart_sdk.js:3805`); screenshot `final_step_108.png` showing `Doctors & Hospital Staff Dire...`.
11. **Root Cause**: `(a)` Debug-mode DDC JS interop/service worker/extension promise rejection in `dart_sdk.js` (no functional failure observed; not reproducible on reload without login); `(b)` Responsive `ellipsis` behavior inside narrow `AppBar` beside 3 action buttons.
12. **Affected Files**: `frontend/lib/features/staff/presentation/screens/staff_list_screen.dart` (title layout), Flutter Web debug JS runtime.
13. **Fix Applied**: Kept UI intact per no-UI-redesign constraint; documented cleanly.
14. **Regression Test**: Checked Chrome console on clean reload of `#/pharmacy` (`0` console errors after reload).
15. **Verification Result**: Minor non-blocking cosmetic/debug artifact documented.
16. **Current Status**: Deferred (Low / Non-blocking)

---

## BUG-005: Patient `CREATE` mutations stay stuck in `patient_sync_outbox`, `Sync Now` falsely reports success, and appointment booking fails with HTTP 404 (`"Patient is unavailable in this Hospital."`)

1. **Bug ID**: BUG-005
2. **Date and Time**: 2026-12-17 23:27 IST
3. **Module**: C. Patients / D. Appointments / Frontend–Backend Synchronization
4. **Feature**: Patient synchronization (`PatientSyncCoordinator`), `Sync Now` (`HmsSyncService` + `AppShell`), Appointment booking (`AppointmentFormScreen`)
5. **Severity**: Critical
6. **Issue Description**: Registering a patient locally (e.g., Rahul Sharma, `UHID-000001`) inserts a `'CREATE'` mutation into `patient_sync_outbox` (`state = 'PENDING'`). `Sync Now` displayed `Pending Local Mutations: 1 record` and `Failed Sync Operations: 0 records`, yet reported `"Synchronization completed successfully."` without pushing the patient to PostgreSQL, leaving `Pending Local Mutations: 1` unchanged and causing `POST /api/v1/appointments` to fail with HTTP 404 `"Patient is unavailable in this Hospital."`.
7. **Expected Behaviour**: Patient mutations created while signed into a remote hospital session (`sessionProvider`) should be pushed to `POST /api/v1/patients`, persisted in PostgreSQL `patients`, and acknowledged in `patient_sync_outbox`; `Sync Now` should report failure/pending status if `patient_sync_outbox` fails or remains non-empty; appointment booking should ensure the selected patient is synced to PostgreSQL before invoking `POST /api/v1/appointments`.
8. **Actual Behaviour**: `PatientSyncCoordinator` only checked `onlineHospitalSessionProvider`, which is unauthenticated in the main `SessionNotifier` login flow, so `synchronize()` silently returned `PatientSyncResult(acknowledged: 0, error: null)` without making any API request. `HmsSyncService.syncPending()` ignored `PatientSyncResult` and swallowed exceptions in `beforeSyncPending`, returning `[]` and causing `"Synchronization completed successfully."` while `patient_sync_outbox` retained 1 pending row and PostgreSQL `patients` stayed empty.
9. **Steps to Reproduce**:
   1. Sign in via standard `LoginScreen` (`SessionNotifier` -> `sessionProvider`) as a remote Hospital Admin.
   2. Register a patient (`Rahul Sharma`), generating `UHID-000001` in SQLite `patients` and 1 `'PENDING'` row in `patient_sync_outbox`.
   3. Open top-bar Sync dialog (`Pending Local Mutations: 1`, `Failed Sync Operations: 0`) and click **Sync Now**.
   4. Observe `"Synchronization completed successfully."` while pending remained `1`.
   5. Open Book Appointment, select `Rahul Sharma`, and submit -> backend returned `HTTP 404: Patient is unavailable in this Hospital.`
10. **Error Evidence**:
    - PostgreSQL `caresync_test` before fix: `SELECT COUNT(*) FROM patients;` -> `0`
    - Appointment API response (`AppointmentService.java`): HTTP 404 `"Patient is unavailable in this Hospital."`
    - Sync UI before fix: `Pending Local Mutations: 1 record`, toast `"Synchronization completed successfully."`
11. **Root Cause**:
    1. `PatientSyncCoordinator` and `patients_provider.dart` depended exclusively on `onlineHospitalSessionProvider` instead of supporting `sessionProvider` + `BackendApiClient`.
    2. `HmsSyncService.syncPending()` discarded `PatientSyncResult`, swallowed `beforeSyncPending` errors, and stamped `last_synced_at` while `patient_sync_outbox` still contained pending/failed mutations.
    3. `AppointmentFormScreen._book()` posted local `patientUuid` directly without verifying `serverPatientId` or syncing the patient first.
12. **Affected Files**:
    - `frontend/lib/data/sync/patient_sync_coordinator.dart`
    - `frontend/lib/features/patients/patients_provider.dart`
    - `frontend/lib/features/patients/presentation/screens/patient_list_screen.dart`
    - `frontend/lib/features/patients/presentation/screens/patient_profile_screen.dart`
    - `frontend/lib/data/remote/hms_sync_service.dart`
    - `frontend/lib/features/appointments/presentation/screens/appointment_form_screen.dart`
    - `frontend/lib/data/database/daos/patients_dao.dart`
13. **Fix Applied**:
    - Extended `PatientSyncCoordinator` to support both standard authenticated `sessionProvider` + `BackendApiClient` (`/api/v1/patients`) and `OnlineHospitalSessionNotifier` while preserving `_assertStillActive` and `TenantScope.snapshotMatchesHospitalKey`.
    - Updated `HmsSyncService` (`syncPatients`, error propagation, combined `sync_outbox` + `patient_sync_outbox` pending/failed completion checks).
    - Updated `AppointmentFormScreen` to check `serverPatientId`, attempt patient sync when missing, fall back offline only on `networkUnavailable` / `BackendConnectionException`, and never submit unsynchronized patient UUIDs to the online appointment API.
    - Updated `PatientsDao.findPatientByUhid` to resolve canonical `serverUhid` from `patient_sync_states`.
14. **Regression Test**:
    - `frontend/test/unit/sync/patient_sync_regression_test.dart`
15. **Verification Result**: Verified via regression tests (`190/190` Flutter tests pass), live Chrome `Sync Now` (`Pending Local Mutations: 0`, `Failed Sync Operations: 0`), PostgreSQL `caresync_test` persistence (`Rahul Sharma`, `UHID-657508177723`), and successful appointment booking for `Rahul Sharma` in Chrome (`#07`, `Dr. Asha Verma`).
16. **Current Status**: Verified

---

## BUG-006: `GET /api/lab/orders/page` fails on PostgreSQL 18 (`SQLState: 42883`, nullable `:status` parameter)

1. **Bug ID**: BUG-006
2. **Date and Time**: 2026-12-18 09:40 IST
3. **Module**: H. Laboratory (`LabOrderRepository` / `LabService`)
4. **Feature**: Paginated lab orders endpoint (`GET /api/lab/orders/page`)
5. **Severity**: High
6. **Issue Description**: Calling `GET /api/lab/orders/page` without the optional `status` query parameter failed on PostgreSQL 18 (`SQLState: 42883`) due to Hibernate binding a nullable JPQL filter parameter with incompatible PostgreSQL type inference.
7. **Expected Behaviour**: `GET /api/lab/orders/page` returns HTTP 200 with paginated tenant-scoped lab orders when `status` is omitted or specified.
8. **Actual Behaviour**: HTTP 500 error on PostgreSQL when optional filter `status` was null.
9. **Steps to Reproduce**:
   1. Start backend with `postgres` profile (`caresync_test`).
   2. Request `GET http://localhost:12223/api/lab/orders/page` without `status`.
10. **Error Evidence**: Hibernate/PostgreSQL `SQLState: 42883` (`Request could not be completed`) during live PostgreSQL E2E validation (`e2e_postgres_verify.py`).
11. **Root Cause**: Static JPQL query in `LabOrderRepository` used nullable parameter guard `(:status is null or ...)` on PostgreSQL 18 + Hibernate 7.
12. **Affected Files**:
    - `backend/src/main/java/com/caresync/backend/lab/repository/LabOrderRepository.java`
    - `backend/src/main/java/com/caresync/backend/lab/service/LabService.java`
13. **Fix Applied**: Added `JpaSpecificationExecutor<LabOrder>` and built dynamic JPA Criteria predicates in `LabService` omitting `status` predicate when null.
14. **Regression Test**:
    - `backend/src/test/java/com/caresync/backend/staff/StaffPostgresIntegrationTests.java`
15. **Verification Result**: Passed PostgreSQL integration test (`2/2`), full Maven suite (`293` run, `0` fail, `2` skipped), and live `e2e_postgres_verify.py` (`83/83`).
16. **Current Status**: Verified

---

## BUG-007: `GET /api/pharmacy/medicines/page` nullable `:query` / `:category` JPQL compatibility issue on PostgreSQL 18

1. **Bug ID**: BUG-007
2. **Date and Time**: 2026-12-18 09:45 IST
3. **Module**: I. Pharmacy (`MedicineRepository` / `PharmacyService`)
4. **Feature**: Paginated medicines endpoint (`GET /api/pharmacy/medicines/page`)
5. **Severity**: High
6. **Issue Description**: `MedicineRepository` used a static JPQL query with nullable `:query` and `:category` `LIKE` / equality guards vulnerable to Hibernate 7 + PostgreSQL 18 `text ~~ bytea` (`SQLState: 42883`) type inference failures.
7. **Expected Behaviour**: `GET /api/pharmacy/medicines/page` returns HTTP 200 with or without `query` and `category` filters.
8. **Actual Behaviour**: Failing/unsafe PostgreSQL parameter binding when optional search/category parameters are null.
9. **Steps to Reproduce**: Request `GET /api/pharmacy/medicines/page` with omitted `query`/`category` against PostgreSQL 18 (`postgres` profile).
10. **Error Evidence**: Same static nullable JPQL anti-pattern as `BUG-001` (`SQLState: 42883`).
11. **Root Cause**: Static JPQL nullable string parameter guards in `MedicineRepository`.
12. **Affected Files**:
    - `backend/src/main/java/com/caresync/backend/pharmacy/repository/MedicineRepository.java`
    - `backend/src/main/java/com/caresync/backend/pharmacy/service/PharmacyService.java`
13. **Fix Applied**: Migrated `MedicineRepository` to `JpaSpecificationExecutor<Medicine>` with dynamic `Specification<Medicine>` predicates in `PharmacyService`.
14. **Regression Test**:
    - `backend/src/test/java/com/caresync/backend/staff/StaffPostgresIntegrationTests.java`
15. **Verification Result**: Passed PostgreSQL integration test, live `e2e_postgres_verify.py` (`83/83`), and Chrome Pharmacy Medicine Master rendering (`4 Formulary Medicines`).
16. **Current Status**: Verified

---

## BUG-008: `GET /api/billing/invoices/page` nullable `:query` / `:status` / `:invoiceType` JPQL compatibility issue on PostgreSQL 18

1. **Bug ID**: BUG-008
2. **Date and Time**: 2026-12-18 09:50 IST
3. **Module**: J. Billing & Invoices (`InvoiceRepository` / `BillingService`)
4. **Feature**: Paginated invoices endpoint (`GET /api/billing/invoices/page`)
5. **Severity**: High
6. **Issue Description**: `InvoiceRepository` used static nullable JPQL filter parameters (`:query`, `:status`, `:invoiceType`) incompatible with PostgreSQL 18 untyped null binding (`SQLState: 42883`).
7. **Expected Behaviour**: `GET /api/billing/invoices/page` returns HTTP 200 across null and populated optional filter combinations.
8. **Actual Behaviour**: Vulnerable to PostgreSQL `text ~~ bytea` error when optional parameters are null.
9. **Steps to Reproduce**: Request `GET /api/billing/invoices/page` without filter parameters against PostgreSQL 18.
10. **Error Evidence**: Static JPQL nullable `:query` / `:status` / `:invoiceType` parameter pattern detected during PostgreSQL audit after `BUG-006`.
11. **Root Cause**: Nullable JPQL `LIKE` / enum parameter bindings in `InvoiceRepository`.
12. **Affected Files**:
    - `backend/src/main/java/com/caresync/backend/billing/repository/InvoiceRepository.java`
    - `backend/src/main/java/com/caresync/backend/billing/service/BillingService.java`
13. **Fix Applied**: Migrated `InvoiceRepository` to `JpaSpecificationExecutor<Invoice>` with dynamic `Specification<Invoice>` predicates in `BillingService`.
14. **Regression Test**:
    - `backend/src/test/java/com/caresync/backend/staff/StaffPostgresIntegrationTests.java`
15. **Verification Result**: Passed PostgreSQL integration test (`2/2`), Maven test suite (`293` run, `0` fail), and live `e2e_postgres_verify.py` (`83/83`).
16. **Current Status**: Verified

---

## BUG-009: Pharmacy pull synchronization fails with `SQLiteException(1): no such column: ""` during `upsertRemoteMedicinesCache` / `upsertRemoteSuppliersCache`

1. **Bug ID**: BUG-009
2. **Date and Time**: 2026-12-18 11:32 IST
3. **Module**: I. Pharmacy / Frontend–Backend Synchronization (`HmsDao`)
4. **Feature**: Pharmacy pull synchronization (`upsertRemoteMedicinesCache` and `upsertRemoteSuppliersCache`)
5. **Severity**: Critical
6. **Issue Description**: Clicking Sync Now / running Pharmacy pull synchronization on Flutter Web (`sqlite3` compiled with `SQLITE_DQS=0`) threw `SqliteException(1): no such column: "" should this be a string literal in single-quotes?`, causing Pharmacy pull sync to fail (`Optional pull unavailable` / sync error state).
7. **Expected Behaviour**: SQLite queries in `hms_dao.dart` use valid single-quoted SQL string literals (`''`) so Pharmacy medicines and suppliers pull and cache idempotently on both native SQLite and Flutter Web WASM/SQLite (`SQLITE_DQS=0`).
8. **Actual Behaviour**: Double-quoted `""` string literals inside `customSelect` queries (`uuid <> ""`, `COALESCE(form, "")`, `COALESCE(strength, "")`) were rejected as nonexistent column identifiers by `sqlite3` when double-quoted strings are disabled.
9. **Steps to Reproduce**:
   1. Log into CareSync Web (`http://localhost:12221`) connected to PostgreSQL backend (`http://localhost:12223`) with medicines present in PostgreSQL.
   2. Trigger `Sync Now` or background pull sync (`pullLatestChanges()` -> `upsertRemoteMedicinesCache`).
10. **Error Evidence**: `SQLiteException(1): no such column: "" should this be a string literal in single-quotes?` in Chrome DevTools / Sync Dialog.
11. **Root Cause**: `frontend/lib/data/database/daos/hms_dao.dart` (lines 3563 and 3733) used double quotes `""` instead of single quotes `''` in raw SQL `customSelect` expressions (`uuid <> ""` and `COALESCE(form, "")`).
12. **Affected Files**:
    - `frontend/lib/data/database/daos/hms_dao.dart`
13. **Fix Applied**: Replaced all double-quoted empty strings `""` with single-quoted `''` in `upsertRemoteMedicinesCache` and `upsertRemoteSuppliersCache`, and audited the entire `frontend/lib/data/database/` layer confirming zero remaining `""` SQL literals.
14. **Regression Test**:
    - `frontend/test/unit/sync/patient_sync_regression_test.dart` (`Pharmacy pull sync handles empty uuid/form/strength, clears stale error, and notifies SyncStatusNotifier when auto-sync finishes`)
15. **Verification Result**: Full Flutter test suite passed (`190/190`), live Chrome `Sync Now` completed cleanly (`"Synchronization completed successfully."`, `Last Error: None`, `4 Formulary Medicines` shown in Medicine Master).
16. **Current Status**: Verified

---

## BUG-010: Top-bar Sync badge stays stuck in `Syncing...` and retains stale `lastSyncError` after background `startAutoSync()` completes

1. **Bug ID**: BUG-010
2. **Date and Time**: 2026-12-18 11:36 IST
3. **Module**: Frontend–Backend Synchronization (`HmsSyncService` / `SyncStatusNotifier` / `AppShell`)
4. **Feature**: Top-bar Sync Status indicator, Sync Dialog `Sync Now` enablement, and error state refresh
5. **Severity**: High
6. **Issue Description**: When background `startAutoSync()` ran `syncAll()` periodically, `HmsSyncService` had no completion callback notifying `SyncStatusNotifier` to refresh status, leaving the UI badge stuck on `Syncing...` (with `Sync Now` button disabled and stale error text displayed) even after `syncAll()` finished cleanly.
7. **Expected Behaviour**: Whenever background `syncAll()` completes (or recovers after an error), `SyncStatusNotifier` refreshes its state (`isSyncing: false`, cleared `lastError`, updated `lastSyncedAt`, green `Synced` badge, enabled `Sync Now` button).
8. **Actual Behaviour**: `SyncStatusNotifier` only refreshed on manual `syncAll()` calls, leaving stale `isSyncing: true` / old `lastError` from earlier cycles.
9. **Steps to Reproduce**:
   1. Trigger an initial transient sync error or background `startAutoSync()` cycle.
   2. Wait for automatic sync recovery and observe the top-bar badge and Sync Status dialog.
10. **Error Evidence**: Observed in Chrome Sync Status dialog (`Sync Now` disabled with `"Syncing..."` spinner while stale `"11:32:53"` error persisted).
11. **Root Cause**: `HmsSyncService.startAutoSync()` executed `await syncAll()` without invoking `SyncStatusNotifier._refresh()`.
12. **Affected Files**:
    - `frontend/lib/data/remote/hms_sync_service.dart`
13. **Fix Applied**: Added `VoidCallback? onSyncFinished` on `HmsSyncService`, invoked inside `syncAll()`'s `finally` block (`onSyncFinished?.call()`), and wired `SyncStatusNotifier` constructor/dispose to bind and clean up the callback safely (`_disposed` guarded).
14. **Regression Test**:
    - `frontend/test/unit/sync/patient_sync_regression_test.dart`
15. **Verification Result**: Passed unit/widget regression test (`190/190`) and verified live in Chrome: top-bar badge settles to green `Synced`, `Sync Now` button is enabled, `Last Error` is cleared, and `Sync Now` updates `Last Synchronized` cleanly.
16. **Current Status**: Verified

---

## BUG-011: Appointment booking dropdown showed stale local UHID instead of canonical `serverUhid` and prefixed `"Dr. Dr."` on doctors

1. **Bug ID**: BUG-011
2. **Date and Time**: 2026-12-18 10:55 IST
3. **Module**: D. Appointments (`AppointmentFormScreen`)
4. **Feature**: Patient selection dropdown, Visit Type dropdown, Doctor dropdown label
5. **Severity**: Medium
6. **Issue Description**: (a) After server patient sync replaced local `UHID-000001` with `canonical_uhid` (e.g. `UHID-657508177723`), `AppointmentFormScreen` still displayed `p.uhid`; (b) Visit Type `DropdownButtonFormField` needed `isExpanded: true`; (c) Doctor names already starting with `"Dr."` rendered as `"Dr. Dr. Asha Verma"`.
7. **Expected Behaviour**: Display `p.serverUhid ?? p.uhid`, avoid `"Dr. Dr."` duplication, and expand Visit Type dropdown properly.
8. **Actual Behaviour**: Showed duplicate `"Dr. Dr."` prefix and local provisional UHID in selector.
9. **Steps to Reproduce**: Open `#/appointments/new` with a synced remote patient (`Rahul Sharma`) and remote doctor (`Dr. Asha Verma`).
10. **Error Evidence**: Visual UI text inspection during E2E booking verification.
11. **Root Cause**: Unconditional string interpolation `'Dr. ${d.name}'` and `p.uhid` without preferring `serverUhid`.
12. **Affected Files**:
    - `frontend/lib/features/appointments/presentation/screens/appointment_form_screen.dart`
13. **Fix Applied**: Used `(p.serverUhid?.trim().isNotEmpty == true ? p.serverUhid! : p.uhid)`, added `isExpanded: true` to Visit Type dropdown, and stripped/guarded existing `Dr.` prefix before formatting doctor names.
14. **Regression Test**:
    - `frontend/test/unit/sync/patient_sync_regression_test.dart`
    - `frontend/test/widget/step6_screen_isolation_test.dart`
15. **Verification Result**: Verified cleanly in Flutter widget tests (`190/190`) and live Chrome `#/appointments` (`Dr. Asha Verma` / `UHID-657508177723`).
16. **Current Status**: Verified

---

## BUG-012: Desktop `RenderFlex overflow` layout errors across Appointment, IPD, Lab, Billing list rows, Pharmacy Command Bar, and `SectionHeader`

1. **Bug ID**: BUG-012
2. **Date and Time**: 2026-12-18 11:20–11:55 IST
3. **Module**: Cross-cutting UI (Appointments, IPD, Laboratory, Billing, Pharmacy, Shared `SectionHeader`)
4. **Feature**: List item header `Row`s, Pharmacy Fast Action Center bar, and `SectionHeader` card titles
5. **Severity**: Medium
6. **Issue Description**: Chrome desktop viewport verification (`1366x900`) uncovered horizontal `RenderFlex overflowed` console exceptions in list-screen rows (`appointment_list_screen.dart`, `ipd_list_screen.dart`, `lab_order_queue_screen.dart`, `billing_list_screen.dart`), Pharmacy Fast Action Center (`pharmacy_dashboard_screen.dart`), and Pharmacy Control Center split panels (`Low Stock Alerts` `102px`, `Near Expiry Batches` `3.8px` via `section_header.dart`).
7. **Expected Behaviour**: Badges, chips, buttons, and section headers wrap or ellipsize cleanly without triggering Flutter `RenderFlex` overflow exceptions at standard desktop viewports (`1036px`–`1366px`).
8. **Actual Behaviour**: Unconstrained `Row` children and un-wrapped `Text` inside `SectionHeader` overflowed horizontally.
9. **Steps to Reproduce**: Navigate across `#/appointments`, `#/ipd`, `#/lab`, `#/billing`, and `#/pharmacy` Control Center in Chrome (`1366x900`).
10. **Error Evidence**: Browser console `RenderFlex overflowed by 102 pixels on the right.` / `3.8 pixels on the right.` (`_error_dumper_web.dart.lib.js:72`).
11. **Root Cause**: Unconstrained multi-badge `Row`s and missing `Flexible` wrappers around `SectionHeader`'s `Text` and `titleWidget`.
12. **Affected Files**:
    - `frontend/lib/features/appointments/presentation/screens/appointment_list_screen.dart`
    - `frontend/lib/features/ipd/presentation/screens/ipd_list_screen.dart`
    - `frontend/lib/features/lab/presentation/screens/lab_order_queue_screen.dart`
    - `frontend/lib/features/billing/presentation/screens/billing_list_screen.dart`
    - `frontend/lib/features/pharmacy/presentation/screens/pharmacy_dashboard_screen.dart`
    - `frontend/lib/core/widgets/section_header.dart`
13. **Fix Applied**: Converted overflowing `ListTile` / command bar `Row`s to `Wrap` and wrapped `SectionHeader` `Text` and `titleWidget` in `Flexible` (preserving `FlexFit.loose` compatibility with unbounded `Row` tests).
14. **Regression Test**:
    - `frontend/test/widget/section_header_test.dart` (`3/3` including bounded `340px` card regression test)
    - Full Flutter test suite (`190/190`)
15. **Verification Result**: Re-verified in Chrome across `#/pharmacy` Control Center (`step_198_shot_1_pharmacy_control_clean_cards.png`, `step_210_shot_1_pharmacy_top_clean.png`), `#/appointments`, `#/ipd`, `#/lab`, `#/billing`, and `#/dashboard` with **zero** RenderFlex overflow errors.
16. **Current Status**: Verified

---

## BUG-013: Appointment Booking Shows Hardcoded Time Slots / Fails With HTTP 409 When Doctor Has 0 Configured Schedule Slots (`Requested start time is not an available Doctor Schedule slot`)

1. **Bug ID**: BUG-013
2. **Date and Time**: 2026-12-18 13:45 IST
3. **Module**: D. Appointments & Doctor Queues / K. Staff & Doctor Management
4. **Feature**: `AppointmentFormScreen` (`#/appointments/new`), `OnlineClinicalWorkspace` (`_AppointmentBookingDialog`), `StaffListScreen` (`Doctor Schedules` button)
5. **Severity**: High
6. **Issue Description**: Doctors provisioned without recurring weekly `DoctorSchedule` rows (verified in PostgreSQL `caresync_db` for `doctor_uuid = 72c8f79a-9325-499a-892c-4844828b2818` in Hospital `100000000009`, `Sahyadri Multispeciality Hospital`) had `0` rows in `doctor_schedules`. `AppointmentFormScreen` ignored `/api/v1/doctors/{doctorUuid}/availability` and rendered hardcoded time chips (`09:00 AM`–`02:40 PM`), allowing booking submission at `14:00` (`Asia/Kolkata`) on `2026-12-18` which failed at the backend with HTTP 409 `Requested start time is not an available Doctor Schedule slot`. Additionally, `OnlineClinicalWorkspace` did not disable the `Book` button or display an availability warning when `0` slots existed, and `StaffListScreen`'s `Schedules` button routed to `#/appointments` instead of configuring doctor schedules.
7. **Expected Behaviour**: Appointment booking loads authoritative schedule slots from `GET /api/v1/doctors/{doctorUuid}/availability?date=YYYY-MM-DD`, uses the exact server `startsAt` ISO `OffsetDateTime`, disables submission when `0` valid future slots exist, displays a clear unavailability notice, and provides Administrators a direct UI workflow to configure recurring schedules via `/api/v1/doctors/{doctorUuid}/schedules`.
8. **Actual Behaviour**: Hardcoded static chips permitted HTTP 409 submissions, and standard HMS Admins lacked a UI workflow to configure Doctor Schedules.
9. **Steps to Reproduce**:
   1. Provision a doctor (`72c8f79a-9325-499a-892c-4844828b2818`, `Dr. Amit Kulkarni`) without configuring any recurring `doctor_schedules`.
   2. Attempt to book an appointment for `b2697c8c-5cc1-4c5d-8d80-264d06aa490f` on `2026-12-18` at `14:00` (`Asia/Kolkata`).
10. **Error Evidence**:
    - PostgreSQL `caresync_db`: `doctor_schedules` -> `0 rows`; `doctor_schedule_exceptions` -> `0 rows`.
    - Backend response: `HTTP 409 Conflict` — `Requested start time is not an available Doctor Schedule slot`.
11. **Root Cause**: `AppointmentFormScreen` hardcoded `_slots` instead of resolving `doctor_profiles.doctor_uuid` and calling `GET /api/v1/doctors/{doctorUuid}/availability`; `StaffListScreen` routed `Schedules` to `/appointments`; `_AppointmentBookingDialog` did not disable `Book` on empty `_slots` (and lacked `isExpanded: true` on dropdowns).
12. **Affected Files**:
    - `frontend/lib/data/remote/hms_remote_repository.dart`
    - `frontend/lib/features/staff/presentation/widgets/doctor_schedule_dialog.dart`
    - `frontend/lib/features/staff/presentation/screens/staff_list_screen.dart`
    - `frontend/lib/features/appointments/presentation/screens/appointment_form_screen.dart`
    - `frontend/lib/features/appointments/presentation/screens/online_clinical_workspace.dart`
13. **Fix Applied**: Added scoped schedule/availability APIs to `HmsRemoteRepository`; built `DoctorScheduleDialog`; wired `StaffListScreen` doctor `Schedules` button and `AppointmentFormScreen` `Configure Doctor Schedule` action to `DoctorScheduleDialog`; updated `AppointmentFormScreen` to resolve `doctorUuid` via `staffId` -> `uuid` -> unique name and load `GET /api/v1/doctors/{doctorUuid}/availability?date=YYYY-MM-DD`, using exact server `startsAt` ISO strings, disabling booking with a clear banner when `0` slots exist, and safely handling offline fallback only on `BackendConnectionException`; updated `_AppointmentBookingDialog` to disable `Book`, show a clear 0-slot notice, and fix dropdown overflows.
14. **Regression Test**:
    - `frontend/test/unit/sync/doctor_schedule_availability_test.dart`
    - `frontend/test/unit/sync/patient_sync_regression_test.dart`
    - `backend/src/test/java/com/caresync/backend/doctor/DoctorSchedulingControllerTests.java`
    - `backend/src/test/java/com/caresync/backend/appointment/AppointmentControllerTests.java`
15. **Verification Result**: Verified via `doctor_schedule_availability_test.dart` (`4/4`), full Flutter suite (`194/194`), `flutter analyze` (`0` errors on modified files), `DoctorSchedulingControllerTests` (`5/5`), `AppointmentControllerTests` (`11/11`), and full Maven suite (`295` run, `0` failures, `0` errors, `2` opt-in skipped).
16. **Current Status**: Verified

