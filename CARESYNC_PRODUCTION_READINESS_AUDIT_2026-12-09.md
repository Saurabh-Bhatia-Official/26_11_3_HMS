# CareSync Production Readiness Audit

**Audit date:** 2026-12-09
**Scope:** Read-only source, configuration, test, API-contract, and build review of the Flutter client and Spring Boot backend. No database outside isolated test databases was accessed.

## Executive decision

**Release recommendation: NO-GO. CareSync is not production-ready.**

The repository has substantial backend and frontend functionality, and the isolated Flutter and backend test suites pass. However, source inspection found a production-profile database replication path that automatically copies whole tables, including patient and account data, between PostgreSQL and a local SQLite file without tenant filtering. There are also offline sync contract gaps that can leave or silently complete queued work without reconciliation. End-to-end hospital workflows, PostgreSQL migration behavior, production operations, and deployment controls have not been verified.

The P0 containment patch below disables that replication for active `neon`, `prod`, and `production` profiles, with a focused regression test. This is containment only; the remaining P1/P2 work and full production evidence are still required.

This audit did not change application code, configuration, tests, or database files. A broad set of pre-existing worktree modifications, deletions, and untracked files was present and preserved. Older architecture documents are useful context but contain stale route and migration claims; the findings below use current source where they differ.

## Module status

“Partial” means source paths and/or focused tests exist, but the complete user workflow was not demonstrated end to end. Source presence and passing unit/API tests are not treated as proof of production behavior.

| Module | Status | Evidence and remaining gap |
|---|---|---|
| Authentication and RBAC | Partial | Spring Security, JWT authentication, refresh-token handling, role matchers, account lockout fields, and membership checks are implemented. The full set of roles and permissions across local and remote modes has not been validated as a complete workflow; legacy API authorization and tenant coverage still need route-by-route integration evidence. |
| Hospital management | Partial | Registration, approval/provisioning, hospital identifiers, and membership APIs have backend tests. The registration-to-approval-to-login-to-admin-setup flow has not been run end to end against the Flutter client. |
| Patients | Partial | Local Drift persistence and backend patient APIs/tests exist. Remote/offline reconciliation and patient data isolation across every legacy route have not been validated against PostgreSQL. |
| Appointments | Partial / contract gap | UUID-based `/api/v1/appointments` endpoints and scheduling tests exist. The local outbox still targets legacy `/api/appointments` routes and sends a different identifier/payload contract. |
| OPD | Partial | Backend visits, consultations, and vitals are implemented; selected visit/clinical operations are queued locally and covered by tests. Full patient-to-appointment-to-consultation sync and conflict reconciliation are unverified. |
| IPD and nursing | Partial | Current backend exposes admission, transfer, nursing-note, treatment, discharge, and cancellation endpoints under `/api/ipd/admissions`; corresponding frontend paths exist. Full bed lifecycle, discharge/bed-release reconciliation, and offline replay remain unverified. |
| Beds and facilities | Partial / sync risk | Versioned ward, room, and bed APIs and tests exist. Bed status pull matches by `bedNo` rather than UUID/room and maps backend `MAINTENANCE` to local `Cleaning`; duplicate bed numbers are valid in the local schema by room. Local bed writes still target a legacy route not present in the backend. |
| Staff and doctors | Partial | Backend staff, doctor profile, department, and scheduling APIs/tests exist. Account provisioning, membership, staff identity linking, and the full Flutter workflow have not been verified together. |
| Laboratory | Partial / contract gap | Backend catalog/order/result workflow exists and tests pass. Local order/result sync uses a local order number and payload shape, while backend result routes identify orders by numeric ID and expect a different DTO. |
| Pharmacy | Partial | Backend catalog, suppliers, batches, stock, and dispensing APIs exist. Complete remote dispensing, retry/idempotency behavior, and local stock consistency have not been verified end to end. |
| Billing and accounts | Partial / contract gap | Backend invoices and payments are implemented and tested. Local queued writes use invoice-number routes/payloads that do not match backend numeric invoice IDs and DTOs. Refund/reversal behavior was not established. |
| Reports and analytics | Partial | Backend summary, revenue, stock-alert, and dashboard-stats endpoints exist; the dashboard route is currently present despite older documentation saying otherwise. The client mapping and persisted-data reports were not exercised in an end-to-end workflow. |
| Settings and audit | Partial | Hospital profile/time-zone settings and selected authentication/business events exist. A complete, attributable audit trail for all clinical, financial, and administrative changes was not established. |
| Offline/online sync | Partial; production blocker | Flutter has an outbox, retry/status handling, and selected patient/OPD/IPD workflows. Coverage is not universal; failure/conflict behavior and tenant-safe reconciliation need work. The separate backend database replicator is not safely bounded for production. |

