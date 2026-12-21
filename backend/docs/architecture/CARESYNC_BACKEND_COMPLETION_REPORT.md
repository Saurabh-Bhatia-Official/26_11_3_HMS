# CareSync Backend Consolidated Completion Review

**Repository:** `C:\Users\trupt\26_11_3_HMS2`  
**Branch inspected:** `trupti-2`  
**Review date:** 2026-11-28  
**Review type:** Source and documentation integration review; no production behavior changes.

## 1. Executive summary

The repository contains substantial Spring Boot functionality across authentication, tenant membership, hospital provisioning, patients, staff/doctors, scheduling, appointments, OPD, IPD, facilities, laboratory, pharmacy, billing, reports, and hospital settings. Most hospital APIs resolve tenant scope from authenticated membership and use scoped repository methods. Appointment history, selected security events, and some clinical row author fields already provide partial auditability.

This review found integration and deployment gaps that prevent a production-readiness claim. The legacy Flutter IPD bed pull requests `/api/admissions/beds`, while the backend declares facility bed endpoints under `/api/v1/facilities/beds`; the models and identifier semantics differ. V18 and V19 assume pre-existing Pharmacy and Billing tables not established by V1–V20. The Neon profile has `ddl-auto=validate` and Flyway disabled; this task did not apply any schema. The generic audit schema omits hospital, membership, resource, outcome, and correlation attribution. Fresh source compilation was not achieved in the most recent focused run because Maven skipped compilation (`Nothing to compile`).

No narrow, policy-independent backend fix was justified by this review. No application source, migration, configuration, database, or frontend file was changed. The progress and inventory documents were updated and this report was created.

## 2. Module status

No module is classified `COMPLETE_AND_TESTED`: the latest focused Maven invocation did not freshly compile current source.

| Module | Status | Integration/security findings | Remaining work |
| --- | --- | --- | --- |
| Authentication and authorization | `IMPLEMENTED_TESTS_MISSING` | Stateless JWT flow; refresh rotation/replay checks; account/membership state revalidated. Hospital routes get active membership context. Generic auth audit stores type/account/time only. | Fresh compile; review production key rotation, rate limiting, lockout policy and log-redaction coverage. |
| Super Admin and provisioning | `IMPLEMENTED_TESTS_MISSING` | Explicit `/api/v1/platform/**` SUPER_ADMIN matcher and service checks. Approval creates hospital/account/membership in a transaction. Platform role has no implicit hospital clinical scope. | Fresh tests; provisioning lifecycle and account credential delivery decisions; richer platform audit resource attribution. |
| Membership and tenant isolation | `IMPLEMENTED_TESTS_MISSING` | TenantContext derives account, membership UUID, hospital UUID/public ID and role from server-resolved membership; AccessContext verifies principal match. Scoped repositories are used across reviewed modules. | Fresh tests; multi-hospital account policy and legacy account identity/backfill policy remain unresolved. |
| Patient management | `IMPLEMENTED_TESTS_MISSING` | UUID API and tenant-scoped list/detail/update; VIP/notes fields exist in backend and additive V13 source. Create retry compares payload; update audit is transactional. | Fresh compile; verify V13 deployment baseline and Flutter payload round-trip. |
| Staff management | `PARTIALLY_IMPLEMENTED` | Tenant-scoped CRUD and numeric staff IDs. DoctorProfile membership is distinct from legacy staff identity; V17 adds an explicit staff link with auditable reason. | Confirm account/onboarding association workflow, deactivation semantics, and fresh regression tests. |
| Doctors, departments and scheduling | `IMPLEMENTED_TESTS_MISSING` | UUID doctor/department APIs; schedule and appointment references use hospital scope. Staff link must be explicitly mapped; no name/email inference. | Fresh tests; define lifecycle/onboarding policies where needed. |
| Appointments | `IMPLEMENTED_TESTS_MISSING` | `/api/v1/appointments` uses UUIDs, tenant scoping, state transition validation, doctor-slot conflict checks, and appointment event history with membership/resource attribution. | Fresh regression tests; confirm remote contract against current UI revisions. |
| OPD and consultation | `IMPLEMENTED_TESTS_MISSING` | `/api/v1/opd/visits` workflow and UUID consultation/vitals routes use authenticated hospital context; consultation writes are doctor-authorized; appointment check-in shares a transaction. | Fresh tests; standalone clinical audit history is absent; reconcile server integer visit IDs with client local/server UUID mapping. |
| IPD, admissions, beds and discharge | `IMPLEMENTED_TESTS_MISSING` | `/api/ipd/admissions` and care writes are tenant-scoped; V15 uses composite hospital relationships and active-bed indexes; cancellation locks admission and bed. | Fresh tests; resolve the bed-pull contract mismatch; validate V15–V17 PostgreSQL migrations against a supported baseline before deployment. |
| Facilities and beds | `PARTIALLY_IMPLEMENTED` | Backend declares hospital-scoped `/api/v1/facilities/{wards,rooms,beds}` endpoints and authenticated scope. | Flutter legacy bed pull endpoint/bed number contract does not match UUID facility API; reconcile without unscoped writes. |
| Laboratory | `PARTIALLY_IMPLEMENTED` | Tenant-scoped numeric patient/test/order IDs; visit UUID and numeric visit ID can be resolved and checked against the patient. Result writes lock orders; duplicate parameter names and configured parameter sets are validated; corrections are rejected pending amendment workflow. | Existing Flutter create/result payload and order identifier contract are not fully compatible with backend DTO/routes. Define amendment/approval policy before enabling corrections. |
| Pharmacy | `PARTIALLY_IMPLEMENTED` | Tenant-scoped catalogs and stock; batch/medicine locking and guarded decrement; dispense idempotency support in V18 source. | V18 assumes `public.dispensings` exists outside V1–V20; verify schema prerequisite. UI write/dispense idempotency integration is incomplete. Define reversal/prescription policies. |
| Billing, payments and refunds | `PARTIALLY_IMPLEMENTED` | Tenant-scoped invoice/payment access; invoice lock serializes payment balance changes; V19 provides payment idempotency source. No refund API was found. | V19 assumes `public.invoice_payments` exists outside V1–V20. Flutter write contract and numeric IDs need reconciliation. Refund/tax/reversal policies are unresolved. |
| Reports and dashboard | `PARTIALLY_IMPLEMENTED` | Hospital-scoped aggregate queries; dashboard date boundaries use configured hospital timezone; revenue uses paise. | Confirm query indexes/performance and reconcile current dashboard DTO versions; fresh tests required. |
| Hospital settings | `IMPLEMENTED_TESTS_MISSING` | Current supported profile/time-zone operations use `/api/v1/hospitals/me` and authenticated tenant context. | “Settings” coverage is limited to implemented profile/time-zone configuration; audit history and broader settings are not established. |
| Security and clinical audit | `PARTIALLY_IMPLEMENTED` | Auth, membership, appointment, and doctor-staff events exist; some OPD/IPD business rows retain authorship. | Generic schema lacks membership/hospital/resource/outcome/correlation; Lab/Pharmacy/Billing centralized events absent in reviewed paths; V21 remains a proposal. |

