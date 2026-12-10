# Platform and hospital authorization matrix

## Current roles and enforcement

`SecurityRole` recognizes `SUPER_ADMIN`, `HOSPITAL_SUPER_ADMIN`, `ADMIN`, `DOCTOR`, `NURSE`, `RECEPTIONIST`, `PHARMACIST`, `LAB_TECHNICIAN`, `ACCOUNTS`, and `STAFF`. `MembershipRole` recognizes the same hospital roles except platform `SUPER_ADMIN`. `TenantContext` carries account ID, membership UUID, hospital UUID, numeric public Hospital ID, and membership role. JWT `role` is issued from `AuthAccount.role`; active-membership resolution verifies the membership role matches that account role. Membership grant/status changes update account role and revoke refresh tokens. `SecurityConfiguration` primarily gates by URL/method; newer services add operation checks.

The requested product label `HOSPITAL_ADMIN` is not a current enum value: code uses hospital `ADMIN` and provisions an initial `HOSPITAL_SUPER_ADMIN`. **Proposed decision:** use `HOSPITAL_ADMIN` as the canonical delegated hospital-administration role; keep `HOSPITAL_SUPER_ADMIN` as the hospital owner/initial account role because current membership management specifically requires it and protects that membership from self-change; keep `ADMIN` only as a compatibility alias during migration; reserve `SUPER_ADMIN` for future platform use and do not expand its UI or scope in Phase 1. A hospital-level owner can administer memberships but still receives no cross-hospital or platform privilege. This role mapping needs owner/product approval before code/data changes.

### Current role assignment evidence

- `AuthAccount.role` is persisted and copied into JWT role claim. `AuthAccountBootstrap.java` seeds demo `SUPER_ADMIN`, `ADMIN`, and hospital staff roles when the account table is empty and configured bootstrap username/password are blank; it also supports a configured initial account (`ADMIN` when a numeric hospital ID is supplied, otherwise `SUPER_ADMIN`).
- `HospitalManagementService.approve()` creates the first hospital account with role `HOSPITAL_SUPER_ADMIN`, then calls `MembershipService.provisionHospitalSuperAdmin()` to create the matching membership.
- `MembershipService.grant()` allows only staff roles from `MembershipRole.isGrantableByHospitalAdmin`; it does not grant `ADMIN` or another `HOSPITAL_SUPER_ADMIN`. Account role and membership role must match for authentication context.
- `DevWardAdminBootstrap.java` is profile-scoped and provisions a development `ADMIN` account; bootstrap paths need membership inventory because some create accounts without a membership row.
- Existing source-level assignments are not a database census. Inspect all deployed accounts and membership rows before mapping. Do not map solely by role string: require a valid Hospital UUID/public-ID association, account status, active membership state and role parity. Unmatched accounts must be quarantined for review, not silently elevated.

### Observed platform versus hospital matrix

| Capability | Platform `SUPER_ADMIN` | Hospital `HOSPITAL_SUPER_ADMIN` | `ADMIN` | Clinical/operational roles |
|---|---|---|---|---|
| Register hospital | Current review endpoints are platform-only; target new registration does not require human approval (see below) | No | No | No |
| Review/approve/reject hospital registration (`/api/v1/platform/**`) | Existing URL/service allows it; not part of required target workflow | Denied | Denied | Denied |
| Browse approved hospital names / lookup public 12-digit ID | Public | Public | Public | Public |
| Hospital profile/time zone | No tenant profile when platform identity has null hospital ID | Current-hospital service allows HOSPITAL_SUPER_ADMIN or ADMIN | Allowed by service policy | Denied unless explicitly allowed by route/service |
| Manage membership | Denied by tenant service absent active tenant context | Service allows selected membership operations; cannot grant platform/admin-equivalent roles | Service policy varies; list review needed | Denied |
| Patient/appointment/OPD/clinical data | **Must be denied**; current legacy matchers include SUPER_ADMIN but `AccessContext` denies the null tenant on inspected legacy services; `/api/v1/**` matcher alone is broad | Allowed only by operation policy and tenant context | Allowed according to current module policy | Role-specific in newer services; inconsistent in legacy routes |
| Staff/pharmacy/lab/billing/reports legacy routes | Matcher may pass platform SUPER_ADMIN but scoped services then fail when `AccessContext.hospitalId()` is null; this is incidental defense, not the desired policy | Legacy matcher does not include `HOSPITAL_SUPER_ADMIN`, so may receive 403 despite being hospital owner | Allowed by matching module routes | Module role matcher as configured |
| Subscription/platform configuration/aggregate analytics | Target-only; subscription lifecycle/platform analytics not implemented in inspected source | No | No | No |
| Cross-tenant support access | Denied by default | Denied | Denied | Denied |

