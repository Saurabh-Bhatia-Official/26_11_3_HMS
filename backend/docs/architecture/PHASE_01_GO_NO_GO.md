# Phase 1 readiness â€” Go / No-Go

## Recommendation

**NO-GO for production or tenant-data migration. CONDITIONAL GO for Phase 1 implementation planning after explicit review/approval of the listed business and security decisions.** Phase 0.2 is documentation-only and no tests were run. Do not begin code changes until the user approves the final architecture and implementation plan.

## Readiness by area

| Area | State | Evidence / gate |
|---|---|---|
| Canonical tenant identity | Decision ready | Use `Hospital.id` UUID internally; public 12-digit ID only for display/login lookup. Legacy tables/repos/services still use numeric discriminator. |
| Roles | Not ready for data mapping | `HOSPITAL_ADMIN` absent; `ADMIN`, `HOSPITAL_SUPER_ADMIN`, `SUPER_ADMIN` coexist; URL matcher mismatch and account/membership parity rules. Approve role map and census before migration. |
| Hospital registration | Business direction set; implementation policy open | No human approval required for new registrations. Existing API client calls review/approve/reject and persisted pending records may exist. Decide activation verification and legacy row disposition. |
| Membership | Blocked for universal fail-closed invariant | `allowsAuthenticationOrRefresh()` permits missing membership; default bootstrap seeds such accounts. Reconcile deployed users and isolate dev bootstrapping first. |
| Runtime bootstrap/secrets | Production blocker | `AuthAccountBootstrap.java` can seed hard-coded demo accounts on an empty DB when bootstrap credential settings are blank; credential values intentionally omitted. Local/Postgres config and helper contain literals. Remove production seed path and use managed secrets. |
| Tenant query scoping | Partial | Legacy services often filter by numeric hospital ID; facilities/OPD do not uniformly require context; nested constraints absent; item links and some duplicate checks need integrity review. |
| PostgreSQL database isolation | Not implemented | No RLS. Default/profile schema modes include update/inherited update. Composite FKs and separate DB roles not established. |
| Flutter compatibility | Not ready | Missing routes and incompatible payloads for appointments, beds/discharge, lab result, invoice/payment and dashboard stats. Need tenant-local ID mapping decisions and idempotent adapters. |
| Tests | Existing source evidence, unverified | Patient, appointment, billing, pharmacy, lab, reference, facility and ID allocation test cases exist; none were run for this review, and endpoint/RLS gaps remain. |
| Operations | Not ready | No documented deployment manifests, RLS role proof, restore drill, RPO/RTO or migration rehearsal evidence. |

## Blocking issues

1. Prevent demo Super Admin credentials from being seeded in any production runtime.
2. Reconcile membership-less and role-mismatched accounts; then enforce active membership on all hospital routes and refresh sessions.
3. Approve role mapping, including whether HOSPITAL_SUPER_ADMIN remains a distinct hospital owner role.
4. Approve direct registration checks and treatment of existing pending/rejected registrations while preserving current Flutter compatibility.
5. Agree UUID migration and all local resource-ID mappings; never guess cross-system IDs.
6. Implement and verify all endpoint adapters and error/idempotency behavior without Flutter changes.
7. Establish PostgreSQL migrations, composite FKs, RLS, application/owner roles and pool safety on an isolated test database.
8. Run required positive/negative integration, contract and concurrency tests; complete restore/deployment controls.

## Required approval before code

- Approve `ARCHITECTURE_DECISIONS.md` and role matrix.
- Approve direct-registration activation/verification and legacy review endpoint transition.
- Approve Phase 1 scope and exact-file plan in `PHASE_01_IMPLEMENTATION_PLAN.md`.
- Approve test/deployment environment and account/data inventory access plan.
- Explicitly authorize Phase 1 implementation in a later instruction. This document does not grant implementation authorization.


## Current Hospital ID scope supersedes historical readiness wording

Any older “display/login lookup” wording is superseded by the 2026-11-28 product clarification: public Hospital ID is future-facing for display/lookup/verification; it must not be mandatory for login/registration or used for authorization/tenant resolution. Keep Hospital UUID canonical and preserve the current account-identifier/password flow. Current source still requires the ID and uses its numeric account/JWT form in membership resolution, so this is an implementation gap. No source or database code changed in this documentation update.
