# CareSync system architecture audit

## Scope and evidence

Read-only inspection of the repository on branch `trupti-2`. No source, configuration, migration, or database was changed. The working tree contains edits to generated Flutter plugin registrants under `frontend/linux`, `frontend/macos`, and `frontend/windows`; those edits were preserved. Status also shows deletions of `backend/CARESYNC_BACKEND_MODULE_OWNERSHIP.md` and `backend/kedar-development`, plus an untracked `backend/docs.zip`; those were left untouched. This Phase 0.2 review updates architecture documents only. No tests were run.

Evidence references below are repository-relative. See [API_CONTRACTS.md](API_CONTRACTS.md), [DATABASE_DESIGN.md](DATABASE_DESIGN.md), and [IMPLEMENTATION_ROADMAP.md](IMPLEMENTATION_ROADMAP.md) for detailed inventories and recommendations.

## Existing system

- Backend: Java / Spring Boot application under `backend/src/main/java/com/caresync/backend`, organized into hospital, membership, security, patient, appointment, department, doctor, OPD, facility, staff, reference, pharmacy, lab, billing, and reports packages.
- Persistence: Spring Data JPA / Hibernate. Flyway is included and ordered SQL migrations `V1`–`V12` are in `backend/src/main/resources/db/migration`.
- Runtime defaults: `application.properties` selects a file-backed SQLite JDBC URL unless overridden. Separate `application-local.properties`, `application-postgres.properties`, and `application-neon.properties` exist. Local/Postgres profiles configure Hibernate schema update; Neon uses environment-backed connection settings. PostgreSQL and SQLite drivers are dependencies. Production profile safety and migration ownership need review before deployment.
- Security: stateless Spring Security, bearer JWT filter, BCrypt password encoder, refresh-token persistence, hospital membership lookup, and request-scoped tenant context exist. Role checks are primarily URL matcher rules in `SecurityConfiguration`; selected newer services also enforce role and ownership checks.
- Frontend: Flutter app has SQLite/Drift persistence and remote clients. It was inspected read-only. No frontend files were changed.

## Module audit summary

