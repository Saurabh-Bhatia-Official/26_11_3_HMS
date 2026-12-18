# CareSync Phase 6 — Backend Security, Tenant Isolation and API Completeness Audit

**Repository:** `C:\Users\trupt\26_11_3_HMS2`  
**Branch:** `trupti-2`  
**Review type:** source inspection and safe test verification; no implementation changes

## 1. Executive summary

The backend has meaningful security controls: JWT signature, issuer, audience and time validation; 15-minute access tokens; refresh-token rotation and family replay revocation; account and active-membership checks on requests; an isolated tenant context; a deny-by-default request matcher; and hospital-scoped service/repository access in the reviewed business modules. Appointment, IPD-bed and pharmacy stock paths include serialization/locking controls. The full default backend test suite passed.

The audit nevertheless found authorization gaps in OPD and legacy clinical write paths, incomplete clinical audit context, a legacy membership cutover blocker, and financial retry/pricing risks. Several schemas still rely on numeric `hospital_id` and application-level filtering, with no PostgreSQL RLS policies. V13–V17 are present in the working tree but untracked and were not executed. The Neon profile has Flyway disabled and Hibernate validation only; release migration execution therefore needs a separate approved deployment step.

**No Critical issue was confirmed.** High-priority findings are:

1. `POST /api/v1/opd/visits` requires an active hospital tenant but does not enforce an operation role before creating a clinical visit.
2. OPD consultation reads and writes use the same role check; Nurses can write diagnosis, advice and medication fields.
3. Legacy `POST /api/admissions` admits the Accounts role at the HTTP boundary, while `ReferenceService` has no role-specific check.
4. V3 deliberately does not backfill memberships, while runtime authentication rejects hospital accounts without an active membership.
5. The general security audit event records event type, account and time only; it cannot identify a hospital, affected patient/record or clinical read.

The findings below distinguish confirmed code behavior from deployment/data risks that cannot be established without production access. No production data was accessed.

## 2. Scope, evidence and constraints

Reviewed the Spring Boot source tree and route mappings across authentication, hospital registration, memberships, patient, doctor, staff, appointment, OPD, IPD, departments, facilities, laboratory, pharmacy, billing, reports and reference APIs. The review covered controllers, service role checks, repository query patterns, tenant context, entity relationships, security configuration, test classes, profile property names/settings, and migration SQL. The production Java tree contains 234 files; route extraction found 18 controllers. Frontend files were not inspected.

Repository status was already dirty before the audit: modified/deleted tracked files and untracked source, documentation and migration files were present. They were preserved. V13–V17 are untracked in the current worktree. Their contents were inspected, not executed. Secret values and datasource URLs were not printed or included here.

The verification command was run using the existing user Maven cache as a file-only source and the isolated repository under `%LOCALAPPDATA%`:

```powershell
mvn -s backend\target\phase532-maven-settings.xml `
  '-Dmaven.repo.local=C:\Users\trupt\AppData\Local\Maven\caresync-verification-repository' `
  -f backend\pom.xml test
```

**Exit code 0.** Surefire reported **247 tests, 0 failures, 0 errors, 0 skipped**. The default test profile uses isolated H2; `SqlitePersistenceTests` uses an in-memory SQLite URL. `AuthMigrationTests` explicitly targets V1–V4 on a unique in-memory H2 database. The test run did not activate `postgres-test` and did not execute V13–V17. No production/Neon connection or persistent database was used.

## 3. Security and tenant-isolation findings

### H-01 — OPD visit creation lacks an operation-level role check

**Severity:** High  
**Evidence:** `backend/src/main/java/com/caresync/backend/opd/controller/OpdVisitController.java#createVisit`; `backend/src/main/java/com/caresync/backend/opd/service/OpdVisitService.java#createVisit` and `requireTenant`; `backend/src/main/java/com/caresync/backend/security/SecurityConfiguration.java` (`/api/v1/**`).

The versioned API matcher permits any authenticated authority. `createVisit` verifies that a matching active tenant context exists, but the create method does not invoke the service’s OPD role allowlist used by queue reads. It can create a walk-in visit after validating patient/doctor ownership. Hospital membership alone is therefore sufficient for a clinical write; roles such as `ACCOUNTS`, `PHARMACIST`, `LAB_TECHNICIAN` and `STAFF` are not rejected in this method.

