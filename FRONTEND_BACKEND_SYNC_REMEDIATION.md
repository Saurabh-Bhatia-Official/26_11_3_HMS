# CareSync Frontend–Backend Synchronization Remediation

**Prepared:** 2026-12-17  
**Baseline:** `26_11_3_HMS v2.zip`

## Changes applied in this update

### 1. Outbox conflicts are no longer silently acknowledged

`frontend/lib/data/remote/hms_sync_service.dart`

- HTTP 409 / “already exists” responses are no longer treated as proof that an arbitrary queued operation succeeded.
- The operation remains visible as failed, with an explicit conflict message and a retry/reconciliation requirement.
- This avoids silently discarding appointment, billing, lab, or other mutations when the server record may not represent the local operation.

### 2. Bed pull uses room-scoped identity and preserves status meaning

`frontend/lib/data/remote/hms_sync_service.dart`

- A bed is updated using both `bedNo` and the remote `roomId` (preferred) or `roomNumber` fallback, rather than `bedNo` alone.
- `MAINTENANCE` remains `Maintenance`; it is no longer collapsed into `Cleaning`.
- Unknown backend statuses are ignored instead of being silently converted to `Available`.

### 3. Pull synchronization failures are returned to the caller

`frontend/lib/data/remote/hms_sync_service.dart`

- Unexpected pull failures are returned from `pullLatestChanges()` and included in `syncAll()` results.
- The last synchronization error is persisted for the active hospital.
- Expected offline and role-restricted optional pulls remain non-fatal.

### 4. Three local writes no longer hide outbox enqueue errors

`frontend/lib/data/database/daos/hms_dao.dart`

- Bed status, appointment creation, and appointment status changes no longer swallow enqueue exceptions.
- A failed enqueue now reaches the caller rather than pretending the operation was safely queued.

## Existing safety configuration confirmed

The archive already has automatic backend SQLite/PostgreSQL table replication disabled in `application.properties`, `application-neon.properties`, and `application-postgres.properties`. This setting is preserved. Do not re-enable the whole-database replicator for production; it is not a tenant-scoped application synchronization mechanism.

## Remaining integration blockers — not represented as completed

These require additional implementation and contract tests before CareSync can be called fully integrated:

1. **Appointments:** local outbox still targets legacy `/api/appointments`; backend exposes `/api/v1/appointments`. The backend create DTO requires patient, doctor and optional department UUIDs plus an ISO timestamp. Local appointment data currently contains display names/strings and does not establish all required remote UUID mappings. Status changes also need the backend appointment UUID, not the local integer ID.
2. **Beds:** local status writes still target the legacy `/api/admissions/beds/{bedNo}` path. Backend facility updates require a numeric remote bed ID at `/api/v1/facilities/beds/{bedId}/status` and a status-only DTO. A durable local-to-server bed ID mapping or a server-side room-scoped lookup contract is needed.
3. **Laboratory:** local result operations need a durable server order ID mapping and must match `LabDtos.ResultRequest`; local order numbers cannot be substituted for the backend numeric ID.
4. **Billing:** invoice/payment mutations need durable server invoice IDs and DTO alignment with `BillingDtos.InvoiceRequest` / `BillingDtos.PaymentRequest`; invoice display numbers are not backend numeric IDs.
5. **Staff and pharmacy:** complete remote mutation/reconciliation paths and identity mappings are not yet established.
6. **Outbox atomicity:** some legacy DAO writes still save local state and enqueue in separate operations. The remaining writes should be moved into a single Drift transaction where feasible, with a migration-safe idempotency key and user-visible retry state.
7. **Tenant proof:** full cross-hospital tests are still needed for every API route, background pull, mutation replay and conflict-reconciliation path, preferably against disposable PostgreSQL as well as SQLite/H2.

## Validation status

- Source-level review and targeted code changes completed.
- Backend tests could not be executed in this environment: the Maven wrapper attempted to download Maven 3.10.0 and network access was unavailable.
- Flutter/Dart tests and analyzer could not be executed because Flutter and Dart SDKs are not installed in this environment.
- No production database, Neon instance, or external infrastructure was accessed.
- No database migration or database file was modified.

## Release assessment

**Still not production-ready.** This update improves sync failure visibility and bed pull correctness, but does not close the appointment, bed-write, laboratory, billing, staff/pharmacy, or full tenant-isolation gaps listed above. Do not interpret this ZIP as a completed end-to-end integration release.
