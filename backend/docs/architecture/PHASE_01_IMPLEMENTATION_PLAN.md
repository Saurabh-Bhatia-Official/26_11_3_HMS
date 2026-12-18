# Phase 1 implementation plan (approval required)

This is a proposed sequence, not authorization to change code. Phase 0.2 changed documentation only. No source/configuration/migration/database changes or tests were performed.

## Phase gates and sequence

### 0. Approve decisions and inspect deployment data

- Approve role mapping, Hospital Super Admin distinction, direct-registration validation, treatment of pending registrations, backend compatibility strategy, canonical UUID mapping, and GUC threat model.
- Inventory deployed schemas, row counts, existing registrations, hospitals, accounts, memberships, refresh tokens, role mismatches and numeric-to-UUID relationships using authorized read-only access and backups. Do not run against production without an approved access plan.
- Verify production secrets, active profiles, schema history, PostgreSQL owner/runtime roles, and account bootstrap configuration.

**Gate:** no data ambiguity, destructive operation, or API contract change is unresolved.

### 1. Close identity/bootstrap and authorization gaps

Expected existing code/config files, pending review:

- `backend/src/main/java/com/caresync/backend/security/AuthAccountBootstrap.java`
- `backend/src/main/java/com/caresync/backend/security/DevWardAdminBootstrap.java`
- `backend/src/main/java/com/caresync/backend/security/AuthService.java`
- `backend/src/main/java/com/caresync/backend/security/AccessTokenService.java`
- `backend/src/main/java/com/caresync/backend/security/SecurityRole.java`
- `backend/src/main/java/com/caresync/backend/membership/entity/MembershipRole.java`
- `backend/src/main/java/com/caresync/backend/membership/service/MembershipService.java`
- `backend/src/main/java/com/caresync/backend/security/SecurityConfiguration.java`
- `backend/src/main/java/com/caresync/backend/tenant/TenantContextFilter.java`
- `backend/src/main/java/com/caresync/backend/common/AccessContext.java`
- production profile property files only after config review.

Restrict demo account creation to explicit development profile; remove static credential fallback from production path; require a valid membership for hospital sessions after account reconciliation; preserve platform-only SUPER_ADMIN; implement role alias/parity mapping; explicitly deny platform role at every tenant business boundary. Rotate any literal secrets only via a separately authorized secret-management process.

### 2. Implement direct registration compatibly

Review/update `HospitalController.java`, `HospitalManagementService.java`, `HospitalIdGenerator.java`, hospital entities/repositories/DTOs and registration cleanup/audit code. Add atomic direct activation and ID allocation only after verification rules and pending-record handling are approved. Preserve current route contracts for `hospital_api_client.dart`; avoid expanding platform review features. Existing pending registrations require a read-only census and explicit disposition.

### 3. Expand canonical tenant UUID schema safely

Start with Hospital/auth/membership, patient, core department/doctor, appointments; then OPD/reference; then facility/staff/pharmacy/lab/billing/report. Expected code includes `HospitalScopedEntity`, the numeric-ID entities and repositories listed in `TENANT_ID_MIGRATION_PLAN.md`, `TenantContext`, and service/DTO adapters. Introduce nullable UUID columns and dual-read/write only through additive, versioned Flyway migrations after mapping; backfill/validate counts and relations; add composite FKs/unique constraints; then enforce NOT NULL and UUID-only access. Do not remove numeric keys until all consumers and rollback windows are clear.

Migration files must be new forward migrations under `backend/src/main/resources/db/migration/` (exact version/name reserved only after Flyway history inspection). Existing migration files must not be rewritten. Set production Hibernate to `validate` after schema rehearsal; separate owner/migrator/runtime roles.

### 4. Enforce tenant context and RLS

Require active membership context in every tenant service, including legacy modules and facility/OPD queue reads. Add repository APIs whose every ID/search/count/update/delete predicate includes canonical UUID. Validate all nested links. Set transaction-local GUC before repository access. Add RLS with FORCE and no-bypass runtime role, plus composite tenant FKs. Jobs process one explicit tenant per transaction. Keep platform analytics isolated from row-level patient data.

### 5. Add backend compatibility adapters for existing Flutter calls

After exact mapping rules are approved, preserve v1 endpoints and add/adjust backend adapter routes for legacy appointment, bed, admission discharge, lab-result, invoice/payment and dashboard-stat calls. Resolve IDs inside the active tenant. If a local ID cannot be resolved uniquely, return a stable reconciliation/conflict error and preserve queued work; never guess or accept hospitalId. For admission workflows, decide how the local bed assignment maps because `AdmissionRequest` currently has no bed fields. Do not edit Dart/Drift.

Proposed addition: `backend/src/main/java/com/caresync/backend/compatibility/LegacySyncCompatibilityController.java` and module-specific compatibility DTO/mapper files only if one adapter is approved. Avoid duplicate routes with overlapping path-variable converters; test Spring route selection. Exact files depend on API mapping decisions.

### 6. Verification and rollout

Add/update tests in `backend/src/test/java/com/caresync/backend/` for membership-less denial, role migration, direct registration concurrency, all endpoint A/B operations, ID spoofing, unknown/ambiguous legacy IDs, missing DB tenant GUC, cross-tenant FK, connection reuse, background jobs, offline retries, response compatibility, and error contracts. Run with actual PostgreSQL migrations/runtime role in an isolated environment; H2 alone cannot verify RLS. Test existing profiles/data only with copies. Rehearse backups, migration, deployment and rollback/forward-fix.

## Rollback principles

- Expand/migrate/contract; do not drop numeric fields or old endpoints in the same release that introduces UUID behavior.
- Preserve queued Flutter sync operations and server-assigned identifiers; conflicts remain visible for reconciliation.
- Use forward fixes for deployed schema changes; restore only from tested backups under approved incident procedures.
- Keep feature flags/configuration for direct registration and compatibility routes until metrics confirm adoption.
- Do not reverse role mappings by converting every HOSPITAL_ADMIN back to ADMIN without a verified account/membership map.