**Reproduction:** authenticate an active non-clinical membership, then POST a valid walk-in request to `/api/v1/opd/visits`. Source inspection shows the method reaches visit creation without a role denial.

**Impact:** non-clinical members can create OPD encounters and affect queue/workflow data within their own hospital. Tenant isolation is preserved, but role authorization is not.

**Recommendation/tests:** enforce an explicit create-role policy inside the service and test every denied role, including Accounts, Pharmacist, Lab Technician and Staff; test permitted Receptionist/Doctor/Admin behavior separately.

### H-02 — Nurses can write physician-authored OPD consultation fields

**Severity:** High; role policy should be confirmed by clinical governance  
**Evidence:** `backend/src/main/java/com/caresync/backend/opd/service/OpdConsultationService.java#authorize`, `put`, `putByUuid`; `OpdVisitController.java#putConsultation` and `putConsultationByUuid`.

The authorization helper accepts a `write` argument but does not use it. Both reads and writes allow `NURSE`, `DOCTOR` and the hospital administrator roles. A Nurse can therefore PUT complaint, history, examination, diagnosis, advice, medication list and follow-up fields. Doctor assignment is checked only when the actor role is Doctor; administrator and Nurse access is hospital-wide.

**Impact:** a Nurse account can create or overwrite physician assessment and prescribing content. No dedicated OPD consultation controller test class was found; the full 247-test suite does not establish that Nurses are denied this write.

**Recommendation/tests:** define read and write role rules separately. If Nurse access is intended, constrain the writable fields to nurse-authored observations rather than physician diagnosis/prescriptions. Add role-by-operation tests and assigned-doctor tests.

### H-03 — Accounts can create legacy clinical admissions

**Severity:** High  
**Evidence:** `backend/src/main/java/com/caresync/backend/security/SecurityConfiguration.java` (`/api/admissions/**`); `backend/src/main/java/com/caresync/backend/reference/ReferenceController.java#createAdmission`; `ReferenceService.java#createAdmission`.

The legacy admissions matcher permits `ACCOUNTS` (as well as reception and clinical roles). The service validates tenant ownership of patient and visit relationships, but uses `AccessContext` without an operation-specific role check. Thus an Accounts member can create a legacy admission record. `POST /api/visits` likewise has no service role check; whether Receptionist and Nurse visit creation is intended should be documented, while Accounts admission creation is particularly concerning.

**Impact:** an Accounts user can mutate clinical workflow records in the same hospital.

**Recommendation/tests:** align legacy route roles with the clinical policy, enforce the policy in `ReferenceService`, and add positive/negative tests per role for both endpoints. Keep the existing path/contract unless a concrete compatibility issue requires change.

### H-04 — Existing hospital accounts may be unable to authenticate after membership cutover

**Severity:** High release/data-cutover blocker  
**Evidence:** `backend/src/main/resources/db/migration/V3__create_hospital_memberships.sql` explicitly says it does not backfill legacy account rows; `backend/src/main/java/com/caresync/backend/membership/service/MembershipService.java#allowsAuthenticationOrRefresh`; `AuthService#authenticateLogin`, `refresh` and `authenticate`.

Hospital accounts now require one active, same-hospital membership for login, refresh and every access token. V3 creates the table but leaves pre-existing `auth_accounts` unlinked. If a target database contains legacy hospital accounts without a provisioned membership, they cannot log in or refresh. No production records were inspected, so the affected count is unknown.

**Recommendation/tests:** before rollout, run a read-only preflight against the approved target environment, design an exact mapping using persisted account hospital IDs and roles, report unmatched/invalid rows, then obtain approval for a controlled backfill. Add migration/cutover tests proving existing valid accounts retain access and ambiguous/invalid accounts are not guessed.

### H-05 — General audit events cannot support healthcare record attribution

**Severity:** High for clinical auditability  
**Evidence:** `backend/src/main/java/com/caresync/backend/security/SecurityAuditEvent.java`; `V2__create_auth_refresh_and_security_audit.sql`; write events in `PatientService`, `DoctorProfileService`, `DepartmentService` and `IpdService`.