## 3. Critical integration and security findings

### P0/P1 deployment blockers

1. **Schema application path:** `application-neon.properties` declares Hibernate validation and Flyway disabled. No migration was run. Deployment must explicitly provision/apply the needed schema before starting this profile; current repository configuration does not perform that step.
2. **Migration prerequisites:** V15 documents that it requires existing facilities, visits, patients, staff and department tables. V18 requires `public.dispensings`; V19 requires `public.invoice_payments`. Those Pharmacy/Billing tables are not created by V1–V20. These migrations cannot be treated as a self-contained fresh-install chain without a verified baseline or approved migration work.
3. **Bed synchronization mismatch:** Flutter `HmsSyncService.pullLatestChanges()` calls `GET /api/admissions/beds`, consumes `bedNumber`, and updates local beds by `bed_no`. Backend facility APIs are `/api/v1/facilities/beds` and use facility UUID/tenant scope. No backend route for the legacy path was found. This pull cannot be assumed to reconcile occupancy correctly.
4. **Audit attribution gap:** Generic security events are account/type/time only. Tenant events therefore lose verified membership/hospital/resource identity. A dedicated additive V21 ledger is recommended; V21 must remain uncreated and unexecuted until its event semantics and deployment baseline are accepted.

### Cross-module integrity

- Patient ownership is checked before Lab and Billing associations are persisted; visit/admission UUIDs are resolved and validated against the patient. Client-provided patient name/UHID are not used as the canonical values by the inspected create paths; values are loaded from the tenant-owned patient record.
- Appointment check-in locks the appointment before checking for a duplicate visit, validates patient/doctor associations, and updates appointment state in the same service transaction.
- IPD care operations load the hospital-owned admission and use admission locking. V15 defines tenant-safe composite FKs to patient, visit, facility and staff resources and partial active-bed/active-patient indexes. PostgreSQL execution was not performed, so SQL compatibility and operational lock guarantees remain source-reviewed only.
- Pharmacy dispensing locks medicine/batch inventory and guards decrements; keyed retry fingerprints the request and persists stock changes transactionally. No live DB concurrency test or production run was performed in this review.
- Billing payment processing locks the invoice, checks remaining balance, and supports optional same-invoice idempotency. Refund/reversal behavior is absent and requires an explicit policy.
- Reporting uses authenticated tenant identity and hospital-local date/time boundaries. Reports are source-reviewed; query efficiency under real datasets was not measured.
- UUID identifiers dominate hospital, patient, doctor, appointment, visit, admission and facility APIs. Legacy staff, Lab, Pharmacy, Billing and some OPD internals still use numeric IDs. Current DTOs accept selected UUID and numeric reference pairs and validate them server-side; compatibility must be checked per consuming frontend workflow.

### Frontend contract gaps found in source

