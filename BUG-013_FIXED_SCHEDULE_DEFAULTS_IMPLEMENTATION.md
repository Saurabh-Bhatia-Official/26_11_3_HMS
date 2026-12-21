# BUG-013 – Default Doctor Schedule Implementation

## Changes

- Newly provisioned doctors receive a default recurring schedule in the same backend transaction as doctor provisioning.
- Default working days: Monday through Saturday.
- Morning interval: 09:00–13:00.
- Evening interval: 17:00–21:00.
- Slot duration: 20 minutes.
- Morning and evening are stored as separate schedule records; the 13:00–17:00 break is not bookable.
- Effective-from date uses the hospital's configured timezone.
- Existing doctors with no schedules can receive the same defaults through `POST /api/v1/doctors/{doctorUuid}/schedules/defaults`.
- The existing doctor schedule dialog exposes an **Apply default schedule** action when the doctor has no schedule records.
- The default action refuses to overwrite existing schedules and returns HTTP 409 instead.

## Expected schedule count

12 records per doctor: 6 weekdays × 2 sessions.

## Validation status

Added backend integration tests for:
- Automatic schedule creation during doctor provisioning.
- Applying defaults to an existing doctor with no schedules.
- Preventing a second default application.
- Availability generation returning 24 slots on a Monday (12 morning + 12 evening).

Tests could not be executed in this environment because the Maven Wrapper could not download Maven 3.10.0 from Maven Central. No Flutter/Dart SDK is installed in this environment, so Flutter formatting/analyzer/tests could not be run either.