`security_audit_events` stores only `event_type`, nullable `account_id` and `occurred_at`. It has no hospital UUID, membership, affected resource type/ID, purpose, request correlation or access outcome. Patient and doctor read operations do not emit access events. Some writes (for example billing, pharmacy and laboratory operations) have no corresponding general audit entry. The dedicated doctor-staff-link audit is more specific, but it does not address PHI access/change auditing generally.

**Impact:** incident investigation cannot establish which tenant record an event concerned or reliably trace clinical reads and changes. This is an evidence/monitoring deficiency, not proof of a cross-tenant API leak.

**Recommendation/tests:** define a tenant-scoped clinical audit event with actor membership, resource identity, action, timestamp, outcome and purpose where required; restrict runtime database DML on audit tables and test transactional behavior and append-only access. Avoid placing PHI values in event payloads.

### M-01 — Patient receptionist update permission includes VIP and notes

**Severity:** Medium  
**Evidence:** `PatientPermissionPolicy#canEditDemographics`; `PatientService#update`; `PatientUpdateRequest`; `Patient#update`.

`canEditDemographics` delegates to `canCreate`, which permits Receptionist. The update DTO includes `isVip` and `notes`, and the service passes both into the entity update. Consequently a Receptionist allowed to edit demographics can also change VIP classification and patient notes. The API does not implement field-level authorization.

**Impact:** personnel with registration/demographic privileges can alter potentially sensitive patient data and VIP handling.

**Recommendation/tests:** separate demographic updates from privileged fields or apply an explicit per-field role policy. Test Receptionist, Nurse, Doctor and administrator updates for notes and VIP independently.

### M-02 — Payment and dispensing POSTs are not retry-idempotent

**Severity:** Medium financial/inventory integrity risk  
**Evidence:** `BillingService#addPayment` and `BillingDtos.PaymentRequest`; `PharmacyService#dispense` and `PharmacyDtos.DispenseRequest`; `Payment` and `Dispensing` entities.

Payment requests have no client request UUID/idempotency key or unique replay constraint. A repeated payment request can create a second payment while the invoice still has enough balance. Dispensing requests likewise have no stable request ID; a repeated POST can create another dispensing and decrement stock again. Stock locking and guarded decrement prevent overselling under concurrent stock races, but do not identify a retry of an already committed business request.

**Impact:** uncertain delivery/retries can double-record collections or dispense the same request twice while stock remains.

**Recommendation/tests:** add an approved idempotency contract and tenant-scoped uniqueness for payment/dispense operations, with exact-payload conflict semantics. Test repeated identical requests, changed-payload reuse and concurrent retries. Do not treat the existing stock lock as retry idempotency.

### M-03 — Invoice line prices and catalog identity are client-controlled

**Severity:** Medium; financial policy needs confirmation  
**Evidence:** `BillingDtos.InvoiceItemRequest`; `BillingService#createInvoice`; `InvoiceItem`.

The invoice request accepts `itemType`, optional `itemId`, description, unit price, discount and tax. `createInvoice` validates numeric bounds and totals but does not resolve `itemId` against the hospital’s billable service, lab test, medicine or room catalog, nor verify price/tax against a server-side record. `InvoiceItem` stores the supplied identifier as a scalar, not a tenant-safe relation.

**Impact:** an authorized billing operator or compromised client can submit amounts or item descriptions that do not match configured catalog entries. Manual/custom invoicing may be intended, so the business rule is not assumed.

**Recommendation/tests:** decide which item types require authoritative catalog resolution and which permit manual amounts; enforce that distinction server-side and test cross-hospital/invalid IDs, price tampering and discount rules.

### M-04 — Patient create race replay comparison omits VIP and notes

**Severity:** Medium data-integrity risk  
**Evidence:** `PatientService#samePayload` versus `PatientCreationTransaction#samePayload`.

The transaction service compares VIP and notes when handling an existing UUID, but the duplicate-key recovery path in `PatientService` compares the older demographic fields only. If two concurrent create requests reuse one UUID with different VIP/notes values and one loses the uniqueness race, the catch path can return the existing record as an idempotent retry instead of reporting a payload conflict.

**Recommendation/tests:** keep the two payload comparisons consistent and test a concurrent UUID collision whose only differences are `isVip` and `notes`.

