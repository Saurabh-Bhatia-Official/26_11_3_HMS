# Legacy and tenant-sensitive endpoint audit

## Scope and reading key

Controller routes and corresponding services/repositories under `staff`, `pharmacy`, `lab`, `billing`, `reports`, `reference`, `facility`, and `opd` were inspected. Authentication/role statements reflect `SecurityConfiguration`; “tenant scoped” means the observed service supplies an authenticated tenant key to repository queries, not that database RLS or composite tenant FKs exist. No tests were run. For each route below, request/response DTOs are in the controller's package `dto` (or `ReferenceDtos`) and response shape is DTO/list/void as stated. Service writes are transactional unless noted.

### Staff — `/api/staff/**`

Security matcher requires `ADMIN` or platform `SUPER_ADMIN`. `StaffService` obtains tenant through `AccessContext.hospitalId()` (numeric public ID in authenticated principal); it does not resolve `TenantContext` itself. This fails closed for a platform account with null hospital ID, but role matcher is too broad and membership-less hospital accounts remain a concern (see [ROLE_PERMISSION_MATRIX.md](ROLE_PERMISSION_MATRIX.md)). All staff/departments lists, lookups, creates, updates and soft deletes are scoped by hospital ID. Staff create/update validates optional department via same-hospital lookup. Repositories have no unqualified `findAll`/ID methods used in these flows; staff count is tenant-scoped. Responses use numeric IDs plus UUIDs. No Staff controller integration test was found; mapper/request tests exist.

| Method and path | Request → response | Tenant operation and linked-resource check | Tests / missing security tests |
|---|---|---|---|
| GET `/api/staff/departments` | none → list | `findAllByHospitalId...`; tenant scoped | No controller isolation test; add A/B list test. |
| POST `/api/staff/departments` | DepartmentRequest → DepartmentResponse | tenant derived at service; creates under tenant | Same. |
| PUT `/api/staff/departments/{id}` | DepartmentRequest → DepartmentResponse | qualified id lookup, then update | Add foreign-ID update denial. |
| DELETE `/api/staff/departments/{id}` | none → empty | qualified lookup; soft-delete | Add foreign-ID delete denial. |
| GET `/api/staff` | optional `role` → list | tenant-qualified list/filter | Add cross-tenant filter/count behavior. |
| GET `/api/staff/{id}` | none → StaffResponse | qualified lookup | Add foreign-ID read denial. |
| POST `/api/staff` | StaffRequest → StaffResponse | creates with context tenant; optional department same-tenant | Add forged tenant/department ID tests. |
| PUT `/api/staff/{id}` | StaffRequest → StaffResponse | qualified lookup; department same-tenant | Add foreign-ID update and forged department tests. |
| DELETE `/api/staff/{id}` | none → empty | qualified lookup; soft-delete | Add foreign-ID delete denial. |

### Pharmacy — `/api/pharmacy/**`

Role matcher permits `ADMIN`, platform `SUPER_ADMIN`, or `PHARMACIST`; `PharmacyService` uses numeric `AccessContext.hospitalId()` on all list, lookup, lock and write queries. Product, supplier, batch, adjustment, dispensing and patient queries observed are tenant qualified. `dispense` verifies patient under tenant; `ReferenceService` resolves optional visit/prescription under the same tenant and checks patient linkage; medicine batches are tenant-filtered and locked. Nested dispense items inherit tenant ownership through aggregate; composite FK enforcement is not evidenced. Lists return unpaged arrays. Platform Super Admin with no hospital fails the `AccessContext` check despite matcher acceptance. `BusinessApiTests` covers inventory consumption, shortages, concurrent oversell and expiry, but not exhaustive cross-tenant denial for each route.