- Bed pull: `/api/admissions/beds` + `bedNumber`/`bed_no` versus backend `/api/v1/facilities/beds` + facility UUID and status APIs.
- Lab: backend `POST /api/lab/orders` requires tenant-valid numeric `patientId` and `testId`; result route is numeric order ID and request property is `results`. Existing architecture notes identify client use of local order number/`parameters`; confirm against the exact current screen revision before any contract change.
- Billing: backend invoice create requires numeric `patientId`, item fields and optional UUID references; payment create targets numeric invoice ID and may take `idempotencyKey`. The remote UI repository currently exposes invoice reads, not a complete online write mapping in the reviewed class.
- OPD/appointments: online clinical client calls `/api/v1/appointments`; OPD remote client includes integer server visit IDs and UUID aliases. Keep the distinction explicit in sync mapping and never substitute client-local row IDs for server IDs.
- Patient and dashboard read paths use existing remote clients; patient mapping must retain VIP/notes and dashboard response envelope mapping must match current DTO (source code was inspected, no frontend files changed in this review).

## 4. Migration inventory and prerequisites

| Version | Purpose/status in source | Integration note |
| --- | --- | --- |
| V1–V12 | Auth/hospital, membership, patient, department/doctor, scheduling/appointments, staff, OPD alignment/vitals/token tables | Some legacy operational/facility tables are assumed to exist from the prior Hibernate schema rather than created by this sequence. |
| V13 | Patient VIP and notes | Additive source; not executed. |
| V14 | OPD consultations | Additive source; not executed. |
| V15 | IPD admission/care tables and tenant UUID relationships | Explicit facility/visit/staff preflight; assumes those earlier legacy tables exist. PostgreSQL-only SQL not executed. |
| V16 | IPD cancellation and assigned doctor membership | Additive source; not executed. |
| V17 | DoctorProfile↔Staff mapping and append-only mapping audit | Additive source; not executed. |
| V18 | Pharmacy dispensing idempotency | Assumes `public.dispensings` exists; not created in V1–V20. |
| V19 | Payment idempotency | Assumes `public.invoice_payments` exists; not created in V1–V20. |
| V20 | Adds `HOSPITAL_ADMIN` to membership role check | Assumes existing constraint name `ck_membership_role`; not executed. |
| V21 | Audit ledger | Proposal only; not created, not executed. |

No migration has been executed in this review. No PostgreSQL database was inspected. A Flyway-only fresh-install path and a supported upgrade baseline are not established by repository source alone.

## 5. Tests actually executed and provenance

The most recent single focused command was:

```text
mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=AuthControllerTests,MembershipControllerTests,DoctorProfileControllerTests,AppointmentControllerTests,IpdControllerTests,PatientManagementControllerTests' test
```

Environment reported Oracle JDK 21.0.12 and Maven 3.9.16. Maven said `Nothing to compile` for main and test source. Six Surefire reports written during this invocation show:

| Suite | Tests | Passed | Failed | Errors | Skipped |
| --- | ---: | ---: | ---: | ---: | ---: |
| AuthControllerTests | 23 | 23 | 0 | 0 | 0 |
| MembershipControllerTests | 5 | 5 | 0 | 0 | 0 |
| DoctorProfileControllerTests | 10 | 10 | 0 | 0 | 0 |
| AppointmentControllerTests | 10 | 10 | 0 | 0 | 0 |
| IpdControllerTests | 15 | 15 | 0 | 0 | 0 |
| PatientManagementControllerTests | 13 | 13 | 0 | 0 | 0 |
| **Total** | **76** | **76** | **0** | **0** | **0** |

**Provenance limitation:** Maven's final process exit code was not captured. These tests ran using existing compiled classes; they do not prove current source compiles. Treat current code as unverified until fresh main/test compilation and focused tests complete. No full suite ran. No separate command was repeated during this consolidation review because the immediately preceding invocation already ran these suites and made no source correction afterward.

`git diff --check` returned exit code 0 for the tracked progress update. Git emitted LF-to-CRLF advisory warnings for existing working-copy files; no line-ending conversion was applied intentionally.

## 6. Deployment readiness blockers and decisions

- Establish the supported schema baseline for legacy facility/visit tables and Hibernate-created Lab, Pharmacy, and Billing tables; reconcile V15/V18/V19 prerequisites.
- Approve and execute a controlled migration deployment process before enabling Neon `validate` against the new entities/columns. This review did not connect to Neon.
- Reconcile Flutter bed API contract and ensure UUID-based tenant-scoped bed identity; no frontend modification is authorized by this review.
- Decide Lab result verification, amendment, and correction permissions.
- Decide prescription-linked versus counter dispensing, dispense reversal, refunds, tax/pricing authority, and historical financial record correction.
- Decide legacy account/membership linking and multi-hospital account policy; do not infer identity from names or email.
- Decide audit event coverage, outcome semantics, retention, access/export, deletion exceptions, and operational audit access. V21 is only a proposal.
- Resolve Maven/Javac fresh compilation reliability and rerun relevant suites from current source. H2 results do not validate PostgreSQL-only migrations or production concurrency behavior.

## 7. Safety confirmation

- Branch inspected: `trupti-2` (`ahead 1` of `origin/trupti-2` at inspection).
- The worktree was already extensively dirty before this review. Existing modifications/deletions/untracked files were preserved; this review added only documentation updates/report.
- No commit, push, reset, clean, stash, checkout, or branch switch occurred.
- No database connection, migration execution, Neon access, or production access occurred.
- No frontend, Dart, Drift, or SQLite file was modified by this review.
- V13–V20 were preserved exactly; V21 remains documentation-only.
- No credentials or secret values are included in this report.