`HOSPITAL_SUPER_ADMIN` mismatch is significant: legacy path rules use `hasAnyRole("ADMIN", "SUPER_ADMIN", ...)`, while new account provisioning creates `HOSPITAL_SUPER_ADMIN`; despite the latter being a recognized authority, it is not equivalent to `ADMIN` in those matchers. Do not fix by mapping platform SUPER_ADMIN to hospital ADMIN.

## Required target authorization matrix

| Permission family | Platform Super Admin | Hospital Admin | Doctor | Nurse | Receptionist | Pharmacist | Lab Technician | Accounts | Staff |
|---|---|---|---|---|---|---|---|---|---|
| `platform.hospital.manage` (register review, approve, activate/suspend, plans) | Yes, platform-scoped and audited | No | No | No | No | No | No | No | No |
| `platform.analytics.aggregate` | Yes, aggregate/de-identified only | No | No | No | No | No | No | No | No |
| `hospital.settings.manage` | No by default | Yes, own hospital | No | No | No | No | No | No | No |
| `membership.manage` | No hospital membership authority | Yes, own hospital; cannot create platform admins or another hospital admin | No | No | No | No | No | No | No |
| Patient registration/admin | No | Yes | Limited to care workflow | Limited to care workflow | Yes, demographics/intake | No | No | No | No |
| Clinical record read/write | No | Exceptional policy-controlled access; audited | Assigned care team | Assigned care team | No by default | Minimum dispensing context | Minimum lab-order context | No | No |
| Appointment/OPD operations | No | Yes, own hospital | Assigned/self schedule | Own workflow | Yes, scheduling/check-in | No | No | No | No |
| Pharmacy inventory/dispense | No | Yes | Prescribe only | No | No | Yes | No | No |
| Laboratory orders/results | No | Yes | Order/read as care policy | No | No | No | Process/verify by assigned permission | No | No |
| Billing/invoices/payments | No | Yes | No by default | No | No | No | No | Yes | No |
| Reports | Platform aggregate only | Own hospital | Scoped clinical reports by policy | Scoped clinical reports by policy | Operational only | Stock only | Lab operations only | Financial reports | No |

This is a proposed least-privilege matrix for review, not current enforcement. Split broad `ADMIN` into permission grants where necessary. Implement authorization in service/use-case boundaries; URL matchers remain an outer gate. The business decision for Phase 1 is to remove human approval/rejection as the required onboarding path; do not build Platform Admin UI or expand platform management. Existing approval APIs are called by `hospital_api_client.dart` and must remain compatible during a transition until pending records and callers are handled. Direct registration/activation still needs an approved identity/abuse-control rule.

## Exceptional support access

No support access is active by default. If approved later, require: (1) named support permission separate from SUPER_ADMIN; (2) a specific hospital and resource scope; (3) purpose/ticket and justification; (4) approval by authorized hospital contact or controlled break-glass approver; (5) short expiration (suggested maximum 30 minutes, renewable only through new approval); (6) MFA and re-authentication; (7) read-only by default, fields minimized; (8) no patient record export; (9) immutable audit event recording operator, approver, purpose, hospital UUID, resources/actions, timestamps, result and correlation ID; (10) alert and post-access review. Emergency override must be explicit and patient-safety governed, not hidden in platform role.

## Authentication gap affecting tenant roles

`MembershipService.allowsAuthenticationOrRefresh()` returns true for a hospital account when it has no membership row (`membership.isEmpty() || ...`). No source comment explains the historical reason. A concrete dependency does exist: `AuthAccountBootstrap.java` seeds local hospital demo accounts without membership rows, and `DevWardAdminBootstrap.java` provisions a development admin account; the fallback allows such accounts to authenticate. It also accepts any other membership-less hospital account. `TenantContextFilter` binds only when membership resolution succeeds, while legacy `AccessContext` reads hospital ID directly from principal. Such an account can use legacy numeric-ID endpoints without a membership context if its hospital is approved. Inventory and reconcile accounts, isolate demo bootstrapping, then require active membership on every tenant route; do not remove the fallback before that transition.