| Method and path | Request → response | Tenant/link checks | Tests / missing |
|---|---|---|---|
| GET `/api/pharmacy/suppliers` | none → list | tenant-qualified query | BusinessApiTests does not cover; add A/B list test. |
| POST `/api/pharmacy/suppliers` | SupplierRequest → SupplierResponse | tenant from context | Add body spoof test. |
| PUT `/api/pharmacy/suppliers/{id}` | SupplierRequest → SupplierResponse | tenant-qualified lookup/update | Add foreign-ID update test. |
| GET `/api/pharmacy/medicines` | none → list with stock | medicine and stock queries tenant-qualified | BusinessApiTests covers stock behavior; add A/B isolation and aggregate-stock test. |
| POST `/api/pharmacy/medicines` | MedicineRequest → MedicineResponse | tenant from context | Add spoof test. |
| PUT `/api/pharmacy/medicines/{id}` | MedicineRequest → MedicineResponse | qualified lookup and stock calculation | Add foreign-ID update test. |
| DELETE `/api/pharmacy/medicines/{id}` | none → empty | qualified lookup; soft-delete | Add foreign-ID delete test. |
| GET `/api/pharmacy/medicines/{id}/batches` | none → list | medicine is scoped first; batch query includes tenant and medicine | Add foreign medicine/batch tests. |
| POST `/api/pharmacy/stock/receive` | ReceiveStockRequest → BatchResponse | medicine and supplier scoped; batch lock query has tenant key | Add foreign supplier/medicine and concurrency tests. |
| POST `/api/pharmacy/stock/adjustments` | AdjustmentRequest → AdjustmentResponse | batch lock is tenant qualified; adjustment gets tenant | Add foreign batch denial test. |
| GET `/api/pharmacy/stock/adjustments` | none → list | tenant-qualified list | Add A/B isolation test. |
| POST `/api/pharmacy/dispensings` | DispenseRequest → DispensingResponse | patient, visit, prescription, medicines and batches checked under tenant | Add foreign nested UUID/ID and result isolation tests. |
| GET `/api/pharmacy/dispensings` | none → list | tenant-qualified list | Add A/B isolation test. |

### Laboratory — `/api/lab/**`

Role matchers: GET tests = ADMIN/SUPER_ADMIN/LAB_TECHNICIAN/DOCTOR; writes tests = ADMIN/SUPER_ADMIN/LAB_TECHNICIAN. GET orders = ADMIN/SUPER_ADMIN/LAB_TECHNICIAN/DOCTOR; POST orders = ADMIN/SUPER_ADMIN/DOCTOR; order state/result writes = ADMIN/SUPER_ADMIN/LAB_TECHNICIAN. Service calls use numeric `AccessContext.hospitalId()`. Test and order lookups/updates, list queries, and row locks are tenant scoped. Order creation checks patient, optional doctor, visit and test against tenant. Results are children of a scoped order. `orders(status)` currently retrieves the whole tenant list and filters status in memory; tenant-safe but unbounded/unpaged. `BusinessApiTests.labOrdersRequireOrderedWorkflowAndConfiguredResults` covers workflow/result validation, not cross-tenant read/write isolation for every route. SUPER_ADMIN is permitted by matcher but denied at service without hospital scope.

| Method and path | Request → response | Tenant/link checks | Tests / missing |
|---|---|---|---|
| GET `/api/lab/tests` | none → list | tenant-qualified list | Add cross-tenant test catalog test. |
| POST `/api/lab/tests` | TestRequest → TestResponse | tenant on new test | Add body spoof/role test. |
| PUT `/api/lab/tests/{id}` | TestRequest → TestResponse | qualified lookup/update | Add foreign-ID test. |
| DELETE `/api/lab/tests/{id}` | none → empty | qualified lookup; soft-delete | Add foreign-ID test. |
| GET `/api/lab/orders?status=...` | optional status → list | tenant-qualified query; status filtered in memory | Add cross-tenant search/status/count and pagination/limit tests. |
| POST `/api/lab/orders` | OrderRequest → OrderResponse | patient, doctor, visit and test tenant checked | BusinessApiTests exercises workflow; add foreign nested resource tests and role tests. |
| POST `/api/lab/orders/{id}/collect` | none → OrderResponse | tenant-qualified row lock | Add foreign UUID/ID denial test. |
| POST `/api/lab/orders/{id}/start` | none → OrderResponse | tenant-qualified row lock | Same. |
| POST `/api/lab/orders/{id}/results` | ResultRequest → OrderResponse | tenant-qualified row lock; validates required result fields | Add cross-tenant result write/read and actor permission tests. |
| POST `/api/lab/orders/{id}/verify` | none → OrderResponse | tenant-qualified row lock | Add role and foreign ID tests. |
| POST `/api/lab/orders/{id}/deliver` | none → OrderResponse | tenant-qualified row lock | Add role and foreign ID tests. |