| Module | Status | Evidence and limits |
|---|---|---|
| Hospital registration/platform review | IMPLEMENTED BUT NOT FULLY VERIFIED | Current `HospitalManagementService.submit()` creates pending registrations; platform approve/reject routes are used by `hospital_api_client.dart`; approval assigns a 12-digit ID and creates `HOSPITAL_SUPER_ADMIN` membership. Concurrent ID tests exist but were not run. Phase 0.2 business direction no longer requires human approval for new registration; preserve legacy routes while adding a compatible direct activation path. |
| Authentication and refresh | IMPLEMENTED BUT NOT FULLY VERIFIED | `security/AuthController.java`, `AuthService.java`, `AccessTokenService.java`, `BearerTokenFilter.java`; auth/token/migration tests exist. No live revoked-token, tenant-concurrency, or deployment-secret validation was run. |
| Membership and tenant context | PARTIALLY IMPLEMENTED | `MembershipService.allowsAuthenticationOrRefresh()` accepts a hospital account with no membership row; `TenantContextFilter` then binds no context. Newer services requiring context fail closed, but legacy `AccessContext` and facilities/OPD paths can use principal numeric Hospital ID. No RLS. |
| Patients | IMPLEMENTED BUT NOT FULLY VERIFIED | `patient/PatientController.java`, `PatientService.java`, tenant-qualified UUID lookup. `PatientManagementControllerTests` covers cross-hospital UUID lookup/update denial, body tenant spoofing, scoped search, concurrent request isolation, and revoked membership. Tests were not run; database constraints/RLS remain gaps. |
| Appointments | IMPLEMENTED BUT NOT FULLY VERIFIED | `appointment/AppointmentController.java`, `AppointmentService.java`, tenant-aware repositories. `AppointmentControllerTests` covers cross-hospital appointment rejection and concurrent booking. Tests were not run; broader endpoint and RLS coverage remain unverified. |
| Departments and doctors/schedules | IMPLEMENTED BUT NOT FULLY VERIFIED | `department/DepartmentService.java`, `doctor/DoctorProfileService.java`, `DoctorSchedulingService.java`; controller tests exist. Full endpoint authorization and tenant-negative coverage unverified. |
| OPD visits and vitals | PARTIALLY IMPLEMENTED | `opd/OpdVisitService.java`, `VitalsService.java`; numeric hospital ID and UUID coexist. Queue/detail reads rely on controller-passed principal ID without explicit TenantContext comparison; create/status/vitals have stronger context checks. `BusinessApiTests` exists; add focused endpoint tests. |
| Facilities (wards/rooms/beds) | PARTIALLY IMPLEMENTED | `facility/*Service.java`, controllers and repositories scope primary operations by principal-derived numeric ID; parent ward/room checks are scoped. Service does not require TenantContext; membership-less legacy account risk applies. Facility tests exist; cross-tenant coverage needs confirmation. |
| Staff | PARTIALLY IMPLEMENTED | `staff/StaffService.java` scopes lists/lookups/writes by `AccessContext.hospitalId()` and validates same-tenant department. No unqualified primary aggregate lookup observed. `StaffCreateRequestMapperTests` and request tests exist, but no controller isolation suite found; legacy role mismatch remains. |
| Pharmacy | PARTIALLY IMPLEMENTED | `pharmacy/PharmacyService.java` scopes inventory, batches, patients, references and dispensing by numeric ID; linked visit/prescription checks exist. No pharmacy-specific test suite found; invoice-style aggregate/link constraints and UUID canonicalization remain. |
| Laboratory | PARTIALLY IMPLEMENTED | `lab/LabService.java` scopes test/order lookups, result updates and patient/doctor/visit/test links by numeric ID. No lab-specific test suite found; list loads full tenant set before in-memory status filtering. |
| Billing | PARTIALLY IMPLEMENTED | `billing/BillingService.java` scopes invoices, payments, patient/visit/admission references by numeric ID; item source `itemType/itemId` is not resolved. `BillingServiceTests` exist; no cross-tenant invoice test found. |
| Reports | PARTIALLY IMPLEMENTED | `ReportService.java` uses hospital-keyed payments, invoice, inventory, lab and staff count queries; `BusinessApiTests` covers selected outstanding/revenue and stock-report calculations, but not two-tenant noninterference. Flutter dashboard stats call has no matching route. |
| Admissions, prescriptions, visits compatibility APIs | PARTIALLY IMPLEMENTED | `ReferenceController.java` exposes only scoped POST create operations; `ReferenceService` validates linked patient/visit/doctor/admission/prescription within numeric tenant. No dedicated Reference test class found; Flutter legacy workflows exceed available routes. |
| Database RLS / tenant-aware background processing | NOT IMPLEMENTED (evidence not found) | No RLS policies or tenant-aware background-job framework found in migrations or Java source. Existing cleanup jobs cover registration/refresh-token lifecycle only. |
| Subscription lifecycle and platform analytics | NOT IMPLEMENTED (evidence not found) | No subscription domain or platform analytics controller/service found. |

“Implemented” refers to source evidence, not an independently passing test run. Test files listed in the repository are available evidence only, not executed evidence.

## Architecture direction

Use shared PostgreSQL database and schema with a non-null tenant key on each hospital-owned business aggregate, composite tenant-consistent foreign keys, scoped repository APIs, and PostgreSQL Row-Level Security as defense in depth. Keep platform identity and hospital identity separate. Resolve tenant only from the authenticated account plus an active membership; do not accept a tenant key as authorization input. The transition and trade-offs are in [MULTI_TENANCY.md](MULTI_TENANCY.md).

## Main risks

1. Legacy `/api/*` matchers include platform `SUPER_ADMIN`; inspected legacy services generally reject null platform tenant through `AccessContext`, but authentication permits hospital accounts with no membership row and role matchers omit `HOSPITAL_SUPER_ADMIN` on many legacy routes.
2. Two hospital identifier forms are present: UUID in newer tenant context and numeric 12-digit ID in legacy modules. A conversion boundary is needed.
3. Hibernate `ddl-auto=update` appears in default/local/Postgres properties; schema mutation must be controlled by migrations for production.
4. Credential-bearing literals/configuration are present in local/Postgres properties, `backend/run-local.cmd`, the H2-to-Postgres helper, and hard-coded local demo-account bootstrap logic. Values are intentionally omitted. See [PRODUCTION_READINESS.md](PRODUCTION_READINESS.md).
5. API compatibility is mixed: existing Flutter calls legacy unversioned routes and versioned routes, with missing paths and incompatible payloads. See [API_COMPATIBILITY_MATRIX.md](API_COMPATIBILITY_MATRIX.md).

