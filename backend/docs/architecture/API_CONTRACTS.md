# API contracts and frontend compatibility audit

## Method

Controllers, DTOs and Flutter remote clients were inspected read-only. This document lists route families and source references rather than copying every DTO field; DTO Java records/classes and Dart request encoders are the authoritative field-level definitions. No contract was changed. Permissions below describe configured security matchers and observed service checks; legacy role-gated routes do not prove tenant-safe authorization.

## Endpoint families

The prior high-level inventory below is supplemented by exact legacy method/path, role, tenant, linked-record, query and test evidence in [ENDPOINT_TENANT_AUDIT.md](ENDPOINT_TENANT_AUDIT.md). Exact Flutter call matching and DTO incompatibilities are in [API_COMPATIBILITY_MATRIX.md](API_COMPATIBILITY_MATRIX.md).

| HTTP methods and route family | Auth / permissions | Request / response | Tenant and compatibility notes |
|---|---|---|---|
| POST `/api/auth/login`, `/hospital-login`, `/refresh`, `/logout`; GET `/api/auth/me` | Auth public except `/me` | `security/AuthDtos.java`; JSON token/user/error envelopes | Login supports hospital selector; login remains the account/membership validation boundary. Flutter client calls these paths. |
| POST `/api/v1/hospital-registrations`; GET `/api/v1/hospitals`, `/hospitals/lookup/{hospitalId}` | Public | Hospital DTOs; JSON | Public registration and hospital selection. Hospital ID is a lookup key, not authorization. |
| GET/POST `/api/v1/platform/hospital-registrations...` | `SUPER_ADMIN` | review/approval DTOs | Platform control plane; Flutter hospital client calls these. |
| GET/PATCH `/api/v1/hospitals/me...` | Authenticated versioned route | profile/time-zone DTOs | Service binds membership context. |
| CRUD/status `/api/v1/patients` | authenticated versioned API; service-level membership/tenant checks | `PatientCreateRequest`, `PatientUpdateRequest`, status request, response; paginated search | Tenant from principal; body UUID supports sync/idempotency behavior and needs cross-tenant collision tests. Flutter `patient_api_client.dart` matches these routes. |
| CRUD/status `/api/v1/departments`; doctor CRUD, schedules, exceptions, availability under `/api/v1/doctors` | authenticated versioned API; service roles | typed DTOs and pagination | Tenant UUID scoping in services. Flutter `online_clinical_api.dart` calls matching route families. |
| CRUD/event/reschedule/status/cancel `/api/v1/appointments` | authenticated versioned API; tenant-aware service | create/list filters and typed appointment/event responses | Flutter client matches route family. Validate patient/doctor IDs against same tenant. |
| Membership grant/list/get/role/activate/deactivate/revoke `/api/v1/memberships` | authenticated; service administrator checks | membership DTOs | Membership tenant derived from context; Flutter direct calls not found in searched remote clients. |
| OPD create/queue/status/get under `/api/v1/opd/visits`; vitals under `/api/v1/opd/visits/{visitId}/vitals` | authenticated versioned API; clinical role/service checks | typed request/response DTOs | Mixed numeric hospital ID and UUID context; bind query and path selectors to context. Frontend API usage not found in searched remote clients. |
| Wards/rooms/beds CRUD/status `/api/v1/facilities/...` | authenticated by versioned matcher | typed facility DTOs | Service takes numeric hospital ID; require context-bound tenant validation. Frontend APIs appear to use legacy admissions beds routes instead. |
| Legacy `/api/staff/**`, `/api/lab/**`, `/api/pharmacy/**`, `/api/billing/**`, `/api/reports/**`, `/api/visits`, `/api/admissions`, `/api/prescriptions` | configured role matchers | module DTOs; lists and object responses | Inspected legacy services generally scope using numeric authenticated Hospital ID and validate many linked resources. Remaining risks: membership-less auth fallback, missing TenantContext in several services, numeric ID use, incomplete test coverage, unverified RLS/FKs and coarse role matchers. Flutter calls several incompatible/missing endpoints; do not remove or silently repoint them. |

## Frontend compatibility gaps

- `backend_api_client.dart` covers auth and legacy calls; `hospital_api_client.dart`, `patient_api_client.dart`, and `online_clinical_api.dart` use current auth/hospital/patient/versioned paths.
- Flutter repository requests `/api/reports/dashboard/stats`, but inspected `ReportController` exposes `/summary`, `/revenue`, and `/stock-alerts`; this looks incompatible or stale and needs contract confirmation.
- Frontend references `/api/appointments`, `/api/visits`, `/api/admissions/beds`, `/api/admissions/{id}/discharge`, `/api/lab/orders/{id}/results`, `/api/billing/invoices/{id}/payments`, and corresponding legacy routes not all present in inspected controllers. A route-level contract reconciliation is required before implementation.
- Legacy APIs use numeric IDs while newer APIs use UUIDs and tenant context. Do not change response identifier formats or retire routes until consumers and sync behavior are inventoried.

## Validation and errors

Versioned DTOs use Jakarta validation in controllers; verify per-field limits and reject unknown/forbidden tenant fields explicitly. Common API envelope exists (`common/response/ApiResponse.java`), but some controller families return raw lists/DTOs and security writes a minimal `error` JSON. Document status codes, error bodies, pagination and sort rules per route before any contract normalization.


## Hospital ID scope clarification

The public 12-digit Hospital ID is a future display/lookup/verification feature and must not be required for registration or login, nor used for authorization or tenant resolution. Keep the existing account-identifier/password flow. Resolve current tenant UUID from the active membership associated with the authenticated account. Existing API route `/api/auth/hospital-login` and current DTO still require the public value, so current source is not yet compliant; this is recorded as an implementation gap and was not changed here.
