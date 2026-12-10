# Module dependency map and integration order

## Main clinical and financial workflow

```mermaid
flowchart LR
  A[Hospital identity + membership] --> P[Patient]
  P --> AP[Appointment]
  D[Department + Doctor profile] --> AP
  AP --> O[OPD visit / encounter]
  P --> O
  O --> RX[Prescription]
  RX --> PH[Pharmacy dispensing]
  M[Medicine + batches] --> PH
  P --> LAB[Lab order]
  T[Lab test catalog] --> LAB
  O --> LAB
  LAB --> R[Lab results]
  P --> I[Invoice]
  O --> I
  AD[Admission] --> I
  S[Billable services] --> I
  I --> PAY[Payment]
  W[Ward / room / bed] -. local IPD workflow currently not connected by Reference Admission DTO .-> AD
  I --> REP[Reports]
  LAB --> REP
  PH --> REP
```

This describes a target workflow, not a claim that the full sequence is implemented. Current `ReferenceDtos.AdmissionRequest` has patient and visit identifiers but no ward/room/bed fields. Flutter admits to a selected local bed, while remote `/api/admissions` sync omits bed assignment; server and local occupancy can diverge.

## Module relationship inventory

| Module | Depends on | Current source evidence / integration gap | Suggested order |
|---|---|---|---|
| Hospital/account/membership | Hospital UUID/public ID, account, roles | `Hospital`, `AuthAccount`, `HospitalMembership`; numeric Hospital ID is in principal/JWT; membership-less fallback and bootstrap issue block universal context | First: identity, active membership, roles, safe bootstrap |
| Patient | Hospital, patient demographic identity | New Patient uses Hospital relation UUID; legacy paths use numeric IDs; offline patient UUID idempotency exists | First business entity; prerequisite to appointment, OPD, lab, pharmacy, billing |
| Department / doctor | Hospital, account membership, department | Core Department/DoctorProfile UUID model overlaps StaffDepartment/StaffMember doctor records | Consolidate identity mapping before dependent scheduling/clinical links |
| Appointment | Patient UUID, Doctor UUID, optional Department UUID, time zone | `/api/v1/appointments` exists; Flutter legacy POST `/api/appointments` sends local names/slot/token and is absent | After patient and doctor UUID resolution |
| OPD / vitals | Patient, appointment, doctor, membership | OpdVisit stores numeric and UUID tenant/resource references; selected reads rely on numeric principal hospital ID; vitals uses UUID tenant | After canonical tenant and appointment mapping |
| Visit / admission / prescription reference | Patient, VisitRecord or OpdVisit, StaffMember doctor | `ReferenceService` supports legacy VisitRecord and OpdVisit when resolving prescriptions; dual visit identity; admission lacks bed relationship and only create routes exist | Consolidate with encounter/OPD model; then discharge/bed mapping |
| Laboratory | Patient, visit, doctor, tenant-specific LabTest, LabOrder, results | Order links are scoped numeric; local payload uses UHID/testName/orderNo not backend patientId/testId/server order ID | After patient/doctor/visit identity adapters; before reporting |
| Pharmacy | Patient, visit/prescription, medicine, batches, stock adjustment | Queries scope by numeric tenant; dispensing uses reference resolution and batch locking | After patient, medicine catalog, prescription semantics |
| Billing | Patient, visit, admission, services, payments | Scoped invoice and payment operations; invoice itemId source not validated; frontend contract mismatch | After upstream resource IDs and payment semantics |
| Facilities | Ward → Room → Bed | Scoped by principal numeric hospital ID; parent checks; duplicate queries key only by parent IDs; no admission bed API link | Before inpatient bed workflow; add UUID/composite keys |
| Reports | Invoices/payments, lab orders, pharmacy stock, staff counts | Per-tenant numeric queries exist; no dashboard stats route | Last; consume verified aggregate module data |
| Audit/security | Account, tenant, action/resource, timestamp | Security audit exists; selected business audits; event tenant/purpose coverage is uneven | Cross-cutting from first phase; never defer tenant/audit fields until after data work |

## Implementation dependency order

1. Bootstrap/role/membership security and canonical Hospital UUID context.
2. Hospital registration direct activation and account/membership creation.
3. UUID tenant key expansion and Patient, Department, Doctor, Staff identity reconciliation.
4. Appointment API adapter and online/offline idempotency/conflict rules.
5. OPD/encounter, vitals and prescription convergence; preserve existing routes.
6. Admissions/facilities link and local bed synchronization.
7. Lab orders/results and pharmacy inventory/dispensing.
8. Billing item resolution and payment adapter.
9. Reports/dashboard compatibility, RLS and end-to-end PostgreSQL verification across all modules.

Security, audit, tenant constraints and compatibility contract tests run alongside every step, not only at the end.

