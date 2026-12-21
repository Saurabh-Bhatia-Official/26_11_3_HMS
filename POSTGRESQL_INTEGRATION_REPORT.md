# CareSync HMS – PostgreSQL Integration Report

- **Date**: 2026-12-18 12:00 IST
- **Database Engine**: PostgreSQL 18.6 (`caresync_test`)
- **Backend Runtime**: Spring Boot 4.1.2 (`--spring.profiles.active=postgres --server.port=12223`, Java 25, Hibernate 7)
- **CORS Configured For**: `http://localhost:12221`

---

## 1. Schema, Migrations & Safety Checks

- **Flyway Status**: Verified against `caresync_test` (`28` Flyway migrations applied cleanly without disabling validation or modifying historical applied migrations).
- **Pre-existing Tenant Safety**:
  - Hospital `100000000000` (`awds`) remained completely untouched (`0` test patients/mutations added).
  - Test operations were isolated strictly to Hospital `100000000001` (`PG Staff Verify Hospital`) and an isolated Hospital B created solely for cross-tenant authorization validation.
- **SQLite (`SQLITE_DQS=0`) Compatibility**: Verified alongside PostgreSQL pulls (`hms_dao.dart` fixed for `upsertRemoteMedicinesCache` and `upsertRemoteSuppliersCache`).

---

## 2. PostgreSQL-Specific Query Bugs Identified & Resolved

Hibernate 7 binds untyped `null` JPQL parameters (`:param is null or lower(col) like concat('%', :param, '%')`) in ways that cause PostgreSQL 18 strict type checking to infer `bytea` and throw:
> `SQLState: 42883 — ERROR: operator does not exist: text ~~ bytea`

Four affected repositories/services were refactored to use `JpaSpecificationExecutor<T>` with dynamic JPA Criteria `Specification<T>` predicates that omit unused filters from SQL altogether:

| Bug ID | Endpoint | Modified Classes | Verification |
|---|---|---|---|
| **BUG-001** | `GET /api/staff`, `GET /api/staff/page` | `StaffRepository`, `StaffService` | Live HTTP `200`, `StaffPostgresIntegrationTests`, `StaffControllerTests`, Chrome Staff Directory |
| **BUG-006** | `GET /api/lab/orders/page` | `LabOrderRepository`, `LabService` | `StaffPostgresIntegrationTests`, `e2e_postgres_verify.py`, PostgreSQL rows persisted |
| **BUG-007** | `GET /api/pharmacy/medicines/page` | `MedicineRepository`, `PharmacyService` | `StaffPostgresIntegrationTests`, `e2e_postgres_verify.py`, Chrome Medicine Master (`4` medicines) |
| **BUG-008** | `GET /api/billing/invoices/page` | `InvoiceRepository`, `BillingService` | `StaffPostgresIntegrationTests`, `e2e_postgres_verify.py`, PostgreSQL rows persisted |

---

## 3. PostgreSQL Verification Runs & Persisted Data Evidence

### A. Maven PostgreSQL Integration Suite
- Executed `StaffPostgresIntegrationTests` directly against PostgreSQL 18.6 (`caresync_test`):
  - **Result**: `Tests run: 2, Failures: 0, Errors: 0, Skipped: 0`, `BUILD SUCCESS`.
  - Covers empty/null filters, search by name/email/phone/registration number, role/department/active filters, soft-delete exclusion, tenant isolation, and paginated Lab/Pharmacy/Billing PostgreSQL queries.

### B. Live HTTP API + DB E2E Validation (`e2e_postgres_verify.py`)
- Executed directly against running Spring Boot (`http://localhost:12223`, `postgres` profile):
  - **Result**: **`83 passed, 0 failed out of 83`**.
  - Verified auth/JWT/RBAC, hospital registration, tenant rejection across Hospital A vs Hospital B (`403`/`404`), Patients, Appointments, OPD, IPD/Wards/Rooms/Beds, Laboratory, Pharmacy, Billing, Staff/Departments, and Dashboard aggregation.

### C. Direct PostgreSQL (`psql`) Persistence Verification (`caresync_test`)
- Verified actual persisted records in `caresync_test` under Hospital `100000000001`:
  - `patients`: 9 non-deleted records (including `Rahul Sharma`, `UHID-657508177723`, phone `9876501234`)
  - `appointments`: persisted appointments including `aaba29db-1ad6-4ecd-bf92-58ed0833bb73` (`Scheduled Consultation`, `SCHEDULED`, `Rahul Sharma` / `UHID-657508177723`)
  - `staff_members`: 10 records
  - `lab_orders`: 5 records
  - `medicines`: 4 records (`Paracetamol E2E ...` visible in Chrome Medicine Master)
  - `invoices`: 4 records
- Verified Hospital `100000000000` (`awds`) patient isolation (`0` patients leaked or added).