### M-05 — Hospital-local dates are calculated in UTC or JVM default time

**Severity:** Medium correctness/data integrity  
**Evidence:** `HospitalDashboardService#dashboard`; `OpdVisitService#getDailyQueue`, `getDoctorQueue`, `getQueueByStatus` and `getDoctorQueueByUuid`; `Hospital.timeZone`.

The Hospital entity has an administrator-configured IANA time zone. Dashboard “today” uses UTC. OPD queue methods with no date use `LocalDate.now()` (JVM default zone), while visit creation uses the hospital’s configured zone. Hospitals outside the JVM/UTC date boundary can see an incorrect “today” dashboard or queue.

**Recommendation/tests:** derive date windows from the authenticated hospital’s configured zone, define behavior when unset, and test immediately before/after local midnight for non-UTC hospitals.

### M-06 — Database isolation depends on application predicates; some actor FKs are not tenant-composite

**Severity:** Medium systemic defense-in-depth risk  
**Evidence:** migrations under `backend/src/main/resources/db/migration`; V14 consultation actor FKs; V15 care-record actor FKs; V16 `cancelled_by`; V17; no RLS policy statements found.

Hospital business queries reviewed generally scope by authenticated UUID or numeric hospital ID, and `TenantContextFilter` clears its thread-local context in `finally`. However no migration enables PostgreSQL Row-Level Security or defines tenant policies. Some child records carry hospital UUID but their actor foreign keys reference only global `auth_accounts(id)` (for example consultation `created_by`/`updated_by`, IPD care actors and V16 `cancelled_by`), so the database cannot reject an actor from another hospital if application logic is bypassed or a bad value is written.

Legacy pharmacy, laboratory, billing, staff and some reference rows continue to use numeric `hospital_id`; tenant guarantees for them remain application-level. No API cross-hospital access was confirmed in the reviewed paths.

**Recommendation/tests:** retain application scoping; separately approve a restricted runtime DB role and evaluate RLS with transaction-local tenant context and pool-reset tests. Add tenant-composite actor relationships where supported by a safe migration. Test using the actual PostgreSQL dialect before claiming RLS/FK guarantees.

### M-07 — Several collection endpoints load all tenant rows without pagination

**Severity:** Medium scalability/availability risk  
**Evidence:** `IpdService#list`; `LabService#orders`; `StaffService#list`; `PharmacyService#suppliers`, `medicines`, `adjustments` and `dispensings`; `WardService` and `RoomService` list methods.

These methods are tenant-scoped but return unbounded `List` results. Lab status filtering is performed after fetching all hospital orders; IPD status filtering is likewise in memory. Large tenants can cause high memory use and slow responses.

**Recommendation/tests:** add bounded pagination/filter queries, stable ordering and maximum page size; add query-level tests that ensure filtering and tenant scoping happen in the database.

### M-08 — Hibernate update and disabled Neon Flyway create schema drift risk

**Severity:** Medium release/configuration risk  
**Evidence:** `application.properties`, `application-local.properties`, `application-postgres.properties`, `application-neon.properties`.

The default, local and local-PostgreSQL profiles use `spring.jpa.hibernate.ddl-auto=update`. Neon uses `ddl-auto=validate` but sets `spring.flyway.enabled=false`. The Neon profile will neither apply migrations nor validate migration history; it expects the schema to have been provisioned separately. Starting with the wrong profile can therefore mutate a database or fail on missing schema.

**Recommendation/tests:** make profile selection explicit in deployment, use a separate migration-owner process, keep the runtime role non-owner/restricted, and test schema validation against a disposable PostgreSQL instance. No such PostgreSQL test was run here.

### M-09 — Patient/clinical and facility domains mix UUID and legacy numeric identifiers

**Severity:** Medium data-integrity/compatibility risk  
**Evidence:** V1/V4/V5/V6/V9/V15; `AccessContext`; legacy `ReferenceService`; two department entities/tables (`departments` and `staff_departments`).

Patient, appointment, doctor-profile and IPD paths use hospital UUIDs, while staff, pharmacy, laboratory, billing and legacy reference APIs continue to use numeric hospital IDs. The repository also has separate UUID department profiles and numeric staff departments. Services currently validate many related IDs within the authenticated tenant, but these domains have different IDs/constraints and are easy to confuse during future API changes.