## 8. Recommended next actions

1. Resolve and verify one supported migration baseline for fresh install and upgrade, without touching production data.
2. Reconcile the bed sync contract as an approved API integration change, preserving UUID and tenant scoping.
3. Complete fresh compilation and focused integration tests with Oracle JDK 21.0.12/Maven 3.9.16.
4. Address Laboratory and Billing/Pharmacy frontend contracts only after reviewing the exact online write flows and confirming business policies.
5. Approve the V21 audit ledger semantics, then implement attribution and focused rollback/redaction/tenant tests.
6. Only after these blockers and a full backend regression pass, consider a completion/production-readiness assessment.

## Addendum — Neon, test provisioning, public Hospital ID, and end-user readiness (2026-11-28)

This addendum extends the integration findings above. No credentials were read, no external database was contacted, and no migration was applied.

### Neon configuration and migration readiness

- `application-neon.properties` reads `NEON_JDBC_URL`, `NEON_DB_USERNAME`, and `NEON_DB_PASSWORD`; uses PostgreSQL, Hibernate `validate`, and `spring.flyway.enabled=false`. The Neon profile therefore requires a separately reviewed schema deployment before startup; it does not apply V1–V20.
- Default `application.properties` uses file-backed SQLite and `ddl-auto=update`. `application-local.properties` uses `LOCAL_DB_*` and `ddl-auto=update`. `application-postgres.properties` uses `LOCAL_DB_*` and `ddl-auto=update`; it is not a safe production schema-management substitute. V13–V20 remain unexecuted. No configuration was changed.
- No dotenv library or Spring `.env` import was found. `backend/.env` exists and is git-ignored; its contents were not read. The local launch script creates a process-scoped JWT secret and starts the `local` profile. Neon variables must be provided through the deployment environment/secret manager; `.env` loading is not established.
- No exact non-production Neon project/branch/database was confirmed, and no explicit connection/migration approval, credentials review, or recoverable restore point was available in this task. **Neon access and migration execution were not attempted.** No backup/restore point was verified.
- Migration dependency review: V1–V9 provide core auth, hospital, membership, patient, department, doctor/schedule, appointment, and staff structures. V10–V12 assume legacy OPD/visit structures; V13 alters patients; V14 assumes OPD visits; V15 explicitly preflights/uses pre-existing wards, rooms, beds, visits, patients, staff, and staff-department tables; V16 depends on IPD and the membership `(membership_id,hospital_uuid)` unique key from V6; V17 depends on doctor_profiles/staff/memberships; V18 assumes `public.dispensings`; V19 assumes `public.invoice_payments`; V20 assumes `ck_membership_role`. The migration directory does not create all legacy facility/OPD structures, nor Pharmacy/Billing base tables. V18/V19 are not independently applicable to a blank schema.
- Fresh-install and upgrade compatibility are **not verified**. No live catalog/history or production schema was read. Static PostgreSQL SQL review is not execution evidence. Hibernate-generated table/column/index definitions for Lab, Pharmacy, Billing, facilities, and legacy visits are not all represented by the versioned migration set. V21 remains documentation-only.

#### Migration execution checklist and recovery plan (not executed)

1. Select and confirm a dedicated non-production Neon project branch/database by environment identifier; verify it is not production without printing connection details.
2. Obtain explicit migration approval and verify a recoverable point-in-time restore/branch snapshot. Record owner and recovery operator.
3. Capture a schema/migration-history inventory in the non-production target; confirm a supported baseline and the exact prerequisite tables/constraints for V10–V20.
4. Review SQL and expected lock/duration/data effects; rehearse the exact ordered migration set against a disposable PostgreSQL database with representative baseline data. Never substitute H2 validation for PostgreSQL execution.
5. Apply only the approved migration set to the non-production branch using a separate migration role; capture versions/checksums and execution output without secrets.
6. Verify Flyway history, PostgreSQL catalog constraints/indexes, Hibernate validation, tenant-safe FK checks, and module smoke tests.
7. If validation fails, stop writes and use the approved branch restore/PITR recovery procedure. Do not run improvised down scripts or drop/reset tables. Because changes are additive but not all are safely reversible after writes, recovery is restore-forward/restore-point based, not an assumed automatic rollback.
8. Production requires a separate change approval, verified backup/restore plan, maintenance/monitoring plan, and explicit production target confirmation.

### Public Hospital ID behavior

