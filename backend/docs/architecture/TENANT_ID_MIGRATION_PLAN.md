# Canonical tenant identity and migration plan

## Canonical rule

Use `Hospital.id` (UUID / database column `hospital_uuid`) as the only internal tenant key in application services, tenant-owned rows, repository predicates, composite foreign keys, RLS settings, events, and API ownership checks. Keep the public 12-digit Hospital ID as a user-facing lookup/login selector only. It must never be a trusted tenant authorization claim by itself.

## Identifier mapping

| Identifier | Current meaning/source | Target use |
|---|---|---|
| Hospital UUID | `Hospital.id`, UUID primary key; referenced by newer patient/appointment/department/doctor/membership model | Canonical internal tenant identity. Resolve via authenticated active membership. |
| Public 12-digit Hospital ID | `Hospital.hospitalId` (Long, unique/check-constrained), currently generated during human approval; exposed as string in hospital DTOs | Under the Phase 0.2 business direction, generate during direct registration/activation. Keep as public login/selection/display key; resolve to UUID after validation. Do not use in clinical service API. |
| Account ID | `AuthAccount.id` Long; principal `userId`; refresh tokens and audit actor reference it | Principal identity, not tenant identity. |
| Membership ID | `HospitalMembership.id` UUID; `TenantContext.membershipId` | Authorization relationship and audit reference; prove active account-to-hospital association. |
| Legacy numeric `hospital_id` | Public ID copied into `HospitalScopedEntity` and numerous legacy tables; also `AuthAccount.hospitalId`, refresh token and OPD | Transitional denormalized key only; backfill/cross-map to canonical Hospital UUID, then remove from authorization/query role after compatibility window. |

## Current usage inventory

| Area / files | Current tenant representation | Required target |
|---|---|---|
| `hospital/entity/Hospital.java`, `HospitalRepository`, hospital DTOs/controllers | UUID primary key plus separate nullable 12-digit Long; public DTO often serializes public ID as string | Preserve dual identity; make UUID explicit in internal and API contracts that need stable tenant key; never expose public UUID as login selector. |
| `security/AuthAccount.java`, `AuthDtos.UserResponse`, `AuthService`, `RefreshToken`, `AccessTokenService` | Account row and JWT carry numeric hospital ID; hospital login takes 12-digit string | Resolve membership to UUID on authentication; token should identify account/session, and tenant selection must be verified against active membership. Avoid trusting hospital claim as authority. |
| `membership/HospitalMembership.java`, `HospitalMembershipRepository`, `MembershipService`, `TenantContext` | Membership relation references Hospital UUID; context stores both UUID and public Long | Keep membership UUID â†’ Hospital UUID as canonical; numeric field only for compatibility/display. |
| `common/HospitalScopedEntity.java` plus `staff/StaffMember`, `staff/Department` | `hospital_id` Long discriminator | Replace with UUID `hospital_uuid`; add composite FKs and RLS. |
| `pharmacy/Supplier`, `Medicine`, `MedicineBatch`, `StockAdjustment`, `Dispensing` and repositories/DTOs | Numeric tenant discriminator; many request/response IDs are Long | Canonical UUID tenant column; keep resource primary IDs as internal IDs only where compatibility requires. |
| `lab/LabTest`, `LabOrder`, repositories and `LabDtos` | Numeric tenant discriminator; patient/visit/doctor/test identifiers numeric; order UUID also present | UUID tenant FK; preserve resource IDs while API adapters translate; composite links. |
| `billing/BillableService`, `Invoice`, repositories and `BillingDtos` | Numeric tenant discriminator and numeric patient/visit/admission/item IDs | UUID tenant FK; validate every referenced aggregate in UUID tenant. |
| `reference/VisitRecord`, `AdmissionRecord`, `PrescriptionRecord`, repositories/DTOs | Numeric tenant discriminator; requests mostly resource UUID strings; doctor ID Long; responses return Long IDs | UUID tenant FK; consider UUID-only public identifiers with transition adapters. |
| `facility/Ward`, `Room`, `Bed`, repositories and DTOs | Numeric tenant discriminator; parent IDs Long | UUID tenant FK and composite parent keys; maintain old numeric resource IDs during client transition. |
| `opd/OpdVisit`, repositories, services and DTOs | Both `hospitalId` Long and `hospitalUuid` UUID; patient/doctor/department/appointment also have numeric and UUID forms | Remove dual-write after verified backfill; UUID-only joins internally. `Vitals` already uses hospital UUID but visit ID is numeric; add composite FK to visit tenant key. |
| Newer `Patient`, `Appointment`, `Department`, `DoctorProfile`, schedules/exceptions | JPA `Hospital` relation UUID and tenant-qualified repositories | Keep as pattern; add composite FKs/RLS and verify every query. |
| DTO IDs | Mixed numeric IDs, UUID strings, both forms | Public API may retain old numeric fields temporarily; mark contract, don't use as tenant authority, version a UUID migration path. |

### Explicit numeric-tenant entity/repository/DTO inventory