### Billing — `/api/billing/**`

Role matcher permits `ADMIN`, `SUPER_ADMIN`, `ACCOUNTS`. `BillingService` uses numeric AccessContext tenant; service catalog, invoice list/find/lock/payment/cancel are tenant-qualified. Patient, visit and admission references are validated under same tenant. Invoice item `itemType`/`itemId` values are not resolved to the referenced service/lab/medicine/room/procedure; data can be recorded with a foreign or nonexistent source item ID, even though invoice itself remains tenant scoped. Payment is owned by scoped invoice. Lists are not paginated. `BillingServiceTests` and `BusinessApiTests` cover calculations, payments and hospital-scoped invoice flows; add explicit foreign invoice ID read/update/delete and payment denial tests. Platform SUPER_ADMIN is matcher-accepted but AccessContext denies null hospital.

| Method and path | Request → response | Tenant/link checks | Tests / missing |
|---|---|---|---|
| GET `/api/billing/services` | none → list | tenant-qualified list | Billing service tests; add A/B isolation. |
| POST `/api/billing/services` | ServiceRequest → ServiceResponse | tenant-derived create | Add body spoof test. |
| PUT `/api/billing/services/{id}` | ServiceRequest → ServiceResponse | qualified lookup/update | Add foreign-ID denial. |
| GET `/api/billing/invoices` | none → list | tenant-qualified list | Add A/B invoice/payment isolation. |
| GET `/api/billing/invoices/{id}` | none → InvoiceResponse | qualified numeric ID lookup | Existing hospital-scoped billing tests; add explicit foreign ID denial and UUID contract tests. |
| POST `/api/billing/invoices` | InvoiceRequest → InvoiceResponse | patient/visit/admission validated; item source IDs are not resolved | Add foreign nested references, duplicate/idempotency, permissions tests. |
| POST `/api/billing/invoices/{id}/payments` | PaymentRequest → InvoiceResponse | tenant-qualified invoice row lock; payment belongs to invoice | Add foreign invoice, replay/idempotency and role tests. |
| DELETE `/api/billing/invoices/{id}` | none → empty | tenant-qualified invoice lock; cancel, not physical delete | Add foreign invoice and paid/cancel edge tests. |

### Reports — `/api/reports/**`

Role matcher permits `ADMIN`, `SUPER_ADMIN`, `ACCOUNTS`. `ReportService` uses numeric `AccessContext.hospitalId()` and scopes payment, invoice, stock, laboratory-order and staff count queries. No cross-tenant aggregate query was observed. Date range is capped at 366 days. `BusinessApiTests` includes outstanding report calculations and pharmacy stock/report consistency; add A/B aggregate noninterference tests. API list only contains three routes; Flutter also calls a missing dashboard route. Platform SUPER_ADMIN passes URL role matching but has no tenant ID, so AccessContext rejects it.

| Method and path | Request → response | Tenant/link checks | Tests / missing |
|---|---|---|---|
| GET `/api/reports/summary?from=&to=` | optional ISO dates → Summary | all counts/sums tenant-keyed | Existing report calculation tests; add two-tenant aggregate noninterference and range tests. |
| GET `/api/reports/revenue?from=&to=` | optional ISO dates → list | payment query tenant-keyed | Add A/B revenue isolation. |
| GET `/api/reports/stock-alerts` | none → list | batch and medicine queries tenant-keyed | Add A/B stock isolation. |

### Visits, admissions, prescriptions — `/api/**`