## Priority findings and backlog

### P0 — Resolve before any production PostgreSQL startup

1. **Disable or redesign the backend's automatic whole-database replication before production use.** `application.properties` enables sync and supplies a local SQLite peer URL by default. `application-neon.properties` sets Hibernate validation and enables Flyway but does not override those sync settings. Unless deployment explicitly overrides the sync-enabled flag or peer URL, a PostgreSQL primary considers the default SQLite peer configured, starts replication on application-ready, and schedules it periodically outside the test profile. The replicator reads whole tables (including hospitals, accounts, patients, admissions, and invoices) without tenant predicates, compares timestamps for some tables, has no deletion/tombstone contract, and applies row updates independently. This creates a second local copy of sensitive data and permits conflicting/stale writes. A tenant-scoped, explicitly authorized sync design or an approved production disablement is required; do not test this against a live database.

### P1 — Core workflow and data-integrity fixes

2. **Reconcile appointment and bed outbox contracts.** The appointment outbox uses `/api/appointments` and numeric/local fields, while the backend exposes UUID-oriented `/api/v1/appointments`. Bed writes use `/api/admissions/beds/{bedNo}`, while current backend facility routes use `/api/v1/facilities/beds` and bed IDs. Map local/server identifiers and DTOs explicitly; reject unresolved or ambiguous references.
3. **Reconcile lab and billing write contracts.** Lab result sync uses a local order number where the server route expects a numeric order ID; invoice/payment sync uses invoice numbers where server paths expect numeric IDs, with mismatched request DTOs. Add contract tests and durable reconciliation before marking these workflows complete.
4. **Correct bed status pull semantics.** The frontend updates local rows by bed number alone, despite room-scoped uniqueness, and maps backend `MAINTENANCE` to `Cleaning`. Use stable server UUID/room identity and preserve the status meaning.
5. **Make outbox failures visible and conflicts explicit.** Several local DAO writes catch and ignore queue-enqueue errors, so a locally saved mutation may never be queued. The outbox handler also marks many non-IPD `409`/“already exists” responses complete without verifying that the intended operation was applied; pull errors are caught and ignored for selected API failures. Define idempotency/conflict semantics per resource, persist queueing atomically with the local mutation where possible, and expose unreconciled failures to the user.
6. **Prove tenant isolation for the legacy surface on PostgreSQL.** Existing tests cover selected cross-hospital cases, but do not establish non-interference for every Staff, Facility, OPD, IPD, Lab, Pharmacy, Billing, Reports, and background-sync path. PostgreSQL constraints/RLS and connection-reuse behavior remain unverified.
7. **Validate the production migration path on a disposable PostgreSQL database.** The Neon profile is configured for Hibernate `validate` and Flyway, but no PostgreSQL migration run or schema-baseline/upgrade rehearsal was performed. No migration was executed during this audit. Any rollout or schema changes require a reviewed proposal and explicit approval.

### P2 — Operational readiness and completeness