- Internal `Hospital.hospital_uuid` is the primary UUID identity. V1 makes `hospital_id` nullable while pending registration exists, with a unique constraint and 12-digit range check.
- Approval—not public registration—calls `HospitalIdGenerator`. It inserts a row into identity-backed `hospital_id_allocations`; candidate ID is `100000000000 + allocation_number - 1`. The hospital ID unique constraint is the final persistence guard. Approval checks existing IDs and retries allocation up to 32 candidates. This is server-side generation; the client does not submit the identifier at registration. Existing controller tests include a collision case, but its latest test report used existing compiled classes and is not fresh-source verification.
- The public ID does currently block login without the value: `HospitalLoginRequest` requires 12 digits; `/api/auth/hospital-login` compares it to the account's stored numeric hospital ID; Flutter lookup/login requires or sends that value. Thus this added requirement (“do not require end users to enter it for login”) is **not met by current source**. Removing the requirement safely would need a reviewed backend/frontend auth-contract change that resolves the hospital solely from the globally unique authenticated account/membership, not a client-provided tenant selector. No such change was made. Other operational APIs derive scope from authenticated membership after login and do not require clients to provide the public ID.

### Central approval and restricted test-tenant provisioning

- Production onboarding remains registration → SUPER_ADMIN-only review → approval/rejection. The routes are under `/api/v1/platform/**`; security matcher and service require platform SUPER_ADMIN. Approval assigns the ID server-side, provisions the first `HOSPITAL_SUPER_ADMIN` account and active membership transactionally. Hospital users do not get approval permission.
- Flutter has a hospital API client with registration/approval calls, but source search found no central approval screen using the platform review calls. The backend approval API exists; the approval UI is absent/unverified.
- A separate controlled test process can preserve the production workflow: an operator submits a clearly named test registration in a confirmed non-production environment, then an authorized test SUPER_ADMIN approves it through the existing platform API or approved deployment tooling. This provisions a real test tenant and initial administrator without an unauthenticated bypass. Before allowing users, verify the account/membership role, active status, hospital UUID/public ID mapping, login, and cross-tenant denial.
- Existing `DevWardAdminBootstrap` is `dev`-profile-only and requires explicit username/password, but expects an already approved hospital (default numeric ID 42) and may create an ADMIN account/membership. It does not create/mark a dedicated test hospital and is not accepted as a safe general test-tenant provisioning procedure without an explicit configured test tenant and deployment review. It must not be enabled against production or arbitrary users.
- No dedicated non-production Neon target or designated test hospital was available/created in this review. End-user testing is **not yet ready** because schema baseline and identity provisioning are unverified, not because a central approval screen is missing. Once a controlled test hospital/admin exists, operational test users need not wait for that screen.

### End-user testing readiness matrix

Legend: `Ready*` means source routes/workflows exist but fresh runtime evidence is still required; `Partial` means material integration/schema gaps remain; `Blocked` means the missing baseline/contract prevents a credible end-user test. No row is production-ready.

| Module | Backend API | DB schema | Tenant isolation | Flutter screen | Online integration | Offline integration | Main blocker / test evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Authentication | `Ready*` | Partial | `Ready*` | Present | Partial | Local auth exists | Current online hospital login requires public 12-digit ID; auth suite 23/23 on existing classes, no fresh compile. |
| Hospital admin access | `Ready*` | Partial | `Ready*` | Dashboard/settings present | Partial | Local admin workflows | No dedicated test tenant/provisioning evidence; central approval screen absent, API exists. |
| Patients | `Ready*` | Partial (V13 unapplied) | `Ready*` | Present | Partial | Local-first present | Verify current schema and online VIP/notes sync; 13/13 existing-class report. |
| Doctors and staff | `Ready*` | Partial (V9/V17 plus legacy baseline) | `Ready*` | Present | Partial | Local records present | Staff numeric IDs and DoctorProfile membership identity require explicit mapping; 10 DoctorProfile tests on existing classes. |
| Departments and scheduling | `Ready*` | Partial (V5–V7 baseline) | `Ready*` | Present | Partial | Existing local workflows | No fresh test evidence; doctor/staff association and migration baseline. |
| Appointments | `Ready*` | Partial (V8 baseline) | `Ready*` | Present | `Ready*` | Local workflow exists | UUID API; prior 10-test report used existing classes; verify against current UI contract. |
| OPD and consultations | `Ready*` | Blocked until V10–V14 prerequisites applied | `Ready*` | Present | Partial/`Ready*` client exists | Local-first/outbox exists | Server integer IDs vs client UUID/local IDs; bed/visit acknowledgement and schema baseline; no fresh tests. |
| IPD admissions | `Ready*` | Blocked until V15–V17 prerequisites applied | `Ready*` | Present | Partial | Local-first/outbox exists | Bed pull route mismatch; V15 facility baseline; prior 15 tests used existing classes. |
| Wards, rooms and beds | `Ready*` | Blocked (legacy facility tables not created by migration chain) | `Ready*` source-scoped | Bed board present | Partial | Local bed board exists | `/api/admissions/beds` client path has no matching backend route; IDs are inconsistent. |
| Laboratory | `Ready*` | Blocked/Partial (base tables from schema bootstrap) | `Ready*` numeric tenant scope | Queue/detail present | Partial | Local orders/results exist | Numeric server order/test IDs vs local order numbers; `results` payload contract; no migration baseline. |
| Pharmacy | `Ready*` | Blocked (V18 assumes `dispensings`) | `Ready*` numeric tenant scope | Dashboard/dispense present | Partial/read-oriented repository | Local inventory exists | Online dispense idempotency and database baseline not verified. |
| Billing and payments | `Ready*` | Blocked (V19 assumes `invoice_payments`) | `Ready*` numeric tenant scope | Billing screen present | Partial/read-oriented repository | Local billing exists | Online invoice/payment writes and ID mapping; refunds undefined. |
| Reports and dashboard | `Ready*` | Partial (aggregate tables/bootstrap) | `Ready*` aggregate queries | Dashboard/reports present | Partial/implemented client | Local reports exist | Verify response shape and schema baseline; no fresh report tests. |
| Hospital settings | `Ready*` (profile/time-zone only) | Partial | `Ready*` | Settings screen present | Partial | Local settings exist | Scope limited to profile/time zone; broader settings/audit behavior not established. |

