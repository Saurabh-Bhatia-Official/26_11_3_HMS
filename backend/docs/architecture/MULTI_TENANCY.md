# Multi-tenancy design and current audit

## Current implementation evidence

The newer API path has a useful foundation: `security/BearerTokenFilter.java` validates JWTs and reloads account state; `tenant/TenantContextFilter.java` resolves active membership and `TenantContextHolder` is request-scoped and cleared in `finally`; patient, appointment, department, doctor/schedule and parts of OPD use hospital UUID in lookups. The legacy Staff, Pharmacy, Lab, Billing, Report and Reference service methods inspected generally qualify their primary queries with numeric `AccessContext.hospitalId()` and validate many linked records. Facilities/OPD pass principal numeric Hospital ID to services. Thus the main gaps are not simply unqualified `findAll`: legacy numeric identifiers remain authorization/query keys, membership is not universally required, some services do not require `TenantContext`, and database constraints/RLS are absent. Existing patient/appointment integration tests include selected cross-tenant cases, but the full legacy surface is not covered; no RLS tests were found.

## Architecture choice

Select shared database/shared schema with tenant discriminator for the current product, subject to production PostgreSQL proof-of-concept and threat review. It minimizes operational overhead and supports the current shared application model. Database-per-tenant offers stronger blast-radius separation but adds provisioning, migrations, pooling, routing, backup, and analytics complexity. Schema-per-tenant retains shared-cluster risks while making migrations and ORM routing harder. Reconsider dedicated databases for contractual isolation or residency needs.

## Hospital registration and public ID generation

Current behavior: `HospitalManagementService.submit()` creates a pending registration; platform approval allocates the 12-digit ID, marks the Hospital approved, creates its initial `HOSPITAL_SUPER_ADMIN` account and active membership. `HospitalIdGenerator.nextCandidate()` persists a database sequence-backed allocation and offsets it from `100000000000`; collision checks retry up to 32 times. Tests include concurrent approval and sequence allocation, but were not run here.

Phase 0.2 business direction: do not require a human approval/rejection workflow for new hospitals. Proposed target: validate the registration request, allocate the public ID and create/activate the Hospital, initial administrator account, and membership in one transaction. Hospital UUID remains the primary internal key. Keep `HospitalStatus.APPROVED` as the current “active/allowed to log in” state during compatibility rollout unless a separate API/schema migration is approved; do not infer legal/business verification rules that have not been specified. Public self-registration activation needs an explicit abuse/identity verification policy before production.

Do not delete the existing registration review endpoints or pending-registration code in this phase or an implementation without checking dependencies: `hospital_api_client.dart` calls the pending review, approve, and reject endpoints; existing pending registrations may exist. Stop expanding the approval workflow, define handling of existing pending/rejected rows, support the direct-registration target additively, and deprecate legacy review endpoints only after account/data/client compatibility review. The ID sequence and unique `hospitals.hospital_id` constraint remain useful under direct registration; gaps are acceptable and IDs are not secrets.

## Trusted tenant lifecycle

1. Authenticate credentials and validate account active state, token version, session family, hospital state, and role.
2. For a hospital request, derive hospital UUID from the authenticated account’s active membership. If a public Hospital ID selector is supplied, resolve it to the Hospital UUID and require it to match that same active membership; it is a selector, never proof of access. Current account model carries one hospital ID and membership lookup is account-scoped; do not assume multi-hospital accounts are supported.
3. Bind immutable `TenantContext(accountId, hospitalUuid, role, membershipId)` for the request. Deny missing context on tenant routes.
4. Services pass context-derived tenant keys into every query and write. Ignore or reject body/query/path hospital identifiers for ownership decisions.
5. At transaction start, set a PostgreSQL transaction-local tenant value with `SET LOCAL` or `set_config(..., true)`. Ensure it is set on every transaction and reset by transaction end; never rely on connection-session state in a pooled connection.
6. Clear request context in `finally`; background jobs create an explicit per-tenant context, process one tenant in one transaction, and clear it even on failure. Platform jobs must enumerate tenants explicitly.

The current filter clears request state and Spring request scope helps avoid thread-local reuse. Still add concurrency tests for async dispatch, errors, executor tasks, pooled connections, and job retry paths.

## Tenant-safe data access

- Repository methods for tenant entities should require tenant key in every `find`, `exists`, update, delete, search, count, and pagination query. Avoid ID-only methods in service-facing repository interfaces.
- Use tenant-qualified identifiers in service methods; cross-tenant UUID probes return the same not-found behavior as absent rows.
- Derive tenant on create, including nested items. Validate every referenced patient, doctor, department, visit, invoice, bed, medicine, and membership under the same tenant.
- Do not expose platform Super Admin through tenant business paths. Any exceptional support access needs separate permission, reason, time limit, approval, and immutable audit event, with clinical data access disabled by default.

For detailed current endpoint-by-endpoint observations, including scoped numeric queries, parent-only duplicate checks, unbounded legacy lists, linked-reference validation and test gaps, see [ENDPOINT_TENANT_AUDIT.md](ENDPOINT_TENANT_AUDIT.md). `MembershipService.allowsAuthenticationOrRefresh()` currently allows an account when no membership exists; this is a compatibility fallback that defeats a universal “active membership required” guarantee. Reconcile those accounts before removing the fallback, then require `TenantContext` for every hospital route.

## PostgreSQL constraints and RLS

For tenant-owned tables, add `UNIQUE (hospital_uuid, id)` or `UNIQUE (hospital_uuid, uuid)` as appropriate and foreign keys `(hospital_uuid, referenced_id)` to the same tenant key. Keep natural-key uniqueness tenant-scoped. Use indexes beginning with canonical UUID tenant key, then common filters/sort keys; validate with query plans. Example policies, SQL and a transaction diagram are in [POSTGRES_RLS_DESIGN.md](POSTGRES_RLS_DESIGN.md).

RLS is feasible and recommended as defense in depth. Enable and force row-level security on tenant tables, define policies comparing `hospital_uuid` to a transaction-local UUID setting, and use a non-owner runtime role without `BYPASSRLS`. Migration/owner roles remain separate. Missing tenant setting must match no rows. Test insert, select, update, delete, joins, bulk operations, connection reuse, and transactions with no context. RLS does not replace service authorization and can be bypassed by privileged DB roles.

## Identifier and legacy migration

Current domain uses hospital UUID in `Hospital` relations and numeric 12-digit IDs in `HospitalScopedEntity`, auth/token state, and many legacy modules, while OPD stores both forms. Establish `Hospital.id` UUID as canonical; keep public Hospital ID as a lookup/display key. See [TENANT_ID_MIGRATION_PLAN.md](TENANT_ID_MIGRATION_PLAN.md) for the entity/DTO/repository inventory and expand/backfill/constrain/switch sequence. No data migration is part of this phase.

## Background work, audit, and operations

Registration cleanup and refresh-token cleanup are platform/security jobs. Tenant-owned jobs must enumerate active tenant IDs and execute independently with tenant context. Add tenant ID, actor ID, action, resource type/ID, purpose/reason where sensitive, timestamp, outcome, and correlation ID to append-only audit events. Do not write patient details or credentials to application logs. Pool connection settings and transaction boundaries must be documented and tested under concurrency.