8. Establish and test encrypted backups, restore procedures, RPO/RTO, key ownership, monitoring/alerting, incident response, and rollback/forward-fix procedures.
9. Verify pagination and bounded queries for all list/report endpoints; source review notes unpaged lists in some legacy modules.
10. Complete audit-event coverage and tenant/actor/resource attribution for sensitive operations.
11. Add end-to-end tests for the eight workflows in the brief, including negative, cross-tenant, offline replay, concurrency, and persisted-data assertions.

### P3 — Quality cleanup

12. Resolve the 74 Flutter analyzer diagnostics (warnings/information) and the web build's Cupertino font/WASM compatibility warnings. These do not negate the passing test/build results but should be triaged before release.

## Frontend/backend integration matrix

| Flow | Current source contract | Audit result |
|---|---|---|
| Auth/session | Flutter auth clients call backend auth routes; server verifies account and membership state. | Route path exists; full session restoration, revocation, and role-change behavior not E2E verified. |
| Hospital registration | Flutter hospital client calls registration and platform review/provisioning routes. | Backend/controller tests exist; workflow not E2E verified. |
| Patients | Versioned UUID patient client and backend patient controller. | Route family exists; offline conflict and PostgreSQL tenant behavior remain unverified. |
| Appointments | Local outbox calls legacy `/api/appointments`; backend appointment controller is `/api/v1/appointments`. | Confirmed path/ID/payload mismatch for offline writes. |
| IPD | Frontend uses `/api/ipd/admissions` routes; backend exposes matching admission/care routes. | Path coverage is present; bed association/release and replay semantics need E2E tests. |
| Beds | Frontend pull uses `/api/v1/facilities/beds`; local writes still enqueue `/api/admissions/beds/{bedNo}`. | Pull route exists but mapping is lossy; write route is unmatched. |
| Laboratory | Frontend uses `/api/lab/orders`; backend provides order/result routes keyed by numeric IDs. | Read path exists; queued create/result identifiers and payloads mismatch. |
| Billing | Frontend reads `/api/billing/invoices`; queued mutations use invoice numbers. | Read route exists; queued write identifiers and payloads mismatch. |
| Reports | Frontend requests `/api/reports/dashboard/stats`; backend currently exposes it. | Older matrix claim that the route is absent is stale; response mapping still needs contract/E2E verification. |

The following existing documents should be reconciled with current source before they are used as implementation contracts: [API_INTEGRATION_MASTER_MATRIX.md](backend/docs/architecture/API_INTEGRATION_MASTER_MATRIX.md), [API_COMPATIBILITY_MATRIX.md](backend/docs/architecture/API_COMPATIBILITY_MATRIX.md), and [CARESYNC_BACKEND_COMPLETION_REPORT.md](backend/docs/architecture/CARESYNC_BACKEND_COMPLETION_REPORT.md). For example, current source includes dashboard-stats and IPD discharge routes that those documents describe as missing, and the current migration directory contains later versions than older inventories record.

## Security and data integrity assessment

- **Positive controls observed:** BCrypt password encoding; account lockout state; JWT authentication; refresh-token lifecycle code; hospital membership resolution; request-scoped tenant context; stateless security; deny-by-default unmatched routes; exact-origin CORS configuration; bounded request/header sizes.
- **Tenant risk:** Newer UUID-scoped paths coexist with legacy numeric hospital identifiers and route-specific authorization. The current hospital-account authentication check requires an active membership context; platform `SUPER_ADMIN` is separately constrained. This is stronger than older documentation claims, but it does not prove every legacy route or background process is tenant-safe.
- **Sync risk:** The backend database replicator has no tenant filter. The frontend bed pull has no stable local bed UUID/room matching. Both require correction or an explicit approved operating boundary.
- **Auditability:** Authentication and selected business events exist, but comprehensive actor/tenant/resource/outcome attribution across all sensitive operations was not verified.
- **Secrets/configuration:** No secret values or `.env` contents were read or disclosed. Production profile inputs are environment-based; local/development configuration still needs a controlled secret inventory and rotation review.
- **Compliance:** No legal or regulatory compliance claim is made.

