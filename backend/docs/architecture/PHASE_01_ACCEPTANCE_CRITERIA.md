# Phase 1 acceptance criteria

Phase 1 is not authorized to begin implementation until architecture review and approval. These criteria define a reviewable completion gate.

## Decisions and inventory

- Approved role/permission matrix separates platform Super Admin from hospital administration and defines each clinical/financial operation.
- Full endpoint inventory and Flutter compatibility decisions cover every observed route, method, request/response field, status/error shape, identifier, and offline conflict rule.
- Canonical tenant UUID mapping includes every table, entity, repository, DTO, token claim and public API identifier; row counts/orphans are known before migration design.
- All current accounts are reconciled to active/inactive membership; no tenant endpoint is reachable by a hospital account without the required active membership.
- Demo account seeding and static credential literals are disabled in production; only explicit development profiles can create local fixtures.
- New hospital registration follows the approved no-human-approval workflow, allocates both IDs, and provisions the initial account and membership atomically; existing pending rows and approval-route callers have an approved compatibility disposition.
- All production profiles and credential-bearing property keys have owners and deployment sources; no committed runtime credential literals remain in the approved target deployment design.
- Production boot fails safely unless PostgreSQL, migrations, secrets and TLS-related deployment requirements are configured as reviewed.

## Security implementation and database

- Every hospital-owned read/write/search/count/list/update/delete derives tenant from validated principal + active membership, never a request tenant identifier.
- Every linked-resource write verifies same-tenant ownership; composite FKs reject cross-tenant relations.
- Platform Super Admin has no clinical/financial route permission; separate support access is disabled unless approved and requires scoped reason/time-bound audit.
- PostgreSQL migrations are additive and tested; Hibernate production mode is `validate`/non-DDL; separate runtime and migration roles are in place.
- RLS is enabled and forced on all approved tenant tables; runtime is not owner/BYPASSRLS; missing context denies rows and writes.
- Tenant GUC is transaction-local and tests prove no leakage across pooled connections, exceptions, concurrency, retries, and background jobs.

## Compatibility and test evidence

- Existing Flutter/Drift files and local workflow are unchanged unless a later, separately approved scope explicitly changes them.
- Each compatibility gap has an accepted migration plan and consumer telemetry/rollback path before routes are changed.
- PostgreSQL integration tests pass for the 12 required scenarios in `TESTING_STRATEGY.md`, plus every endpoint in `ENDPOINT_TENANT_AUDIT.md` has read/write isolation tests appropriate to its operation.
- Contract tests cover DTO validation, identifier conversions, pagination, status codes and error shapes from actual Flutter request examples.
- Backup restore, migration rehearsal, observability, alerting, RPO/RTO and incident response evidence is attached.
- No feature is labeled verified without test run evidence from the intended PostgreSQL and runtime roles.

## Operational sign-off

Before release, named owners approve migration plan, privacy/legal review, security threat model, backup/recovery plan, monitoring, deployment and rollback procedure. No live database migration or production access occurs during documentation or architecture review.

