# Offline and online synchronization

## Current model

Flutter stores local operational data through Drift/SQLite (`frontend/lib/data/database/app_database.dart`, DAO sources) and has remote API clients plus sync services. The backend has a mix of UUID-based versioned resources and numeric-ID legacy resources. Some DTOs accept client UUIDs and some older APIs exchange numeric IDs. The frontend remains unchanged in this phase.

## Target sync guarantees

- A device session is bound to an authenticated account and validated active hospital membership. Never trust locally stored hospital selection as server authorization.
- Each mutation carries a stable client-generated idempotency key or resource UUID, actor/session context, and optimistic version where supported. Server derives tenant ownership and verifies every referenced record belongs to it.
- Define conflict rules per resource: patient demographics require reviewable field conflict policy; appointment scheduling must use transactional conflict checks; inventory, payments and clinical results must be server-authoritative and append/audit controlled.
- Responses include stable server IDs, version/updated timestamp, deletion/archive state and sync cursor. Cursor is tenant-scoped and must not reveal counts or identifiers from other hospitals.
- Revocation, membership change or hospital suspension stops sync and invalidates queued operations; queued clinical/billing writes require explicit reconciliation, not silent replay.
- Audit offline actor attribution and device/session ID without treating device claims as authorization.

## Compatibility and migration

Inventory every `HmsDao` remote call and local schema version against controller routes. Current remote references include legacy `/api/visits`, `/api/admissions`, `/api/staff`, `/api/lab`, `/api/pharmacy`, `/api/billing`, `/api/reports/dashboard/stats`, plus versioned patient/clinical clients. Several paths are not in the inspected controllers. Preserve SQLite/Drift schema and local workflows; resolve server contract compatibility in a later approved phase. Introduce server-side sync changes with additive endpoints/fields, dual-read/dual-write only when necessary, telemetry, and an explicit deprecation window.

The detailed comparison is now in [API_COMPATIBILITY_MATRIX.md](API_COMPATIBILITY_MATRIX.md). Confirmed mismatches include legacy appointment POST/status routes absent from backend, local appointment fields incompatible with the UUID-based versioned AppointmentCreateRequest, missing admissions beds/discharge routes, lab order number/string and result-body mismatch, and invoice number/string plus payment DTO mismatch. Existing `/api/visits` and `/api/admissions` create payloads are close to Reference DTOs but need status/date validation checks. These are documentation findings only; no API was changed.

## Required safety tests

Replay an operation under another tenant; submit foreign IDs in nested payloads; duplicate idempotency key; retry after timeout; stale version conflicts; out-of-order events; revoked membership with queued data; tenant-specific cursor reuse; partial batch failure; and background sync concurrency. Verify no cross-tenant data or metadata appears in response, errors, cursor, or logs.