Role matchers: visits/admissions allow ADMIN/SUPER_ADMIN/DOCTOR/NURSE/RECEPTIONIST/ACCOUNTS; prescriptions allow ADMIN/SUPER_ADMIN/DOCTOR. `ReferenceService` obtains numeric tenant via AccessContext. All queried records include hospital ID, and patient/doctor/visit/admission/prescription relationships are checked for same hospital and (where relevant) same patient/visit. Creates are tenant-scoped/idempotent by caller UUID. The repository exposes only create endpoints in `ReferenceController`; there are no update/read/delete APIs here. `BusinessApiTests.visitAdmissionAndPrescriptionReferencesAreHospitalAndPatientScoped` covers linked records across hospital/patient boundaries; add role, replay and each foreign-ID combination cases. Matcher includes platform SUPER_ADMIN, service rejects missing tenant.

| Method and path | Request → response | Tenant/link checks | Tests / missing |
|---|---|---|---|
| POST `/api/visits` | VisitRequest → VisitResponse | patient UUID and optional doctor ID scoped; idempotency lookup scoped | Add foreign UUID spoof and concurrent idempotency tests. |
| POST `/api/admissions` | AdmissionRequest → AdmissionResponse | patient + visit scoped, same patient validated | Add foreign patient/visit mix-and-match test. |
| POST `/api/prescriptions` | PrescriptionRequest → PrescriptionResponse | visit UUID resolves within tenant; optional doctor scoped | Add foreign visit/doctor and duplicate UUID tests. |

### Facilities and beds — `/api/v1/facilities/**`

All versioned routes require an authenticated recognized `SecurityRole`, but no facility-specific permission is configured. Controllers derive numeric hospital ID from authenticated principal, then pass it to services. Services validate non-null but do not bind it against `TenantContext`; active membership is therefore indirect through authentication and currently has a legacy-account exception (see role matrix). Every object lookup/list includes hospital ID. Room validates ward under same hospital; bed validates room under same hospital. Ward ID is not separately validated for bed list filtering, but the query is constrained to the tenant's beds. Duplicate checks `existsByWard_IdAndRoomNumber...` and `existsByRoom_IdAndBedNo...` do not carry an explicit tenant predicate; they depend on a previously tenant-validated globally unique parent ID. Composite database FKs are not evidenced. Facility controller/service/repository tests exist, but cross-tenant endpoint tests were not confirmed.

| Method and path | Request → response | Tenant/link checks | Existing / missing tests |
|---|---|---|---|
| POST `/api/v1/facilities/wards` | WardRequest → 201 WardResponse | principal numeric tenant; create scoped | WardControllerTests; add missing-membership and platform admin denial. |
| GET `/api/v1/facilities/wards` | none → list | list by hospital ID | Add A/B list isolation. |
| GET `/api/v1/facilities/wards/{wardId}` | none → WardResponse | qualified id lookup | Add foreign-ID read denial. |
| PUT `/api/v1/facilities/wards/{wardId}` | WardRequest → WardResponse | qualified lookup/update; tenant-local uniqueness checks | Add foreign-ID update and concurrency uniqueness test. |
| PATCH `/api/v1/facilities/wards/{wardId}/status` | WardStatusUpdateRequest → WardResponse | qualified lookup/update | Add foreign-ID denial and permission test. |
| POST `/api/v1/facilities/rooms` | RoomRequest → 201 RoomResponse | ward validated in tenant; room assigned tenant | RoomControllerTests; add cross-tenant parent spoof. |
| GET `/api/v1/facilities/rooms?wardId=` | optional ward ID → list | hospital filter; optional ward validated | Add A/B and foreign filter tests. |
| GET `/api/v1/facilities/rooms/{roomId}` | none → RoomResponse | qualified id lookup | Add foreign-ID read denial. |
| PUT `/api/v1/facilities/rooms/{roomId}` | RoomRequest → RoomResponse | room and target ward scoped; duplicate query keys by parent ID | Add cross-tenant ID and database FK tests. |
| PATCH `/api/v1/facilities/rooms/{roomId}/status` | RoomStatusUpdateRequest → RoomResponse | qualified lookup/update | Add foreign-ID denial. |
| POST `/api/v1/facilities/beds` | BedRequest → 201 BedResponse | room validated in tenant; bed assigned tenant | BedControllerTests; add cross-tenant room spoof. |
| GET `/api/v1/facilities/beds?wardId=&roomId=&status=` | optional filters → list | base query hospital-filtered; room validated when supplied | Add other tenant selector/metadata tests. |
| GET `/api/v1/facilities/beds/{bedId}` | none → BedResponse | qualified ID lookup | Add foreign-ID denial. |
| PUT `/api/v1/facilities/beds/{bedId}` | BedRequest → BedResponse | bed and target room scoped; duplicate check by room ID | Add cross-tenant linked-resource test. |
| PATCH `/api/v1/facilities/beds/{bedId}/status` | BedStatusUpdateRequest → BedResponse | qualified ID lookup/update | Add foreign-ID and role tests. |