**Recommendation/tests:** document canonical UUID-to-legacy-ID mapping, identify each endpoint retaining numeric IDs, and test all cross-module relation validation. Do not infer that matching names/codes mean the departments are the same entity.

## 4. Endpoint-level permission matrix

The matrix states effective behavior from `SecurityConfiguration` plus service checks. `/api/v1/**` is authenticated at the filter layer, then most versioned services apply their own role policy. Platform `SUPER_ADMIN` is denied tenant business endpoints by `TenantContextFilter`, except explicitly platform/public paths.

| Endpoint family | Effective roles/permission observed | Audit result |
|---|---|---|
| `POST /api/auth/login`, `/hospital-login`, `/refresh`, `/logout` | Public token endpoints; valid credentials/refresh token required by service | Core flow implemented; see JWT/auth findings below |
| `GET /api/auth/me` | Any authenticated role | Tenant profile verified from live account/membership |
| `POST /api/v1/hospital-registrations` | Public; validated registration payload | Rate limiter test exists |
| `GET /api/v1/hospitals`, `/hospitals/lookup/{hospitalId}` | Public approved-hospital selection/lookup | Exposes selection fields only |
| `/api/v1/platform/hospital-registrations/**` | `SUPER_ADMIN` only | Approval/rejection is platform-scoped |
| `/api/v1/hospitals/me` | Active hospital member | Service checks authenticated tenant |
| `PATCH /api/v1/hospitals/me/time-zone` | Hospital Super Admin, Hospital Admin, legacy Admin | Service policy enforced |
| `/api/v1/memberships/**` | Hospital Super Admin/Admin; target membership remains same-hospital; Hospital Admin cannot grant/administer peer admin or Hospital Super Admin | Service policy narrows generic v1 matcher |
| `/api/v1/patients/**`, `/api/patients/**` | Read: HSA/HA/Admin/Receptionist/Doctor/Nurse. Create/edit: HSA/HA/Admin/Receptionist. Status/archive: HSA/HA/Admin | Service policy enforced; VIP/notes field-level gap H-01/M-01 |
| `/api/v1/doctors/**` | Read: HSA/HA/Admin/Receptionist/Doctor/Nurse; doctors see own profile. Profile/staff-link management: HSA/HA/Admin. Doctor scheduling has self/administrator checks | Tenant UUID scoped; mapping requires audit reason and active same-hospital doctor staff |
| `/api/v1/departments/**` | Read: HSA/HA/Admin/Receptionist/Doctor/Nurse. Create/update/status: HSA/HA/Admin | Tenant UUID scoped |
| `/api/v1/appointments/**` | Read: HSA/HA/Admin/Receptionist/Doctor/Nurse (Doctor own only). Create/reschedule: HSA/HA/Admin/Receptionist. Status transitions vary by previous status; assigned Doctor, Receptionist and administrators have different transitions | Tenant UUID scoped; doctor row lock serializes overlap checks |
| `POST /api/v1/opd/visits` | Any authenticated active hospital membership reaches create path | **Over-permission, H-01** |
| OPD queue/detail routes `/api/v1/opd/visits/queue/**`, `/{visitId}` | HSA/HA/Admin/Doctor/Nurse/Receptionist; doctor queue constrained to self where applicable | Hospital scoped; queue default date has timezone issue |
| OPD status `PATCH /api/v1/opd/visits/{id}/status` and UUID route | HSA/HA/Admin or assigned Doctor | Service enforces status transitions |
| OPD vitals POST/GET/PUT and UUID GET/PUT | HSA/HA/Admin/Doctor/Nurse; Doctor must be assigned | Tenant/visit scoped |
| OPD consultation GET/PUT (numeric and UUID routes) | HSA/HA/Admin/Doctor/Nurse; Doctor must be assigned | Nurse write access currently same as read; **H-02** |
| `/api/ipd/admissions` POST, transfers, notes, treatments, discharge, cancel | Operation-specific hospital roles from matcher and service; Doctors may cancel only with exact assigned membership/staff mapping; Nurses denied create/discharge/cancel; nurse discharge response filtered | Strong tenant and admission lock checks; full details in existing IPD tests |
| `GET /api/ipd/admissions`, `/{uuid}` | HSA/HA/Admin/Doctor/Nurse | Hospital UUID scoped; list unbounded |
| `POST /api/visits` | Admin/HSA/HA/Doctor/Nurse/Receptionist/Accounts at matcher; service only checks tenant and related records | Accounts write is not separately denied; role decision/test needed |
| `POST /api/admissions` | Admin/HSA/HA/Doctor/Nurse/Receptionist/Accounts at matcher; service only checks tenant and related records | Accounts can create a legacy admission; **H-03** |
| `POST /api/prescriptions` | Admin/HSA/HA/Doctor | Legacy shell only; no prescription line-item workflow |
| `/api/staff/**` | HSA/HA/Admin | Tenant numeric ID scoped; list unbounded |
| `/api/v1/facilities/{wards,rooms,beds}/**` | HSA/HA/Admin via `FacilityTenantAccess` | Supplied hospital ID is compared with active tenant; tenant-scoped repository queries |
| `/api/lab/tests/**` | GET: Admin/HSA/HA/Lab Technician/Doctor; writes: Admin/HSA/HA/Lab Technician | Hospital numeric ID scoped |
| `/api/lab/orders/**` | GET: Admin/HSA/HA/Lab Technician/Doctor; create: Admin/HSA/HA/Doctor; workflow writes: Admin/HSA/HA/Lab Technician | Tenant scoped; unbounded list; no detail/cancel route |
| `/api/pharmacy/**` | Admin/HSA/HA/Pharmacist | Tenant numeric ID scoped; dispensing stock locking present; retry idempotency missing |
| `/api/billing/**` | Admin/HSA/HA/Accounts | Tenant numeric ID scoped; financial item pricing/idempotency policy gaps |
| `GET /api/reports/dashboard/stats` | HSA/HA/Admin | Hospital UUID scoped; UTC “today” issue |
| Other `/api/reports/**` | Admin/HSA/HA/Accounts | Tenant numeric ID scoped |
| Any unlisted path/method | Denied by `anyRequest().denyAll()` | Deny-by-default is present |

