# Testing strategy and current evidence

## Existing test inventory (not run in Phase 0)

Tests exist for application context, business APIs, SQLite persistence, patient management, appointments, departments, doctors/scheduling, membership, billing service, hospital registration lifecycle/management/rate limiting, auth/token/migrations, API errors, and facility CRUD/repositories/services. Examples: `src/test/java/com/caresync/backend/BusinessApiTests.java`, `patient/PatientManagementControllerTests.java`, `appointment/AppointmentControllerTests.java`, `security/AuthControllerTests.java`, `security/AccessTokenServiceTests.java`, `hospital/HospitalRegistrationLifecycleTests.java`, and `facility/*Tests.java`. Test configuration includes H2 by default and a PostgreSQL profile. These files are not proof of a passing run or PostgreSQL behavior.

Some mandatory negative scenarios already have test cases: `PatientManagementControllerTests` covers foreign-hospital UUID read/update denial, request-body tenant spoofing, concurrent tenant context isolation, and invalidated membership; `AppointmentControllerTests` covers cross-hospital patient association and concurrent booking; `HospitalRegistrationLifecycleTests` covers concurrent approvals and sequence allocations. Treat these as implemented test cases, not verified results, until executed against the intended PostgreSQL profile. The invoice-by-UUID, laboratory-result isolation, database RLS, background-job tenant isolation, and Super Admin clinical-data denial scenarios still need explicit test cases/evidence.

`BusinessApiTests` also covers hospital-scoped invoice flows, pharmacy batch/dispensing concurrency, lab order workflow, hospital/patient-scoped visit/admission/prescription references, and selected report calculations. `BillingServiceTests` covers billing service behavior; facility controller/service/repository suites cover CRUD. These do not establish cross-tenant denial for every audited endpoint. Use [ENDPOINT_TENANT_AUDIT.md](ENDPOINT_TENANT_AUDIT.md) as the per-route test matrix; explicit missing cases include staff CRUD isolation, pharmacy supplier/adjustment/dispensing foreign IDs, lab order/result foreign IDs, invoice UUID/non-owner behavior, reports noninterference, facility active-membership enforcement, OPD queue/context binding and all RLS/pool tests.

## Mandatory security tests

Ensure the following are covered as controller-to-PostgreSQL integration tests with two hospitals and separate memberships (some patient, appointment, and registration cases already exist as unrun test code):

1. Hospital A cannot read Hospital B patient.
2. Hospital A cannot update Hospital B patient.
3. Hospital A cannot delete Hospital B appointment.
4. Hospital A cannot fetch Hospital B invoice by UUID.
5. Hospital A cannot access Hospital B laboratory result.
6. Manipulated hospitalId in path/query/body is ignored or rejected; writes use authenticated tenant.
7. Invalid, expired, version-revoked, refresh-revoked/reused tokens are denied.
8. Doctor cannot call administrator-only operations.
9. Super Admin cannot access clinical records absent explicit scoped, audited authorization.
10. Concurrent hospital registration produces globally unique 12-digit IDs under PostgreSQL constraints/locking.
11. Parallel requests for distinct tenants never share request context or transaction-local RLS state, including failures and pooled connection reuse.
12. Background jobs process only explicit tenant batches and cannot leak context between jobs/retries.

For foreign-resource probes, verify no data/count/timing detail distinction where practical, and consistent 404 behavior.

## Test layers

- Unit: role/permission policy, tenant requirement, DTO validation, idempotency/conflict policy, token-family lifecycle.
- API integration: real Spring Security filters, JWT and membership resolution, pagination/search, nested foreign keys, error response contracts.
- PostgreSQL integration: actual migrations, composite constraints, transaction-local tenant context, RLS with non-owner role, fail-closed no-context behavior, pooled connection reuse, concurrent ID allocation.
- Contract: compare Dart call definitions and JSON payloads with controller/DTO examples, including status/error/pagination formats.
- Resilience/security: rate limits, replay, invalid inputs, resource enumeration, logging redaction, dependency scanning.
- Operations: migration rehearsal from a copy, backup restore, failover/recovery, health/readiness and alert checks.

Never test against production data. Use synthetic healthcare data and isolated disposable databases; preserve existing local data.