The prior 76-test report is not fresh-source evidence: Maven skipped main/test compilation. No migration test, PostgreSQL test, online end-user session, or offline end-to-end test ran for this addendum. Therefore current **online end-user readiness: BLOCKED pending non-production schema/provisioning and contract reconciliation**; **offline readiness: PARTIAL, source workflows exist but no full offline regression was run**; **future-feature readiness: not required to test current workflows**, except the public ID currently gates hospital login; **production readiness: BLOCKED**.

### Features that should not block current operational testing

- The central Super Admin approval **screen** need not block operations after a designated non-production hospital/admin/membership is provisioned through the existing restricted approval API or reviewed deployment process. Do not bypass approval in production.
- A future-facing screen to display the 12-digit ID need not block patient, appointment, OPD, IPD, laboratory, pharmacy, billing, or reports after authentication. The existing login contract still requires the ID; that is a current blocker to the stricter no-ID-login requirement and needs separate auth/API compatibility work.
- V21 audit ledger and deferred audit UI/export are not prerequisites for isolated non-production workflow testing, but audit limitations remain a production-readiness blocker.
- Refunds, result amendment, prescription/counter policy, broad settings screens, and future reports should not block testing already-supported workflows; do not expose unimplemented actions as supported.

## Scope correction — public registration is current scope; central approval UI is future scope (2026-11-28)

This correction supersedes any ambiguous implication in earlier readiness notes that “registration UI” is absent. **A hospital registration form exists and is current scope.** The missing integration is specifically that the current form is not wired to the backend registration API. The central Super Admin review/approval UI is future scope and must not be treated as a current frontend implementation failure. Backend approval endpoints and authorization remain in scope and unchanged.

### Public registration: inspected end-to-end behavior

**Frontend form and current submit behavior**

- `frontend/lib/features/auth/presentation/screens/login_screen.dart` exposes the “Register New Hospital (Super Admin)” form. `_submitCreateHospitalAndSuperAdmin()` calls local `db.isUsernameTaken()` and `db.hmsDao.createHospitalWithDefaultStaff(...)`, then logs in using the local account/session and displays “Hospital Created!” plus role-account credentials. It does not call `HospitalApiClient.registerHospital()`.
- `frontend/lib/data/remote/hospital_api_client.dart` defines `registerHospital()` for `POST /api/v1/hospital-registrations`; source search found no production call site. The client payload sends hospital name/code/type/address/email and initial administrator fields, but omits optional phone and tax ID fields supported by the backend DTO. Its method expects HTTP 202.
- `frontend/lib/features/hospitals/presentation/screens/hospitals_screen.dart` also registers a hospital through local Drift and creates local role accounts. It is an operational local hospital-management flow, not the public backend registration submission.
- Therefore the current online/public registration form does **not** reach backend persistence. The UI currently communicates that a hospital/admin was created and signs into its local record, while backend public registration semantics are pending and do not immediately create an account. This is a current-scope frontend-to-backend integration gap; no UI/API change was made in this documentation-only correction.

**Backend public registration behavior**

- `POST /api/v1/hospital-registrations` is explicitly `permitAll`, rate-limited by the registration interceptor, validated with `@Valid`, and returns HTTP 202 with `{ registrationId, status, submittedAt }`.
- `HospitalManagementService.submit()` creates a hospital with `PENDING` status and null public 12-digit ID, then persists a `PENDING` registration. It stores a BCrypt password hash and reserves the normalized admin username. It does **not** create an `AuthAccount`, active membership, or operational tenant session at submission.
- Initial administrator provisioning is deferred until platform approval: the approval transaction allocates the public ID, marks the hospital approved, creates the `HOSPITAL_SUPER_ADMIN` account, provisions the corresponding active membership, records reviewer/status, clears the pending password hash/reservation, and writes an audit event.
- Duplicate administrator username/account submissions return 409. The unique pending-username reservation handles races; a duplicate race is translated to conflict. DTO/service validation errors return 400 with a generic invalid-request response. The public registration limiter returns 429. Success is an explicit PENDING response, not approval or account access.
- The backend DTO supports optional phone and tax ID; the current frontend API client mapping omits them. Hospital code/name duplicate policy is not established by a uniqueness constraint in the inspected `Hospital` entity/migration; whether duplicate codes or similar hospital details should be rejected is a product decision, not inferred here.

### Current scope and future scope

