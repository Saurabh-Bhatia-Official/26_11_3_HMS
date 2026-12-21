# Authentication and authorization

## Current behavior

Evidence: `security/AuthController.java`, `AuthService.java`, `AccessTokenService.java`, `BearerTokenFilter.java`, `RefreshToken.java`, `RefreshTokenCleanupJob.java`, and `SecurityConfiguration.java`. Password encoding uses BCrypt cost 12. Login and hospital-login are public; access JWT authentication reloads account state, checks active state, token version, account role/hospital claim, hospital approval, membership, and session family. Refresh tokens are random opaque values stored as hashes; refresh rotates under transaction/row locks, revokes token family on reuse, and logout revokes the family. Security audit events are written for auth lifecycle events. Stateless sessions and deny-all for unmatched routes are configured.

The configured roles differ from the product-role list: `SecurityRole` supports platform and hospital authorities, while `MembershipRole` has hospital-specific roles including `HOSPITAL_SUPER_ADMIN`. Older `/api/*` matchers explicitly include platform `SUPER_ADMIN` for hospital operations but often omit `HOSPITAL_SUPER_ADMIN`; scoped legacy services then deny platform identities without a hospital ID, but this is incidental and legacy hospital accounts without membership may still be accepted. Do not equate platform `SUPER_ADMIN` with a hospital administrator. The full current/target matrix and route mismatch are in [ROLE_PERMISSION_MATRIX.md](ROLE_PERMISSION_MATRIX.md).

## Target model

- Platform principal: `SUPER_ADMIN` is reserved for future platform management; do not prioritize platform UI or expand permissions in Phase 1. No clinical/financial record permission.
- Hospital principal: active membership and canonical tenant UUID. Proposed canonical hospital roles: `HOSPITAL_ADMIN`, `HOSPITAL_SUPER_ADMIN` as owner-level only if retained, `DOCTOR`, `NURSE`, `RECEPTIONIST`, `PHARMACIST`, `LAB_TECHNICIAN`, `ACCOUNTS`, `STAFF`. Keep `ADMIN` only as a safely mapped legacy alias during migration.
- Authorization must be enforced at service/use-case boundaries and supported by tenant-scoped repository APIs. Deny by default; restrict each action and sensitive-field view. Validate doctor-to-patient assignment/relationship where required by policy.

## Session controls to retain and strengthen

Keep short-lived signed access tokens, opaque hashed rotating refresh tokens, reuse detection, account/hospital/membership status checks, token version revocation, and security audit. Define access and refresh lifetimes, idle/absolute expiry, concurrent sessions, account recovery, rate limits, and key rotation as deployment policy. Use managed signing keys or a secret store; remove committed credential literals in a separate controlled change. Avoid logging credentials/tokens. Add refresh race/replay, revoked-token, role-change, suspension, and logout tests.

## Super Admin and exceptional access

Super Admin access to `/api/v1/platform/**` is currently role-gated. Keep platform routes separate. Any exceptional cross-tenant data access needs a dedicated permission, explicit reason/purpose, approval or break-glass process, narrow resource scope and duration, and tamper-resistant audit. Product analytics should be aggregate/de-identified and must not reveal patient records.

`MembershipService.allowsAuthenticationOrRefresh()` currently permits hospital accounts with no membership row as a legacy fallback. `TenantContextFilter` binds no context in that case; new services requiring context deny, but legacy services using only `AccessContext` can still derive numeric hospital ID from the principal. This prevents stating that every hospital request currently proves active membership. Resolve legacy accounts and remove this fallback before enforcing the target invariant.

`AuthAccountBootstrap.java` is also a production readiness blocker: on an empty account table and blank bootstrap username/password it seeds development/demo accounts, including a platform Super Admin, from hard-coded credential literals; the bean has no visible profile guard. Do not reproduce the values. Production must fail closed unless a secure explicit bootstrap path is configured, and local demo seeding must be restricted to an explicit development profile. The no-membership fallback appears to support these legacy/bootstrap accounts, but also accepts any membership-less hospital account; inventory accounts, reconcile memberships, then remove the general fallback.

## API behavior

401 for absent/invalid/expired/revoked authentication; 403 for authenticated but unauthorized or missing active membership; 404 for resource absent or outside tenant scope to reduce identifier probing. Error response contracts currently vary between plain `{error: ...}` security responses and common/API exception handlers; normalize only with a documented compatibility plan.


## Public Hospital ID clarification — current policy and source gap

Do not require the 12-digit public Hospital ID for login or registration and do not use it for authorization or tenant resolution. Keep it as a future-facing display/lookup/verification value. Hospital UUID remains canonical; tenant scope must come from the authenticated account's active membership resolved server-side.

Current implementation differs: `HospitalLoginRequest` requires the ID, `AuthService` compares it with the account's numeric hospital ID, and `TenantContextFilter` passes the JWT numeric hospital value into membership lookup. Source was not changed during this documentation update. This is a tracked auth/tenant implementation gap; any correction requires focused regression/security tests. No migration is required solely for future ID UI.
