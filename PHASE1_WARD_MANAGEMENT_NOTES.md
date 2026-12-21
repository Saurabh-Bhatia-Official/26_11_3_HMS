# Phase 1 — Ward Management

## Scope implemented

- Added the `Manage Wards & Rooms` action to the Bed Board toolbar, subject to the existing Beds create/edit permission checks.
- Added a Ward management dialog styled around the supplied reference: Wards/Rooms tabs, Add Ward form, existing wards list, edit action, and active/inactive switch.
- Connected create, list, update, and status operations to the authenticated Spring Boot facility endpoints.
- The frontend does not send a hospital ID. The backend derives the hospital from the authenticated principal and applies its administrator/tenant checks.
- Added `wardCode` to the frontend `WardModel` and mapped the backend's `active` response field.
- Added backend controller tests for successful ward update and active/inactive status transitions.
- Updated the Bed Board Add/Edit Bed dialog to load active wards from the authenticated Ward API and present them as a dropdown instead of free-text input.
- The dropdown validates that a real active ward is selected, stores the selected ward ID in the in-memory `BedModel`, and protects against hospital switching while the ward list is loading.

## Backend contract used

- `GET /api/v1/facilities/wards`
- `POST /api/v1/facilities/wards`
- `PUT /api/v1/facilities/wards/{wardId}`
- `PATCH /api/v1/facilities/wards/{wardId}/status`

Request fields: `name`, `wardCode`, `description`; status request: `active`.

## Deliberately deferred

Room management remains Phase 2. The Rooms tab is shown to preserve the supplied two-tab modal design but is not wired to room CRUD yet. Room selection and full backend Bed CRUD/allocation integration remain Phase 3. The current legacy local Bed DAO persists the ward name but does not yet persist the selected `wardId`; that requires the Phase 3 facility/Bed data-model integration.

## Validation limitations

The source archive was modified, but automated builds could not be run in this environment: the Maven wrapper attempted to download Maven 3.10.0 and the download failed; Flutter/Dart SDK executables are not installed in this environment. Run the Flutter formatter/analyzer/tests and the focused backend WardControllerTests on the development machine before merging.