Additional roles present in the enum are `PHARMACIST`, `LAB_TECHNICIAN`, `ACCOUNTS` and `STAFF`; they are not interchangeable with clinical roles. Platform `SUPER_ADMIN` has no implicit hospital access in the inspected filter path.

## 5. Module/API completeness inventory

“Complete” below means the backend exposes the listed core operations; it does not assert frontend contract completeness because frontend inspection was explicitly out of scope.

| Module | Existing APIs | Classification / gaps |
|---|---|---|
| Authentication | Login, hospital-ID login, refresh, logout, current principal | Core flow implemented; no password reset/MFA/session-management API found. Login lockout exists; token family rotation/replay revocation exists. |
| Hospital management | Public registration, platform review/approve/reject, approved-hospital list/lookup, current hospital, timezone | Partial; self-service hospital profile/contact edits and general settings APIs absent. |
| Membership | Grant, list/detail, role change, activate/deactivate/revoke | Core operations implemented; only one membership per account; no legacy account backfill in V3. |
| Dashboard/reports | Dashboard stats, summary, revenue, stock alerts | Implemented; timezone correctness and large report/list scaling need work. |
| Patients | Create, paginated search/list, detail, update, status, archive; VIP and notes | Core registry present; field-level edit authorization and retry comparison race need work. |
| Doctors | Profile create/list/detail/update/status, staff mapping, schedules, exceptions, availability | Substantial implementation; staff mapping is auditable. Existing records remain unmapped until verified. |
| Staff | Staff and staff-department create/list/detail/update/delete (soft delete) | Partial; separate department table from clinical department; unpaginated lists. |
| Appointments | Create/list/detail/history/reschedule/status/cancel | Core operations present; locking and state checks exist. No dedicated client UUID idempotency contract for create. |
| OPD | Visit creation/check-in, dated/doctor/status queues, detail, status transitions, numeric/UUID vitals and consultation | Core operations present; role gaps H-01/H-02, timezone default, consultation write policy. |
| IPD | Admission list/detail/create, transfer, notes, treatments, discharge, cancel; nested discharge response | Core operations present; list lacks pagination/search; V15–V17 DB path unvalidated against PostgreSQL. |
| Departments | Create/list/detail/update/status | Core operations present, UUID scoped. |
| Wards/rooms/beds | Create/list/detail/update/status | Core operations present; no delete route and list queries are unbounded. Bed concurrency protections are present. |
| Laboratory | Test CRUD; order create/list; collect/start/results/verify/deliver | Partial; no individual order detail/update/cancel, list unbounded, no explicit request-id idempotency. |
| Pharmacy | Supplier and medicine list/create/update, medicine soft delete, batches, receive stock, adjustments, dispensing list/create | Partial; no dispensing void/reversal route or idempotency key; collections are unbounded. |
| Billing | Billable services list/create/update; invoice list/detail/create, payment, invoice delete/cancel | Partial; no payment reversal/refund route or idempotency; catalog-authoritative line pricing is not enforced. |
| Prescriptions/reference | Legacy visit/admission/prescription POST endpoints; prescription record is a minimal status shell | Incomplete prescription workflow: no list/detail/update/cancel/medication-line API found. |
| Settings | Hospital timezone only | General tenant/user settings APIs absent. |

