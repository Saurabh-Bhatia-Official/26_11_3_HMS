# Database design audit and target

## Existing persistence

`backend/src/main/resources/application.properties` defaults to file-backed SQLite and Hibernate `ddl-auto=update`; local and Postgres profiles also configure update. `application-neon.properties` reads connection values from environment. PostgreSQL, SQLite, Flyway, and H2 test support are present in `backend/pom.xml`; the test profile defaults to H2, with a separate Postgres test profile. Ordered migrations `V1`–`V12` cover hospital/auth, memberships, patients, departments/time zone, doctor schedules, appointments, staff, OPD vitals and counters. An additional SQL file under `backend` has a malformed-looking filename outside Flyway's migration directory; verify whether it is an accidental artifact before changing it. No migration was executed.

Exact migration inventory inspected: `src/main/resources/db/migration/V1__create_hospital_and_auth_foundation.sql`, `V2__create_auth_refresh_and_security_audit.sql`, `V3__create_hospital_memberships.sql`, `V4__create_patients.sql`, `V5__create_departments_and_hospital_time_zone.sql`, `V6__create_doctor_profiles.sql`, `V7__create_doctor_schedules_and_exceptions.sql`, `V8__create_appointments_and_events.sql`, `V9__create_staff_and_staff_departments.sql`, `V10__align_opd_visits_uuid_references_safely.sql`, `V11__create_opd_vitals.sql`, and `V12__create_opd_token_counters.sql`; archived references are `src/main/resources/db/migration-archive/V1__create_hospital_memberships.sql.reference`, `V2__create_patients.sql.reference`, and `auth_security_hardening.sql.reference`. The unusual root-level `backend/V10__align_opd_visits_uuid_references_safely.sql}` is outside the Flyway migration folder and was not executed.

Profiles with Hibernate schema mutation: `src/main/resources/application.properties` (`update`), `application-local.properties` (`update`), and `application-postgres.properties` (`update`). `application-neon.properties` does not declare a DDL mode, so inherits default `update` unless overridden; treat it as effectively update-enabled. Test profile `application-test.properties` is `create-drop` with Flyway disabled; Postgres test profile is `validate` with Flyway enabled and clean disabled. Local profile also sets Flyway baseline version 8, which needs a baseline/history compatibility review against the checked-in V1–V12 migrations. Do not run either profile against an existing/shared database during review.

Credential-bearing configuration key inventory (values intentionally omitted): literal datasource URL/username/password keys are present in `src/main/resources/application-local.properties` and `application-postgres.properties`; `backend/run-local.cmd` also assigns `CARESYNC_JWT_SECRET`. `backend/scripts/H2ToPostgresMigration.java` contains username/password configuration variables with literal fallback settings as well as environment/property inputs. Environment-backed datasource URL/username/password keys are in `application-neon.properties`; default datasource, JWT secret and bootstrap username/password placeholders are in `application.properties`. Test datasource URL/username/password keys are present in `src/test/resources/application-test.properties` and `application-postgres-test.properties` (test-only). See [PRODUCTION_READINESS.md](PRODUCTION_READINESS.md) for the safe transition. No values are copied into documentation.

## Current domain and tenant key coverage

| Data | Existing evidence | Target ownership |
|---|---|---|
| Hospital, registration, ID allocation | `hospital/entity/*`; V1 | Hospital is tenant root; registration/allocation are platform control-plane records. |
| Accounts, refresh tokens, security audit | `security/*`; V1–V3 | Account may be platform-level or hospital-member; refresh token follows account/session; security audit must carry nullable tenant scope and actor. |
| Membership and membership audit | `membership/*`; V3 | Membership belongs to one hospital; audit event carries hospital and actor. |
| Patients/records | `patient/entity/*`; V4 | Hospital-owned; tenant-consistent links; patient data needs sensitive-data controls. |
| Departments, doctors, schedules/exceptions | respective `entity/*`; V5–V7 | Hospital-owned, including linked membership and department. |
| Appointments/events | `appointment/entity/*`; V8 | Hospital-owned; event tenant must match appointment. |
| Staff/departments | `staff/entity/*`; V9 | Hospital-owned and tenant-consistent department links. |
| OPD visits/vitals/token counters | `opd/entity/*`; V10–V12 | Hospital-owned; visit, patient, doctor, vitals and counter must use same tenant key. Current numeric ID plus UUID mix requires normalization. |
| Facilities, pharmacy, lab, billing | entity/repository sources exist; inspect migration coverage in detail during implementation design | Hospital-owned; add explicit tenant key where missing and composite FKs for every relationship. Do not infer persistence completeness from Java entity existence. |
| Admissions, prescriptions, visits reference records | `reference/*` | Hospital-owned; migration/schema and workflow completeness need confirmation. |

## Gaps and target constraints

The repository has both UUID `Hospital` foreign keys and numeric `hospital_id` discriminator fields. `HospitalScopedEntity` has a globally unique UUID and numeric tenant ID but is not the mapped superclass for every JPA entity. Tenant ownership therefore cannot be assumed uniform. Inventory each table and FK from PostgreSQL catalogs before rollout.

The precise current mapping is in [TENANT_ID_MIGRATION_PLAN.md](TENANT_ID_MIGRATION_PLAN.md). In brief, `Hospital.id` UUID is canonical; public Hospital ID is a separate unique 12-digit Long; Account ID is Long; Membership ID is UUID and references Hospital UUID; the legacy numeric `hospital_id` is reused as a discriminator in staff, pharmacy, laboratory, billing, facility, reference and OPD data, and OPD stores both forms. Repositories/DTOs across those modules still accept numeric tenant/resource identifiers. Do not migrate until each actual table and relationship is mapped and validated.

For every tenant aggregate, require non-null canonical UUID tenant key, tenant-scoped unique constraints, and composite foreign keys enforcing same-tenant relationships. Use `(hospital_uuid, created_at, id)` for time-ordered feeds where justified; `(hospital_uuid, status, created_at)` for queues; and `(hospital_uuid, normalized natural key)` for tenant-local uniqueness. Avoid unnecessary duplicate indexes and validate with representative explain plans.

Use Flyway as the sole production schema-change mechanism. Set Hibernate DDL to `validate` (or `none` where appropriate) in production; do not use `update`. Migrations must be additive/expand-migrate-contract, reviewed, checksummed, tested on PostgreSQL, and have explicit rollback/recovery notes. Existing migration history should remain immutable; corrections require forward migrations.

## RLS and transaction context

RLS policy feasibility and required safeguards are specified in [MULTI_TENANCY.md](MULTI_TENANCY.md). RLS policies must fail closed with no tenant setting and be tested with the same non-owner role used by the app. Connection-pool reuse is a required test dimension.

## Backups and recovery

Select managed PostgreSQL point-in-time recovery plus encrypted scheduled logical backups, retention tiers, access separation, and restore drills. Define RPO/RTO, key rotation, backup deletion policy, and tenant-level export/deletion workflows with legal review. A backup that has never been restored is not verified recovery. No existing database was inspected or modified in this phase.

