# Security design and findings

## Current controls found

Stateless Spring Security and JWT validation; BCrypt password encoder; token rotation/reuse handling; account/membership/hospital status checks; request-scoped tenant context for newer services; exact-origin CORS validation; security headers; URL role rules and deny-all fallback; registration rate limiter; auth and selected business audit events; multipart/header size limits; health endpoint with details hidden. Evidence is in `security/*`, `tenant/*`, hospital registration classes, and `application.properties`.

## Material gaps / review items

1. Many legacy services do scope primary queries using numeric principal Hospital ID, but active membership is not universally mandatory: `MembershipService.allowsAuthenticationOrRefresh()` accepts accounts with no membership, and `AccessContext` does not require TenantContext. Legacy URL matchers include platform SUPER_ADMIN and omit HOSPITAL_SUPER_ADMIN in several families. Make platform denial explicit and require active membership everywhere.
2. Local/Postgres configurations and default/inherited profiles use Hibernate schema update. `application-neon.properties` inherits default update unless overridden. Prevent automatic schema mutation in production and use Flyway only.
3. `application-local.properties` and `application-postgres.properties` contain literal datasource username/password keys; values are omitted here. Move them to managed configuration through a separately reviewed change; no rotation was performed in this documentation phase.
4. Default datasource is SQLite despite PostgreSQL being target. Production startup must fail if required PostgreSQL/secrets/profile settings are missing.
5. No RLS policies or tenant connection-pool safeguards were found. Selected patient and appointment cross-tenant integration test cases exist, but were not run and do not cover all legacy endpoints; comprehensive legacy isolation evidence is missing.
6. Authorization is largely path/method role-based; add service-level permission checks on all business operations and object relationships.
7. Healthcare data encryption, field-level protection, retention/deletion, access review, incident response, and privacy controls need documented operational ownership.
8. Rate limiting is present for public hospital registration; login, refresh, and sensitive search endpoints need abuse controls and monitoring.
9. `security/AuthAccountBootstrap.java` seeds hard-coded demo accounts, including a platform role, on an empty account table when bootstrap username/password are blank. It has no visible profile guard; production boot must not seed these accounts.

For exact per-route observations, current platform/hospital roles and identifier mapping, see [ENDPOINT_TENANT_AUDIT.md](ENDPOINT_TENANT_AUDIT.md), [ROLE_PERMISSION_MATRIX.md](ROLE_PERMISSION_MATRIX.md), and [TENANT_ID_MIGRATION_PLAN.md](TENANT_ID_MIGRATION_PLAN.md). PostgreSQL role, RLS and pool design is in [POSTGRES_RLS_DESIGN.md](POSTGRES_RLS_DESIGN.md).

## Required target controls

TLS at every public hop; secure proxy headers and HSTS at edge; managed secret/signing-key storage and rotation; least-privilege app/migration/database roles; PostgreSQL TLS and encrypted storage/backups; encrypted sensitive exports; request DTO validation and safe error handling; CSRF posture reviewed if browser cookies are introduced; strict CORS; per-route and per-account rate limits; immutable audit; structured redacted logs; dependency/SBOM scanning; patch process; health/readiness checks without sensitive details; monitoring and alerting; restore drills; incident response and breach notification playbook.

Use data minimization and purpose-limited access for patient records. Keep tokens, passwords, medical payloads and identifiers out of routine logs. Define retention and deletion with legal counsel and hospital obligations.

## India compliance review

Obtain qualified Indian legal/privacy review for applicability and implementation of the Digital Personal Data Protection Act, 2023 and rules/commencement notifications in force at deployment; Information Technology Act/SPDI framework and applicable rules; CERT-In directions and incident/log retention obligations; and health-sector policies or contractual requirements applicable to each deployment. This repository inspection does not establish compliance or applicability conclusions.