| Capability | Scope | Actual status |
| --- | --- | --- |
| Public hospital registration form | Current | Present in Flutter, but the active submit method writes locally through Drift. |
| Backend public registration endpoint and persistence | Current | Implemented: pending hospital + pending registration; no immediate account/membership. |
| Online frontend submission/status/error integration | Current | Missing: `registerHospital()` client exists but has no production caller; pending semantics are not shown by the current form. |
| Duplicate/validation/error handling for online public registration | Current | Backend behavior exists (409/400/429); current form does not exercise these backend responses. |
| Central Super Admin approval/rejection backend APIs | Current backend/security scope | Implemented and protected; remain unchanged. |
| Central Super Admin approval dashboard/review UI/navigation | Future scope | No screen call site found; do not classify as a current-scope failure. |
| Public-ID display screen | Future UI scope | Not required to show the ID for the backend to allocate it. Login contract still currently requires the ID and is a separate auth/API compatibility gap. |

### Controlled non-production test-hospital provisioning

Use the normal approval workflow in an explicitly selected, isolated non-production environment. This is a restricted test-operator procedure, not a new endpoint or approval bypass:

1. Confirm and label the non-production environment and database target; verify migration baseline and backup/restore readiness before testing.
2. Submit a clearly designated test-hospital registration through `POST /api/v1/hospital-registrations`, using a dedicated test administrator account and test-only details. This creates only a pending application; it does not establish operational access.
3. An authorized non-production platform SUPER_ADMIN retrieves it via `GET /api/v1/platform/hospital-registrations` and approves it via `POST /api/v1/platform/hospital-registrations/{registrationId}/approve`. These remain protected by the existing SUPER_ADMIN matcher and service check.
4. Verify the returned hospital UUID/public ID, approved status, created administrator account, and active `HOSPITAL_SUPER_ADMIN` membership. Authenticate the test administrator and verify tenant isolation against a second test tenant before operational testing.
5. Keep test accounts/data separate from production; disable/delete access through the approved environment lifecycle when testing ends. No arbitrary account receives a membership.

This procedure uses the existing API workflow and requires a platform administrator credential; it does not automatically approve public submissions. No non-production Neon target or test tenant was provisioned during this review.

### Readiness interpretation

Public Registration backend persistence is implemented, but the public form’s online integration is not ready. Operational modules can be tested after a test hospital is legitimately approved and provisioned; the missing central approval UI itself need not block those tests because an authorized operator can use the protected API in non-production. End-user testing remains blocked by the unverified database baseline/Neon target and current online-login dependence on the public ID, not by absence of public registration form or a current-scope central approval screen.

## Scope decision — 12-digit public Hospital ID is future-facing (2026-11-28)

Product decision: the public 12-digit Hospital ID is a future display/lookup/verification feature. Hospital UUID remains the canonical internal identity. Users must not need the public ID during registration or login, and it must not authorize requests or resolve a tenant. Keep the existing account-identifier/password authentication method; current hospital membership, resolved server-side from account identity, remains the authorization boundary. Preserve any existing generated public ID data/mechanism for compatibility, but do not add a new constraint or migration solely for future display/lookup UI.

**Observed source mismatch (documentation only; source was not changed):** current `HospitalLoginRequest` requires exactly 12 digits; `AuthService.hospitalLogin()` compares the supplied value to `AuthAccount.hospitalId`; `TenantContextFilter` calls `MembershipService.resolveActiveContext(accountId, principal.hospitalId())`; that repository lookup uses `Hospital_HospitalId`, and the access-token authentication path compares the token hospital claim to the account's persisted numeric hospital ID. Thus current online hospital login requires the public ID, and the denormalized numeric value participates in membership/tenant-context resolution. This is not the adopted product policy. Authentication and database code were left unchanged under this documentation-only scope correction. Track it as a source/policy conformance gap requiring a separately scoped implementation and fresh security tests; do not describe current source as already compliant.

Target direction for that later implementation: preserve the username/account-identifier and password interaction, resolve the unique active membership from authenticated account identity on the server, use the membership's Hospital UUID as tenant context, and treat any numeric ID/JWT legacy claim only as non-authoritative compatibility/display data. Do not use a client-supplied Hospital ID to choose or authorize a tenant. Existing public lookup routes and UI for displaying/verifying the ID are FUTURE_SCOPE and must not gate current registration or login.

No authentication, authorization, tenant, database, migration, or frontend code changed for this decision. No schema migration is required solely to defer this public-ID UI feature. Existing ID generation and uniqueness constraints remain preserved as implemented pending any separately reviewed compatibility plan.

## Public registration, identity verification, and automatic activation — scope correction and blocker (2026-11-28)

### Product scope

Public hospital registration with verified identity and automatic activation is current scope. A Central/Platform Super Admin approval dashboard and its frontend are FUTURE_SCOPE and are not a target prerequisite. The public 12-digit Hospital ID is future-facing display/lookup/verification data; do not require it for registration or login or use it to authorize or resolve a tenant. The internal hospital UUID and active authenticated membership define the tenant boundary.

### Existing implementation (verified by source inspection)

