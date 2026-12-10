# Flutter to backend API compatibility matrix

## Scope

Read-only endpoint comparison across `frontend/lib/data/remote/{backend_api_client,hospital_api_client,patient_api_client,online_clinical_api,hms_remote_repository,hms_sync_service}.dart`, `frontend/lib/data/database/daos/hms_dao.dart`, and the appointment/IPD screens, against Java controllers. SQLite/Drift remains local authority for offline work in this phase; no Dart changes or API changes were made.

## Remote call inventory

| Flutter caller | Method + requested path | Backend match | Compatibility finding |
|---|---|---|---|
| `backend_api_client.dart`, `hospital_api_client.dart` | POST `/api/auth/login`, `/hospital-login`, `/refresh`, `/logout`; GET `/api/auth/me` | `AuthController` provides all | Route match. JSON fields in `AuthDtos`; refresh/logout require raw refresh token. Keep token response shape and expiry semantics. |
| `hospital_api_client.dart` | POST `/api/v1/hospital-registrations`; GET `/api/v1/hospitals`, `/hospitals/lookup/{hospitalId}` | `HospitalController` provides all | Route match; public Hospital ID is string-form 12 digits; lookup is not authorization. |
| same | GET `/api/v1/hospitals/me`; authenticated profile and PATCH `/api/v1/hospitals/me/time-zone` | Controller provides | Route match; profile exposes public Hospital ID. Tenant identity must remain server-derived. |
| same | GET `/api/v1/platform/hospital-registrations`; POST `/{id}/approve`, `/{id}/reject` | Controller provides | Route match, SUPER_ADMIN only; verify error and status formats stay consistent. |
| `patient_api_client.dart` | POST `/api/v1/patients`; PUT `/api/v1/patients/{uuid}`; PATCH `/{uuid}/status`; DELETE `/{uuid}`; GET collection with filters | `PatientController` provides | Route match. Patient UUID accepted for offline idempotency; server tenant overrides client hospital values. Compare validation/error envelope during contract tests. |
| `online_clinical_api.dart` | GET/POST/PUT/PATCH `/api/v1/departments` and status; GET/POST/PATCH `/api/v1/doctors`, schedules, schedule-exceptions, availability | `DepartmentController`, `DoctorController` provide | Route/method matches. DTOs use UUIDs for doctor/department relations and pagination. Verify Dart body fields and sorting/status. |
| same | GET `/api/v1/patients`; GET/POST `/api/v1/appointments`; GET `/{uuid}`, `/events`; POST `/reschedule`, `/cancel`; PATCH `/status` | Corresponding controllers provide | Route/method matches. Appointment create requires `patientUuid`, `doctorUuid`, optional `departmentUuid`, ISO offset `startsAt`, type; offline IDs must resolve to server UUIDs. |
| `hms_remote_repository.dart` | GET `/api/staff` | `StaffController` provides | Route match; output has numeric id + UUID and fields from StaffResponse. Validate mapper assumes expected field names. |
| same | GET `/api/lab/orders` | `LabController` provides | Route match, but filters/status response fields differ from SQLite LabOrderModel assumptions; there is no paging. |
| same | GET `/api/pharmacy/medicines`, `/medicines/{id}/batches`, `/suppliers`, `/stock/adjustments` | `PharmacyController` provides | Routes match. Backend IDs are numeric; response includes DTO names such as `quantityOnHand`, `mrpPaise` while local model uses legacy names. Mapping is required and should be contract-tested. |
| same | GET `/api/billing/invoices` | `BillingController` provides | Route matches; backend DTO uses numeric IDs, `invoiceType`, `totalPaise`, item/payment arrays; SQLite invoice is a separate legacy model. |
| same | GET `/api/reports/summary?from=&to=`, `/api/reports/revenue?from=&to=` | `ReportController` provides | Route match for these two; parameter formats are ISO dates. |
| same | GET `/api/reports/dashboard/stats` | No matching controller route | Missing endpoint. `ReportController` exposes `/summary`, `/revenue`, `/stock-alerts`; dashboard caller expects a separate response shape. |
| `hms_sync_service.dart` | GET `/api/admissions/beds` | No matching route | Missing. Current facilities routes are `/api/v1/facilities/beds` with optional wardId/roomId/status and a different DTO. |
| appointment screen / `hms_dao.dart` | POST `/api/visits` | `ReferenceController` provides POST `/api/visits` | Payload fields (`uuid`, `patientUuid`, visitType/date/status) match `VisitRequest` if UUID and enum-string constraints are respected. Response returns Long id plus UUID. |
| IPD screen | POST `/api/admissions` | `ReferenceController` provides POST `/api/admissions` | Payload aligns with `AdmissionRequest` fields, but status must be one of `admitted`, `discharged`, `transferred`; verify local status mapping and `reason` max 500. |
| IPD local sync and DAO | POST `/api/admissions/{id}/discharge` | No matching route | Missing. No backend admission update/discharge controller method. |
| `hms_dao.dart` | PUT `/api/admissions/beds/{bedNo}` | No matching route | Missing; also identifies bed by local string bed number, while versioned facility API uses numeric bed ID. |
| `hms_dao.dart` | POST `/api/appointments`; PUT `/api/appointments/{id}/status` | No matching legacy route. Only `/api/v1/appointments` exists, using different methods/paths. | Hard mismatch. SQLite payload includes patientName/UHID/doctorName/department/date/timeSlot/tokenNo; backend requires patientUuid/doctorUuid/startsAt/appointmentType and UUID route IDs. |
| `hms_dao.dart` | POST `/api/lab/orders` | Route exists | Payload mismatch: local body has `orderNo`, names, UHID, testName, parameters/status; backend requires numeric `patientId` and `testId`, accepts optional visit/doctor IDs and generates order number; response shape differs. |
| `hms_dao.dart` | POST `/api/lab/orders/{orderNo}/results` | Template exists as `/api/lab/orders/{id}/results` | Identifier mismatch: controller binds `long id`, client sends local order-number string. Body mismatch: backend expects `results[]` of `parameterName`, `value`, unit/range/flag; client sends `orderNo`, status, `parameters`, notes, resultDate. |
| `hms_dao.dart` | POST `/api/billing/invoices` | Route exists | Payload mismatch: backend requires patientId, patientName, invoiceType and item lines with item type/description/qty/prices; local body supplies invoiceNo/UHID/billType/totals/payment mode/status/date and lacks required items schema. |
| `hms_dao.dart` | POST `/api/billing/invoices/{invoiceNo}/payments` | Template exists as `/api/billing/invoices/{id}/payments` | Identifier mismatch: backend path requires numeric Long ID; client passes invoice-number string. Body mismatch: backend expects paymentMode and amountPaise, client sends invoiceNo/status/paidPaise. |
| `hms_dao.dart` local bed status | PUT `/api/admissions/beds/{bedNo}` | Missing, as above | Client sends bedNo/status/patientName/UHID; none maps to current BedRequest/BedStatusUpdateRequest safely. |