### OPD visits and vitals — `/api/v1/opd/**`

Versioned matcher requires a recognized authenticated role; service role restrictions are strongest on vitals and status changes. OPD visit services use both numeric hospital ID and UUID; queue and detail controller methods supply numeric hospital ID from principal. Some read methods validate only positive numeric ID and do not compare it to `TenantContext`; other methods (create, status update, UUID doctor queue) compare actor/context or use UUID. This is safe only if the principal was issued after a valid membership and is the only caller, but `allowsAuthenticationOrRefresh` currently accepts legacy hospital accounts with no membership row. Bind all route methods to canonical context in a later implementation phase.

| Method and path | Request → response | Tenant/link checks | Tests / missing |
|---|---|---|---|
| POST `/api/v1/opd/visits` | OpdVisitRequest → 201 OpdVisitResponse | service requires tenant context; patient/doctor/appointment checks found in service | `BusinessApiTests`; add targeted spoof and cross-tenant tests. |
| GET `/api/v1/opd/visits/queue?date=` | optional date → list | query by principal numeric hospital ID; service does not compare to tenant context | Add membership-required and two-tenant queue tests. |
| GET `/api/v1/opd/visits/queue/doctor/{doctorId}?date=` | doctor ID/date → list | numeric hospital-keyed query; doctor ID relation/filter needs a same-tenant verification test | Add foreign doctor ID and membership tests. |
| GET `/api/v1/opd/visits/queue/status?date=&status=` | date/status → list | numeric hospital-keyed query; service read method lacks explicit actor/context comparison | Add tenant/status noninterference test. |
| GET `/api/v1/opd/visits/{visitId}` | numeric ID → response | lookup includes numeric hospital ID; service lacks explicit context comparison | Add foreign ID and membership tests. |
| PATCH `/api/v1/opd/visits/{visitId}/status?status=` | status query → response | service requires principal/context and scoped UUID lookup; role/status transition checks | Add cross-tenant, query tamper, role matrix tests. |
| GET `/api/v1/opd/visits/queue/doctor/by-uuid/{doctorUuid}?date=` | doctor UUID/date → list | controller supplies principal numeric ID; service also verifies TenantContext match and tenant UUID query | Add UUID manipulation and membership tests. |
| POST `/api/v1/opd/visits/{visitId}/vitals` | VitalsRequest → 201 VitalsResponse | context required; visit looked up by tenant UUID; assigned-doctor checks | `BusinessApiTests`; add explicit tenant/doctor-role tests. |
| GET `/api/v1/opd/visits/{visitId}/vitals` | none → VitalsResponse | context and tenant-qualified visit/vitals lookup | Add cross-tenant ID denial. |
| PUT `/api/v1/opd/visits/{visitId}/vitals` | VitalsRequest → VitalsResponse | same scoped lookup; assigned-doctor/admin policy | Add foreign visit and update authorization tests. |

## Repository operation audit

