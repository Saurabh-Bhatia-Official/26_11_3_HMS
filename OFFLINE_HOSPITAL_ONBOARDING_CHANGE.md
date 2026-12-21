# Offline Hospital Onboarding Change

## What changed
- The existing online hospital registration path remains the primary path.
- If the backend URL is not configured, or the registration request fails with `BackendConnectionException`, onboarding now uses the local SQLite-backed setup path instead of stopping with a server connectivity error.
- The offline path clearly labels its generated 12-digit reference as a temporary local reference. It is not represented as the canonical server Hospital ID.
- Offline account setup provisions the hospital and Super Admin, Hospital Admin, Doctor, Nurse, and Staff accounts through the existing `createHospitalWithDefaultStaff` DAO method.
- The hospital is stored with `PENDING_SYNC` status and its configured time zone is stored in hospital-scoped settings.
- The online API registration and server-side Super Admin provisioning code remains in place and is used whenever the backend is reachable.

## Important limitation
This change enables offline hospital onboarding and local account creation. The project source does not currently contain a hospital-registration synchronization workflow that maps a local hospital UUID to the server's canonical 12-digit Hospital ID and provisions those local accounts remotely. Therefore `PENDING_SYNC` is intentionally retained; automatic hospital provisioning sync is not claimed or fabricated by this patch.

## Validation
The source was reviewed and the modified registration branches were checked for their intended online/offline separation. Flutter/Dart SDK tooling was not available in the build environment, so `flutter analyze` and Flutter tests could not be executed here. Run these on the development machine:

```powershell
cd frontend
flutter pub get
flutter analyze
flutter test
```

Then test both paths:
1. Backend reachable: register a hospital and verify the existing server-issued Hospital ID and setup-token flow is unchanged.
2. Backend stopped: register a hospital, create role accounts, restart the app, and sign in using the local Super Admin credentials.
