# Doctor membership provisioning fix

## What changed

- Added `POST /api/v1/doctors/provision` to provision a doctor as one server-side transaction.
- The endpoint creates the doctor login account and active `DOCTOR` hospital membership, creates the hospital staff record, creates the doctor profile, and links the doctor profile to that staff record.
- The endpoint reuses existing membership, staff, doctor-profile and staff-link services, preserving their existing tenant and administrator checks.
- The Flutter remote doctor registration form now asks for a doctor login username and initial password and calls the provisioning endpoint instead of writing only to local Drift/SQLite.
- Remote non-doctor staff registration now calls `POST /api/staff`; local-mode registration continues to use the existing local DAO.
- Staff UUIDs are now generated as standard UUID values for compatibility with the backend API.

## Important

The backend build could not be executed in this environment because the Maven wrapper could not download Maven from Maven Central. Flutter/Dart tooling is also unavailable in this environment. Run the backend and Flutter checks in the development environment before deploying.