- No unqualified `findById`/`findAll`/delete calls were observed in the listed tenant business services for their primary aggregate resources. Service list operations are explicitly hospital-filtered.
- Counts in reports and staff are hospital-keyed. There are no pagination methods in these legacy lists; cap, page, and sort inputs should be added before scale testing.
- Laboratory status filtering happens after loading the tenant-scoped full order list; performance issue, not cross-tenant query, but query should become bounded and status-filtered in SQL.
- Facilities duplicate checks by validated parent ID omit explicit `hospital_id`; add composite tenant constraints and, preferably, tenant-qualified repository methods for uniformity.
- Billing invoice line item source `itemId` is not resolved, so source-resource integrity is missing despite tenant-scoped invoice.
- Tenant discriminator is numeric across these modules; replacing numeric filters with canonical UUID context is a required migration step, not an existing guarantee.

## Inspected source inventory

**Controllers:** `staff/controller/StaffController.java`; `pharmacy/controller/PharmacyController.java`; `lab/controller/LabController.java`; `billing/controller/BillingController.java`; `reports/controller/ReportController.java`; `reference/ReferenceController.java`; `facility/controller/{WardController,RoomController,BedController}.java`; `opd/controller/{OpdVisitController,VitalsController}.java`.

**Services and tenant/security context:** `staff/service/StaffService.java`; `pharmacy/service/PharmacyService.java`; `lab/service/LabService.java`; `billing/service/BillingService.java`; `reports/service/ReportService.java`; `reference/ReferenceService.java`; `facility/service/{WardService,RoomService,BedService}.java`; `opd/service/{OpdVisitService,VitalsService}.java`; plus `common/AccessContext.java`, `tenant/{TenantContext,TenantContextFilter,TenantContextHolder}.java`, `membership/service/MembershipService.java`, `security/{SecurityConfiguration,SecurityRole,AuthService,BearerTokenFilter}.java`.

**Repositories:** staff `{StaffRepository,StaffDepartmentRepository}`; pharmacy `{SupplierRepository,MedicineRepository,MedicineBatchRepository,StockAdjustmentRepository,DispensingRepository}`; lab `{LabTestRepository,LabOrderRepository}`; billing `{BillableServiceRepository,InvoiceRepository}`; reports use `InvoiceRepository`, `LabOrderRepository`, `MedicineRepository`, `MedicineBatchRepository`, `StaffRepository`; reference `{VisitRepository,AdmissionRepository,PrescriptionRepository}` plus `OpdVisitRepository`; facilities `{WardRepository,RoomRepository,BedRepository}`; OPD `{OpdVisitRepository,VitalsRepository}`; linked lookups use `PatientRepository` and `StaffRepository`.

**DTOs/entities:** `staff/dto/StaffDtos.java`, `pharmacy/dto/PharmacyDtos.java`, `lab/dto/LabDtos.java`, `billing/dto/BillingDtos.java`, `reports/dto/ReportDtos.java`, `reference/ReferenceDtos.java`, facility request/response DTOs under `facility/dto`, OPD request/response DTOs under `opd/dto`; corresponding entities under each listed module. The exact numeric discriminator inventory is in [TENANT_ID_MIGRATION_PLAN.md](TENANT_ID_MIGRATION_PLAN.md).

**Frontend callers:** `frontend/lib/data/remote/{backend_api_client,hospital_api_client,patient_api_client,online_clinical_api,hms_remote_repository,hms_sync_service}.dart`; `frontend/lib/data/database/daos/hms_dao.dart`; `frontend/lib/features/appointments/presentation/screens/appointment_list_screen.dart`; `frontend/lib/features/ipd/presentation/screens/admit_patient_screen.dart`.

**Test evidence inspected (not executed):** `backend/src/test/java/com/caresync/backend/BusinessApiTests.java`; `billing/service/BillingServiceTests.java`; `facility/controller/{WardControllerTests,RoomControllerTests,BedControllerTests}.java`; `facility/service/{WardServiceTests,RoomServiceTests,BedServiceTests}.java`; `facility/repository/{WardRepositoryTests,RoomRepositoryTests,BedRepositoryTests}.java`; `staff/mapper/StaffCreateRequestMapperTests.java`; `staff/dto/StaffCreateRequestTests.java`; `backend/src/test/java/com/caresync/backend/{patient/PatientManagementControllerTests,appointment/AppointmentControllerTests}.java`.