The Flutter public registration handler in `frontend/lib/features/auth/presentation/screens/login_screen.dart` currently writes only to Drift through `createHospitalWithDefaultStaff`, marks the local hospital Active, provisions multiple local accounts, and logs into the local session. The remote `registerHospital` method in `frontend/lib/data/remote/hospital_api_client.dart` is not called by production UI. The backend `POST /api/v1/hospital-registrations` responds 202 and persists a PENDING hospital and registration with a BCrypt hash for the initial administrator password. It does not verify identity or create an account/membership. A protected platform SUPER_ADMIN approval operation currently performs activation, allocates the 12-digit ID, creates the HOSPITAL_SUPER_ADMIN account, and provisions an active membership. The response is PENDING and must not be described as verified or active.

No email/SMS provider, delivery dependency, provider configuration, or OTP/token verification implementation was found in inspected backend source/configuration/dependencies. Therefore the target automatic activation cannot safely be completed in this environment: identity cannot be verified. Do not use a fixed OTP, expose a verification secret, infer verification from registration, or activate the hospital before verified proof. Provider configuration and sender/channel decision are deployment prerequisites. The feature is PARTIALLY_IMPLEMENTED and BLOCKED_BY_ENVIRONMENT for verification/automatic activation, not COMPLETE_AND_TESTED.

The related current hospital login contract still requires a 12-digit ID, contrary to the product clarification. A separately scoped auth/membership compatibility change must preserve account-identifier/password login and resolve the active membership server-side to the canonical hospital UUID, with security regression tests. No auth code was modified here.

### Online/offline boundary and implementation decision

The local Drift registration can remain an offline-local workflow but cannot serve as confirmation of server registration or activation. Wiring the existing backend's pending-only endpoint into the form now would submit a server registration that cannot complete the clarified target path and could mislead users about its state. No such Flutter integration was made. Implement explicit online submission, verification-pending, and activation-confirmed UI states only after a provider-backed backend contract exists; do not overwrite or falsely activate local records.

Required next steps once a real provider and configuration are approved: design and implement a one-time expiring hashed verification challenge with bounded attempts/resends and replay prevention; perform locked/idempotent transactional hospital activation, HOSPITAL_SUPER_ADMIN account and active membership provisioning; preserve platform SUPER_ADMIN boundaries; remove public-ID dependence from login without weakening active membership checks; integrate online registration distinctly from offline Drift behavior; add backend and Flutter tests for validation, duplicates, delivery, expiry, replay, concurrency, rollback, login gating, tenant isolation, and offline preservation. Create only an additive migration after V20 if source inspection proves new persistence is required; leave it unexecuted until approval. V13-V20 were not changed or executed.

Central approval frontend remains FUTURE_SCOPE; existing protected backend routes were not removed. This checkpoint changed documentation only. No databases or production services were accessed, no migrations were created/executed, and no tests were run. The existing Maven/JDK verification blocker means no runtime claims are made.

## Login compatibility correction — current implementation status (2026-11-28)

The public 12-digit Hospital ID is not required by current login. `POST /api/auth/login` uses username/password; `/api/auth/hospital-login` accepts the legacy ID field optionally and ignores it. The server verifies the account and resolves the account's active membership and APPROVED hospital. Hospital UUID and membership ID are placed in new hospital access-token claims and checked against current server-side membership resolution. Client-supplied hospital identifiers do not authorize or select a tenant. Account activation, hospital approval, active membership, lockout/token-version behavior and refresh rotation/logout paths remain in the existing security flow.

Flutter remote login now sends username/password only and accepts a response without a public numeric Hospital ID. It no longer compares remote identity to the currently selected local Drift hospital or overwrites that offline selection. The login screen's local hospital selector remains for offline/local login. The backend account model has a unique username but no separate email login attribute; email-shaped usernames work as usernames. The membership schema allows one membership per account, so current login has no multi-hospital selection behavior.

Source and test changes are listed in the master progress section dated 2026-11-28. No schema migration, database operation, Neon connection, branch switch, commit, or push occurred.

**Verification is partial.** A selected Flutter login test with a server response omitting `hospitalId` passed 1/1 after a test-only synchronization wait was added. The combined Flutter run had 14 passed and 9 failed across three files; failures were in the legacy login test file and included old local/demo login assertions, plus a remote-test teardown race subsequently fixed and rerun successfully in isolation. Targeted Dart analysis remained active without output for approximately 90 seconds and was interrupted. The Maven focused invocation executed stale compiled classes because main and test compilation both said `Nothing to compile`; Surefire recorded 57/58 passing and one failure in `HospitalManagementControllerTests`. These are not fresh verification of current backend changes. Fresh Maven compilation and the auth/security test matrix remain outstanding. No claim of production readiness or full test completion is made.

### Follow-up Flutter verification (2026-11-29)

Dedicated command `flutter test test/unit/data/hospital_api_client_test.dart test/unit/auth/online_hospital_session_test.dart` exited 0: 8 tests passed, 0 failed, 0 skipped. This confirms the two remote client/session test files independently of the legacy local login assertions. The separate focused missing-Hospital-ID login test also passed 1/1 as recorded above. Backend fresh compilation remains outstanding.
