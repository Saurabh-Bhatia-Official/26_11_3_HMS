# CareSync HMS – Synchronization Validation Report

- **Last Updated**: 2026-12-18 12:00 IST
- **Environment**: Flutter Web (`http://localhost:12221`), Spring Boot (`http://localhost:12223`, `postgres` profile), PostgreSQL 18.6 (`caresync_test`), SQLite / Drift (`hms_dao.dart` + `patient_sync_dao.dart`).

---

## 1. Dual-Outbox Architecture & Pending Count Validation

`HmsSyncService.getStatus()` aggregates two SQLite outbox tables scoped by `hospital_key`:
1. `sync_outbox` (`HmsDao.getPendingSyncCount` / `getFailedSyncCount`) — handles departments, staff, appointments, OPD consultations, IPD/wards/beds, lab orders, pharmacy medicines/suppliers/batches/dispensings, and invoices/payments.
2. `patient_sync_outbox` (`PatientSyncDao.countPendingOutbox` / `countFailedOutbox`) — handles offline/online patient `CREATE`, `UPDATE`, `STATUS`, and `ARCHIVE` mutations plus canonical `serverPatientId` & `serverUhid` (`patient_sync_states`).

---

## 2. Resolved Synchronization Defects

### A. `BUG-005`: Patient Outbox Stall, False `Sync Now` Success & Appointment HTTP 404
- **Previous Failure**:
  - Standard `LoginScreen` authenticated `SessionNotifier` (`BackendApiClient` / `caresync_access_token`), whereas `PatientSyncCoordinator` and `patients_provider.dart` only checked `onlineHospitalSessionProvider` (`caresync.online.access_token`).
  - As a result, `PatientSyncCoordinator.synchronize()` silently exited (`acknowledged: 0, error: null`), `HmsSyncService.syncPending()` swallowed exceptions and ignored remaining `patient_sync_outbox` items, and `AppShell` displayed `"Synchronization completed successfully."` while `Pending Local Mutations: 1` stayed stuck and `POST /api/v1/appointments` failed with HTTP 404 `"Patient is unavailable in this Hospital."`.
- **Fix Applied**:
  - `PatientSyncCoordinator` now supports both standard authenticated `sessionProvider` + `BackendApiClient` (`/api/v1/patients`) and `OnlineHospitalSessionNotifier` while enforcing `_assertStillActive` and `TenantScope.snapshotMatchesHospitalKey`.
  - `HmsSyncService` propagates patient sync errors/blockers, checks **both** `sync_outbox` and `patient_sync_outbox` pending/failed counts before updating `last_synced_at` or reporting clean completion, and includes explicit `networkUnavailable` handling.
  - `AppointmentFormScreen` validates `serverPatientId` before online appointment submission, triggers `patientSyncCoordinatorProvider.synchronize()` if absent, and never submits an unacknowledged patient UUID to PostgreSQL.

### B. `BUG-009`: Pharmacy Pull SQLite Query Syntax (`SQLITE_DQS=0`)
- **Previous Failure**: `upsertRemoteMedicinesCache` and `upsertRemoteSuppliersCache` in `hms_dao.dart` used double-quoted empty strings (`uuid <> ""`, `COALESCE(form, "")`, `COALESCE(strength, "")`), causing `SQLiteException(1): no such column: ""` on Flutter Web `sqlite3`.
- **Fix Applied**: Replaced all double-quoted SQL string literals with single quotes (`''`) and audited `frontend/lib/data/database/` (`0` remaining `""` SQL literals).
- **Idempotency**: Verified via unit tests (`patient_sync_regression_test.dart`) that repeated pulls with empty/non-empty `uuid`, `form`, and `strength` values neither fail nor create duplicate cache records.

### C. `BUG-010`: `SyncStatusNotifier` Stuck `Syncing...` State & Stale Errors
- **Previous Failure**: Background `startAutoSync()` timer ran `syncAll()` without notifying `SyncStatusNotifier`, leaving the top-bar badge stuck spinning and disabling `Sync Now`.
- **Fix Applied**: Added `onSyncFinished` callback invoked in `HmsSyncService.syncAll()`'s `finally` block and subscribed `SyncStatusNotifier` cleanly with disposal cleanup.

---

## 3. End-to-End Verification Results

### Automated Regression Coverage (`frontend/test/unit/sync/`)
- `patient_sync_regression_test.dart`:
  - Standard HMS authenticated session (`sessionProvider`) pushes `'CREATE'` patient mutation to `/api/v1/patients`, maps `serverPatientId` & `canonicalUhid`, and clears outbox.
  - `OnlineHospitalSessionNotifier` backward compatibility preserved.
  - `HmsSyncService.syncPending` / `syncAll` propagates `patient_sync_outbox` failures and refuses false success while pending/failed counts remain non-zero.
  - Cross-hospital isolation preserves Hospital A vs Hospital B outbox isolation (`hospital_key` scoping).
  - `AppointmentFormScreen` pre-syncs unsynchronized patients before `POST /api/v1/appointments`, blocks on online sync error, and queues offline only on `networkUnavailable`.
  - Pharmacy pull sync handles empty `uuid`/`form`/`strength` idempotently without `SQLiteException`.
  - `SyncStatusNotifier` clears stale errors and `isSyncing` when `startAutoSync()` finishes.
- `offline_sync_replay_test.dart` & `tenant_sync_isolation_test.dart`: Offline replay, retry behavior, bed/IPD isolation, and hospital switching all passed in the full `190/190` Flutter suite.

### Live Chrome + PostgreSQL Verification (`http://localhost:12221` -> `http://localhost:12223`)
1. **Before `Sync Now` (after clean reload)**:
   - Top-bar badge settled cleanly to green **`Synced`** (no spinning lock).
   - Sync dialog reported `Pending Local Mutations: 0 records`, `Failed Sync Operations: 0 records`, `Last Error: None`, **`Sync Now` enabled**.
2. **Manual `Sync Now` Execution**:
   - Clicking `Sync Now` closed the dialog and displayed green snackbar **`"Synchronization completed successfully."`**.
   - Re-opening Sync dialog confirmed `Pending Local Mutations: 0 records`, `Failed Sync Operations: 0 records`, `Last Error: None`, `Last Synchronized: 2026-12-18 11:59:03`.
3. **Database Persistence & Pull Reflection**:
   - Patient `Rahul Sharma` (`UHID-657508177723`) persisted in PostgreSQL `patients` and synchronized to Chrome `#/patients` and `#/appointments`.
   - 4 PostgreSQL medicines (`Paracetamol E2E ...`) pulled and rendered cleanly under `#/pharmacy` -> `Medicine Master`.

---

## 4. Remaining Synchronization Boundaries / Limitations
- **Reports & Audit Log**: `AuditLogs` are stored and queried in local SQLite (`audit_logs` table, hospital-scoped); remote audit pull/push endpoint synchronization is **Local SQLite only**.
- **Backup/Restore & Theme Settings**: Local utility/preferences remain device-local by design (`Settings` hospital profile, departments, and wards/rooms/beds integrate with backend APIs).
- **Conflict Resolution**: Outbox replay uses idempotency keys + dependency ordering (`sync_outbox` / `patient_sync_outbox`), and appointment/bed conflicts fail fast with backend HTTP `409`/`404` validation errors rather than silent overwrites.