## 6. Database, migration and PostgreSQL findings

### Tenant identities and constraints

- Hospital UUID is the canonical key in the newer membership, department, doctor, appointment, OPD UUID and IPD relationships. The authenticated tenant filter derives a matching active membership from token account/hospital IDs and clears thread-local state in `finally`.
- Legacy staff, pharmacy, laboratory, billing, facility and reference paths still commonly persist numeric `hospital_id`. `AccessContext` verifies the token hospital ID matches the active membership; reviewed service queries pass that derived value. This is application-level isolation, not universal UUID normalization.
- V15 adds hospital UUIDs and composite tenant FKs for facilities, visits, staff, patient links and IPD relationships. Its preflight aborts when it finds orphaned or cross-hospital mappings. It has not been run against real data, so counts and migration feasibility are unknown.
- V14, V15 and V16 child actor columns often use a global account FK instead of `(actor, hospital_uuid)` composite integrity. V17’s profile/staff and audit actor relations are composite and tenant-scoped.
- No `ENABLE ROW LEVEL SECURITY`, `CREATE POLICY` or transaction-local tenant setting was found in SQL/source. Actual PostgreSQL role grants/ownership cannot be verified from repository source.

### Migration chain and profile behavior

| Version | Source-level purpose/dependency | Audit result |
|---|---|---|
| V13 | Patient VIP and notes columns | Additive; no execution |
| V14 | OPD consultation table, unique visit/tenant link, actor/account references; depends on V10 OPD visit schema | Uses PostgreSQL constructs; actor FK is not composite tenant-scoped |
| V15 | Facility UUID backfill/preflight, tenant constraints, IPD admission/care schema and partial active-occupancy indexes | Requires existing relationships to pass preflight; PostgreSQL-only; no production record counts available |
| V16 | Assigned doctor membership, cancellation metadata and checks; depends on V15 and membership schema | Assigned membership FK is tenant-composite; `cancelled_by` is a global account FK |
| V17 | Nullable DoctorProfile-to-Staff mapping, partial unique index and append-only trigger; depends on V15 staff UUID keys and V6 doctor profile keys | Static source review only; deployment history/compatibility still needs explicit verification |

V13–V17 files are untracked in the current worktree. V16 deployment status is not established by this audit. The current Neon profile disables Flyway and sets Hibernate to `validate`, so an external migration step is required before application startup can use pending schema changes. Default/local/local-PostgreSQL profiles use Hibernate `update`, which can mutate schemas if selected against a persistent database. No migration was run.

`AuthMigrationTests` only migrates V1–V4 on H2 because V5 contains PostgreSQL-specific partial expression index syntax. The opt-in `postgres-test` profile is the only source-defined PostgreSQL migration test route; it was not run and no PostgreSQL claim is made.

### Fresh/existing database compatibility

V3’s no-backfill design and membership-required authentication must be treated as a rollout dependency. V15 requires an exact, clean UUID mapping for existing facility and visit rows and aborts rather than assigning ambiguous records. V16/V17 leave existing doctor assignments unmapped. Before production rollout, require a read-only preflight report and a separately approved backfill/rollout plan. Do not infer doctor assignments from names or emails.