## Database and migration assessment

- Backend has 28 SQL files under Flyway's migration directory, including migrations through V26 and sub-versioned migrations. Source presence is not evidence that the chain applies to a fresh or existing production database.
- `application-neon.properties` currently sets `spring.jpa.hibernate.ddl-auto=validate` and `spring.flyway.enabled=true`. The base `application.properties` defaults to Hibernate `update` and Flyway disabled, so deployments must pin and verify the intended profile.
- Automated backend tests use isolated H2/SQLite test databases; no production, Neon, shared, or PostgreSQL test database was accessed. PostgreSQL-specific SQL, constraints, and migration ordering remain unverified.
- No migration was executed. Any required schema change must have a reviewed migration proposal, impact analysis, disposable-PostgreSQL validation, and explicit approval before application.

## Testing and validation results

| Check | Result |
|---|---|
| Flutter `flutter test` | **146 passed**, no failures; exit code 0. |
| Flutter `flutter analyze` | **74 diagnostics** (warnings/information; no error diagnostic in output); exit code 1 because issues were reported. |
| Flutter web release build | **Passed**, built outside the workspace. Warnings: `flutter_secure_storage_web` prevents a clean WASM dry run; Cupertino icon font asset was not found. |
| Backend fresh compile and test-compile | **Passed** from an isolated copy of the current source: 266 main Java files and 42 test Java files compiled with Java 21. |
| Backend full test suite | **284 passed, 0 failed, 0 errors, 0 skipped**; Maven `BUILD SUCCESS`. Tests were run from the isolated source copy with H2/SQLite in-memory or temporary test databases. |
| Database-sync production-profile regression | **2 passed, 0 failed, 0 errors, 0 skipped** after a clean Maven compile. Verified that the `neon` profile reports sync disabled and makes no datasource calls. |
| PostgreSQL migration/integration tests | Not run; no isolated PostgreSQL instance was established. |
| System workflows/browser E2E | Not run; no end-to-end hospital workflows were claimed as verified. |
| Android build | Not run in this audit. |
| Production database, Neon, or migration access | Not attempted. |

## Production-readiness checklist

| Area | Status |
|---|---|
| Core backend module implementations | Present; end-to-end parity is incomplete/unverified. |
| Backend unit/API tests | Passing on isolated H2/SQLite; not PostgreSQL proof. |
| Flutter tests | Passing; no system E2E evidence. |
| API compatibility | Known offline write mismatches remain. |
| Tenant isolation | Implemented in selected paths; full route/background verification missing. |
| Schema/migrations | Production profile is configured for validation/Flyway; rollout baseline and PostgreSQL execution unverified. |
| Offline sync | Selected flows implemented; conflict, tenant, and data-copy risks block release. |
| Deployment | Release-artifact workflow exists; no verified production deployment/rollback process was demonstrated. |
| Backups/recovery/monitoring | No restore drill or operational evidence established in this audit. |
| Release decision | **NO-GO** until P0 is resolved and P1/P2 evidence is complete. |

## Changed files and audit limitations

- Added by this audit: this report.
- Applied P0 containment only:
  - [DatabaseSyncService.java](backend/src/main/java/com/caresync/backend/sync/DatabaseSyncService.java) now disables sync for `neon`, `prod`, and `production` profiles.
  - [application-neon.properties](backend/src/main/resources/application-neon.properties) explicitly sets `caresync.sync.enabled=false`.
  - [DatabaseSyncServiceTests.java](backend/src/test/java/com/caresync/backend/sync/DatabaseSyncServiceTests.java) verifies the Neon guard and no datasource interaction.
- No migration or database/schema change was executed.
- The worktree was already substantially modified before the audit; those changes were preserved.
- An automated local assessment runner was unavailable, so the audit was completed by direct repository inspection and isolated tests.
- No external infrastructure, credentials, production database, or shared database was used.
