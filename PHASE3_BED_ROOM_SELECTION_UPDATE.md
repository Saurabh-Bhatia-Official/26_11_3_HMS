# Bed Room Selection Update

## Scope
- Add a required Room dropdown to the Bed Board Add/Edit Bed dialog.
- Load active rooms from the authenticated Room API, filtered by the selected Ward ID.
- Reset room selection whenever the Ward changes.
- Validate that the selected room is active and belongs to the selected ward.
- Persist room ID, room number, ward ID, and floor in the hospital-scoped local beds table.
- Display room number on the Bed Board card.

## Persistence compatibility
The local `beds` table is created by `HmsDao` SQL rather than Drift-generated tables. Startup now checks `PRAGMA table_info(beds)` and adds missing `room_id`, `room_no`, `ward_id`, and `floor` columns without deleting existing bed records. The stored room ID is the backend facility Room ID; it is not a local Rooms-table foreign key.

## Scope boundary
Bed create/update still use the existing local DAO workflow. Full backend Bed CRUD synchronization remains part of Phase 3 integration and is not claimed by this update.

## Validation status
- Source-level changes inspected.
- SQLite schema upgrade and insert/update SQL should be exercised in the app's test environment.
- Flutter format/analyze/widget tests were not run because Flutter/Dart SDK is unavailable in this execution environment.