## 7. Authentication, input handling and audit controls

**Positive controls observed:** `AccessTokenService` signs HS256 tokens and validates issuer, audience, signature, `iat`/`exp`, role, account ID, token version and bounded lifetime. Hospital tokens are rechecked against active account, approved hospital and active membership. Access tokens expire after 15 minutes; refresh tokens are random, stored by hash, rotated under row/account locks, and family replay revokes the family. Passwords use BCrypt strength 12. Login responses do not reveal whether the user or password was wrong. Request matchers deny unlisted routes. CORS validates exact HTTP(S) origins and disallows credentials. Validation and unexpected-error responses avoid returning stack traces/SQL details.

**Audit caveats:** the generic event schema is insufficient for PHI accountability (H-05). The append-only trigger in V17 protects ordinary UPDATE/DELETE but cannot constrain a database owner/superuser; the deployed runtime role must lack table/trigger ownership and mutation privileges. The audit phase did not inspect live database grants.

Configuration key inspection found datasource and JWT values use external placeholders in application profiles; values were intentionally suppressed. The test profile uses an isolated H2 username and empty password. `AuthAccountBootstrap` is disabled by default and requires environment configuration, but it is not restricted to a `dev` profile; review production deployment variables and keep bootstrap disabled except for a controlled one-time process.

## 8. Test coverage and missing regression cases

**Executed:** full default backend Maven suite, 247 passed, 0 failed, 0 errors, 0 skipped (exit 0). Existing tests cover authentication, account bootstrap, tenant filter, membership, patient, appointment, doctor profiles/schedules, facilities, IPD, dashboard, generic business APIs, pagination and migration V1–V4 compatibility. H2 and in-memory SQLite test data are isolated.

**Missing or insufficiently demonstrated by existing tests:**

1. Accounts/Pharmacist/Lab Technician/Staff denial for OPD visit creation.
2. Nurse denial or approved field-limited behavior for OPD consultation writes.
3. Accounts denial for legacy admission creation.
4. Receptionist authorization for changing VIP and notes independently of demographics.
5. Concurrent Patient create UUID collision differing only in VIP/notes.
6. Billing payment retry and concurrent duplicate request idempotency.
7. Dispensing retry idempotency distinct from stock oversell/concurrency tests.
8. Catalog item ID/price tampering and cross-hospital invoice line validation.
9. Non-UTC dashboard/queue boundary tests.
10. PHI read audit, affected-resource attribution and audit tamper restrictions.
11. Existing account membership cutover/backfill tests.
12. Direct repository tenant tests for every legacy numeric-ID module.
13. PostgreSQL execution/validation for V13–V17, composite constraints, partial indexes, triggers, locking and runtime DB privileges.

The passing suite is useful regression evidence, but it does not close these coverage gaps or validate PostgreSQL migration SQL.

## 9. Prioritized implementation sequence

1. **P0 — Authorization:** close OPD visit creation role gap, split consultation read/write policy, and narrow legacy admission creation; add negative and positive role tests.
2. **P0 — Release readiness:** establish V16 deployment state, preflight existing records, and plan safe V3 membership onboarding/backfill before enabling membership-required authentication.
3. **P1 — Clinical audit:** define tenant/resource-aware append-only PHI access/change audit semantics and restricted runtime database privileges.
4. **P1 — Financial safety:** establish line-item pricing authority and add idempotency/reversal behavior for payments and dispensing.
5. **P1 — Tenant database safety:** approve composite actor FKs and restricted PostgreSQL role/RLS design; validate on disposable PostgreSQL before production.
6. **P2 — Data semantics:** apply field-level Patient notes/VIP authorization, align patient idempotency comparison, and use hospital-local date boundaries.
7. **P2 — Scale/API completeness:** paginate large lists; define missing prescription, lab-order detail/cancel, payment reversal, dispensing reversal and general settings APIs from approved product requirements.
8. **P3 — Verification:** add PostgreSQL migration test coverage and fresh/existing database compatibility tests after migration execution is separately approved.

## 10. Audit disposition

This report is inspection-only. No application, frontend, configuration or migration SQL was edited. No database migration, Neon/production connection, reset, cleanup, branch switch, commit or push was performed. Stop here for review and approval before implementing findings.