`HospitalScopedEntity.hospitalId` is the Long discriminator inherited by `staff/entity/StaffMember`, `staff/entity/Department`, `patient/entity/PatientRecord`, `pharmacy/entity/{Supplier,Medicine,MedicineBatch,StockAdjustment,Dispensing}`, `lab/entity/{LabTest,LabOrder}`, `billing/entity/{BillableService,Invoice}`, and `reference/{VisitRecord,AdmissionRecord,PrescriptionRecord}`. These have tenant-aware repositories in the corresponding packages, but the repository method parameters remain `Long hospitalId`.

Explicit numeric `hospitalId` fields are in `hospital/entity/Hospital` (public identifier, not discriminator), `security/AuthAccount`, `security/RefreshToken`, `patient/entity/Patient` (alongside Hospital relation), `facility/entity/{Ward,Room,Bed}`, and `opd/entity/OpdVisit` (alongside `hospitalUuid`). `HospitalIdAllocation.hospitalId` is the sequence allocation number, not a tenant field. `opd/entity/Vitals` uses hospital UUID, while its visit identifier is still numeric.

Numeric-tenant repository interfaces include `staff/{StaffRepository,StaffDepartmentRepository}`, `pharmacy/{SupplierRepository,MedicineRepository,MedicineBatchRepository,StockAdjustmentRepository,DispensingRepository}`, `lab/{LabTestRepository,LabOrderRepository}`, `billing/{BillableServiceRepository,InvoiceRepository}`, `reference/{VisitRepository,AdmissionRepository,PrescriptionRepository}`, `facility/{WardRepository,RoomRepository,BedRepository}`, `opd/OpdVisitRepository`, and `patient/PatientRepository` (which still has methods keyed by `Hospital_HospitalId`). Account/session identity repositories also query by numeric account/hospital values: `AuthAccountRepository`, `RefreshTokenRepository`, and membership resolution methods in `HospitalMembershipRepository`.

Numeric request/response fields appear in `AuthDtos.UserResponse.hospitalId`; `HospitalLoginRequest.hospitalId` is a string public ID; `StaffDtos` uses Long department/staff IDs; `PharmacyDtos` uses numeric patient, visit, prescription, medicine, batch and supplier IDs; `LabDtos` uses numeric patient, visit, doctor, test and order IDs; `BillingDtos` uses numeric patient, visit, admission, catalog item and invoice IDs; facility DTOs use numeric ward/room/bed IDs; `OpdVisitRequest/Response` and `VitalsRequest/Response` use numeric visit/resource IDs alongside some UUIDs; `ReferenceDtos` uses UUID patient/visit idempotency keys but numeric doctor ID and returns Long database IDs. Controller paths include legacy numeric IDs in `/api/staff/**`, `/api/pharmacy/**`, `/api/lab/orders/{id}`, `/api/billing/invoices/{id}`, `/api/v1/facilities/**`, `/api/v1/opd/**`; public hospital lookup/login uses the 12-digit public ID.

These are the exact source-level categories observed, not proof that all named entities have a checked-in Flyway table migration; confirm actual PostgreSQL catalogs and FKs before migration design.

## Safe staged plan (no migration performed)

1. **Inventory and backup:** Inspect actual PostgreSQL catalogs, row counts, duplicate/orphan relationships, null tenant keys, existing pending/approved/rejected registrations, and all persisted databases. Take verified backups and agree RPO/RTO.
2. **Resolve mapping:** For every legacy numeric `hospital_id`, join to `hospitals.hospital_id` and record its `hospital_uuid`. Reject orphan/duplicate mappings for manual review; do not infer from patient or account data.
3. **Membership reconciliation:** Identify hospital accounts with missing, duplicate, inactive, or mismatched membership. Since current login fallback permits membership-less accounts, reconcile records before tightening authentication.
4. **Expand:** Add nullable canonical UUID tenant columns and composite unique/index structures with forward-only Flyway migrations. Add dual-write in a later approved code phase. Avoid destructive changes.
5. **Backfill:** Batch-populate UUID from approved Hospital mapping, verify row-level counts and all relationship tenant matches. Keep numeric ID during compatibility period.
6. **Constrain:** Add NOT NULL, tenant-scoped uniqueness, composite FKs and RLS after validation. Run app with PostgreSQL test role and enforce fail-closed policies.
7. **Switch reads:** Deploy UUID-scoped repository paths; compare shadow results and audit mismatches. Preserve API contracts through adapters.
8. **Contract:** After every consumer and rollback window is clear, retire numeric database discriminator in a later migration. Keep public 12-digit ID in Hospital table.

No migration, backfill, database query against production, or source change was performed for this plan.


## Clarification — public Hospital ID must not gate authentication

This plan's public-ID rows describe legacy schema/API usage, not the approved user requirement. The current policy is: keep Hospital UUID as canonical, retain account-identifier/password authentication, and do not require public 12-digit ID for login or registration or use it to authorize/resolve the tenant. The value is FUTURE_SCOPE for display/lookup/verification. Existing source still requires it in `HospitalLoginRequest` and uses the numeric account/JWT value in membership resolution; record this as a current source gap. Preserve existing columns and generated data; no new migration for this future feature.
