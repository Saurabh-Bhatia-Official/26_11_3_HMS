# CareSync HMS — Phase 2 Room Management

## Scope implemented

- Added an authenticated Flutter `FacilityRoomApi` adapter for the existing Spring Boot room endpoints:
  - `GET /api/v1/facilities/rooms` (optional `wardId` filter)
  - `POST /api/v1/facilities/rooms`
  - `PUT /api/v1/facilities/rooms/{roomId}`
  - `PATCH /api/v1/facilities/rooms/{roomId}/status`
- Added the Rooms tab content to the existing Bed Board `Manage Wards & Rooms` dialog.
- Room form includes active Ward dropdown, Room Number, Room Type, Floor and Description.
- Added room listing with ward name, type, floor, description, edit and active/inactive toggle.
- Added validation, loading, empty, retry and API error states.
- Requests use the authenticated backend client; hospital ownership is derived server-side, not accepted from UI input.
- Room dropdown only offers active wards; existing room labels resolve against all wards.
- Backend `RoomService` now rejects room creation or reassignment to an inactive ward with HTTP 409.
- Added a controller test for attempting to create a room under an inactive ward.

## Existing backend reused

The existing `RoomController`, `RoomService`, `RoomRepository`, `Room`, `RoomRequest` and `RoomResponse` already implement hospital-scoped CRUD, ward relationship, room-number uniqueness within a ward, and active status updates. No new room table or duplicate backend CRUD controller was introduced.

## Validation status

Source changes were inspected. Automated execution is pending because Flutter/Dart SDKs are not installed in this environment, and the Maven wrapper could not download Maven 3.10.0 from Maven Central. Run Flutter analysis/widget tests and the targeted `RoomControllerTests` locally before merging.

## Known boundary

Room records are managed through the backend API. This phase does not add Room CRUD to local Drift persistence or alter Bed allocation / IPD workflows; those remain part of Phase 3 integration.