## Complete backend route inventory relevant to this audit

The backend exposes the exact tenant-audited methods in [ENDPOINT_TENANT_AUDIT.md](ENDPOINT_TENANT_AUDIT.md): Staff 9 routes; Pharmacy 13; Lab 10; Billing 8; Reports 3; Reference 3 create routes; facilities 15; OPD/vitals 9. The matrix above includes every observed Flutter remote call for those modules, including the calls with no backend match. Other versioned patient/department/doctor/appointment and hospital/auth calls are also listed above.

## Required compatibility approach

Do not silently redirect legacy `/api/*` clients to `/api/v1/*`. First document local-to-server field mapping and stable idempotency semantics; decide additive compatibility endpoints versus explicit client migration only after user approval. Keep response IDs and status/error contracts stable during the migration window. Never accept a local hospital ID as tenant authorization. A server adapter must resolve external resource IDs inside the authenticated tenant, reject ambiguous or unresolved identities, and return a durable server UUID for future sync.


## Public Hospital ID product scope correction

The 12-digit public Hospital ID is FUTURE_SCOPE for display, lookup, and verification only. Current registration/login must not require it; authorization and tenant resolution must use the authenticated account's active membership and canonical Hospital UUID. Preserve existing account-identifier/password authentication.

The current backend/frontend contract still requires the value on hospital login and the current filter uses the numeric token claim to resolve membership. This source mismatch is documented, not fixed by this doc-only update. Do not treat ID entry as a user prerequisite in product scope; a focused auth/membership compatibility change with security tests is required before claiming implementation compliance.
