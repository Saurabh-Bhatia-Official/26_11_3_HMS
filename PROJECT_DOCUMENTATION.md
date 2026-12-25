# CareSync Hospital Management System

## Project Documentation

**Document audience:** New team members, project stakeholders, testers, and maintainers  
**Project type:** Cross-platform hospital operations application  
**Primary technologies:** Flutter, Dart, Java, Spring Boot, Drift, SQLite, PostgreSQL

---

## 1. Purpose and Scope

CareSync is a hospital management application intended to help hospital teams organize common administrative and operational work in one system. It provides a cross-platform user interface and a backend API for authentication and hospital data management.

The application covers workflows such as patient registration, appointments, outpatient and inpatient care, staff, beds, laboratory orders, pharmacy inventory, billing, and reports. The exact data available to a user depends on the selected operating mode, the user's role, and whether a backend connection is configured.

CareSync is an information-management tool. It does not replace professional medical judgment, clinical protocols, or a hospital's legal and privacy obligations.

## 2. At a Glance

| Area | Technology | Responsibility |
|---|---|---|
| User application | Flutter and Dart | Screens, navigation, local workflows, and user interaction |
| Local persistence | Drift and SQLite | Stores application data locally and supports offline workflows |
| Backend API | Java and Spring Boot | Authentication, authorization, business APIs, and server-side persistence |
| Backend persistence | SQLite for local development; PostgreSQL configuration | Stores backend-managed records |
| API security | Spring Security and JWT | Authenticates API requests and applies role and hospital access rules |
| Frontend state and navigation | Riverpod and GoRouter | Shares application state and maps URLs to screens |

The frontend and backend are separate applications. The frontend can be run on its own using local data, or configured to communicate with a running backend.

## 3. Main Capabilities

| Capability | Typical use |
|---|---|
| Patient management | Register patients and view or update patient records |
| Appointments | Schedule and manage appointments |
| OPD | Manage outpatient queues, consultations, and vitals |
| IPD and facilities | Manage admissions, wards, rooms, beds, transfers, and discharge-related records |
| Staff and doctors | Maintain staff, departments, doctor profiles, and schedules |
| Laboratory | Maintain test catalogues and track lab orders and results |
| Pharmacy | Manage medicines, suppliers, batches, stock, and dispensing |
| Billing | Create invoices and record payments |
| Reports | Review operational and financial summaries |
| Security and administration | Manage sessions, roles, memberships, hospital settings, and audit-related screens |

This table describes the areas represented in the source code. It does not imply that every feature is available in every mode or fully synchronized between local storage and the backend.

## 4. How the Application Is Organized

```mermaid
flowchart LR
    U[Hospital user] --> F[Flutter application]
    F --> L[(Local SQLite database)]
    F -->|Configured backend requests| A[Spring Boot API]
    A --> S[Authentication and authorization]
    A --> B[Hospital business modules]
    B --> D[(Backend database)]
```

### 4.1 Frontend

The Flutter application is under `frontend/`.

- `frontend/lib/main.dart` initializes the local database and starts the application.
- `frontend/lib/app.dart` configures the app shell, theme, localization, and router.
- `frontend/lib/features/` contains feature-specific screens.
- `frontend/lib/core/` contains shared services such as routing, authentication, permissions, theme, and common widgets.
- `frontend/lib/data/` contains database tables, DAOs, models, repositories, remote API clients, and synchronization code.
- `frontend/lib/domain/` contains domain entities and repository contracts.

The app uses Riverpod for dependency injection and state management, GoRouter for navigation, and Drift as its SQLite persistence layer.

### 4.2 Backend

The Spring Boot application is under `backend/`.

The Java packages are organized by business area, including `patient`, `appointment`, `opd`, `ipd`, `facility`, `staff`, `pharmacy`, `lab`, `billing`, and `reports`. Cross-cutting packages include `security`, `membership`, `tenant`, and `common`.

A common backend request path is:

1. A controller receives and validates an HTTP request.
2. A service applies business rules and authorization checks.
3. A repository reads or writes persisted entities.
4. A response DTO is returned to the client.

The exact implementation varies by module. When changing a feature, follow that module's existing patterns rather than assuming every module behaves identically.

### 4.3 Database and schema changes

The frontend and backend use separate databases. The frontend's local Drift/SQLite database is not the same database as the backend's SQLite or PostgreSQL database.

Backend SQL migrations are under `backend/src/main/resources/db/migration/`. Database settings vary by Spring profile. Review the active profile and migration settings before using any shared or deployed database; local defaults are for development, not a production deployment recipe.

## 5. Typical Business Workflows

### 5.1 Outpatient visit

1. Register or find a patient.
2. Schedule an appointment or add the patient to an outpatient workflow.
3. Record vitals and consultation information as needed.
4. Add related prescriptions or laboratory orders where supported.
5. Record related billing information where supported.

### 5.2 Inpatient admission

1. Select a patient and initiate an admission.
2. Assign or manage a bed through the available inpatient and facility workflows.
3. Record inpatient care activities, transfers, and discharge information where supported.
4. Review related billing and reports.

### 5.3 Pharmacy and laboratory

Pharmacy workflows include medicine and stock records, batches, and dispensing. Laboratory workflows include test catalogues, orders, and result processing. These modules may refer to patients, visits, prescriptions, or staff; linked records must be valid in the relevant hospital context.

The workflows above describe the intended user journey at a high level. For exact endpoint payloads and current frontend/backend compatibility, consult `backend/docs/architecture/API_COMPATIBILITY_MATRIX.md`.

## 6. Local, Offline, and Backend-Connected Modes

### Local application mode

The frontend has a local SQLite database and can run without a backend account. Its local data and sign-in state are separate from backend accounts and server records.

### Backend-connected mode

When configured, the frontend can authenticate with the backend and use remote API resources supported by the relevant screens and clients. The backend listens on port `12223` by default; the documented local Flutter web origin is `http://localhost:12221`.

### Synchronization limitations

Offline support should not be interpreted as universal or automatic synchronization:

- Existing local history is not bulk-uploaded when connecting to a backend account.
- The project has queued synchronization for selected patient, OPD visit, and IPD admission workflows.
- Editing existing visits or admissions is not generally synchronized.
- Many other operations remain local-only unless sent directly to a supported backend API.
- Backend responses are not universally cached to the local database.
- Some frontend and backend API routes or payloads are not yet compatible.

For implementation details and known mismatches, see `backend/docs/architecture/OFFLINE_ONLINE_SYNC.md` and `backend/docs/architecture/API_COMPATIBILITY_MATRIX.md`.

## 7. Authentication, Roles, and Hospital Data

The backend uses stateless API authentication with bearer JWTs. Spring Security protects API routes, and business modules apply role-based access rules. Hospital-owned data is intended to be separated by hospital context.

Important terms:

- **Authentication** confirms who is making a request.
- **Authorization** determines what that authenticated user may do.
- **Hospital membership** associates an account with a hospital and role.
- **Tenant or hospital scope** restricts hospital data to the appropriate hospital.

Do not treat a hospital ID supplied by the UI as proof of authorization. Server-side code must derive and validate access from the authenticated account and its membership. The system has both newer UUID-based and legacy numeric hospital identifiers; read the tenant and API documentation before changing data access.

See `backend/docs/architecture/AUTHENTICATION_AUTHORIZATION.md`, `backend/docs/architecture/MULTI_TENANCY.md`, and `backend/SECURITY.md` for deeper details.

## 8. Repository Map

```text
.
├── README.md
├── PROJECT_DOCUMENTATION.md
├── feature.md
├── frontend/
│   ├── lib/
│   │   ├── core/
│   │   ├── data/
│   │   ├── domain/
│   │   └── features/
│   ├── test/
│   └── pubspec.yaml
├── backend/
│   ├── src/main/java/com/caresync/backend/
│   ├── src/main/resources/
│   ├── src/test/
│   ├── docs/architecture/
│   ├── pom.xml
│   └── run-local.cmd
└── postman/
```

Additional platform directories under `frontend/` support Flutter targets such as web, Android, iOS, Windows, macOS, and Linux. The presence of a platform directory does not by itself guarantee that the current feature set has been validated on that platform.

## 9. Development Setup

### 9.1 Prerequisites

- Flutter SDK compatible with the constraint in `frontend/pubspec.yaml` (`>=3.4.0 <4.0.0`).
- Java 21 or a compatible JDK for the backend.
- Git.
- A supported development browser or Flutter target device.

### 9.2 Start the backend using the local profile

From the repository root, run:

```powershell
.\backend\run-local.cmd
```

The local launcher starts the backend on port `12223` and configures the documented local web origin when no CORS origin has already been set. It generates an ephemeral JWT secret for that run; restarting the local backend invalidates tokens issued with the previous secret.

The backend health endpoint is:

```text
http://localhost:12223/actuator/health
```

### 9.3 Start the frontend in local mode

In a second terminal:

```powershell
cd frontend
flutter pub get
.\run_web.bat
```

The frontend's local sign-in and local data are independent of backend account provisioning.

### 9.4 Configure Neon PostgreSQL and development accounts

To run the backend against Neon PostgreSQL, first obtain the connection details from the relevant Neon project. Stop any currently running backend instance before starting another one on the same port.

Open PowerShell in the `backend` directory. Set the database connection variables using your own Neon credentials:

```powershell
cd backend

$env:NEON_JDBC_URL = "jdbc:postgresql://<neon-host>/<database>?sslmode=require&channel_binding=require"
$env:NEON_DB_USERNAME = "<database-user>"

$securePassword = Read-Host "Neon DB password" -AsSecureString
$passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
try {
    $env:NEON_DB_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
}

$env:CARESYNC_CORS_ALLOWED_ORIGINS = "http://localhost:12221"
```

Then configure the Spring profile and the two development provisioning stages:

```powershell
# Database profile
$env:SPRING_PROFILES_ACTIVE = "neon"

# Developer Access – Stage 1
$env:CARESYNC_DEV_ACCESS_ENABLED = "true"
$env:CARESYNC_DEV_ACCESS_USERNAME = "superadmin"
$env:CARESYNC_DEV_ACCESS_PIN = "123456"

# Platform Super Admin – Stage 2
$env:CARESYNC_BOOTSTRAP_ENABLED = "true"
$env:CARESYNC_BOOTSTRAP_USERNAME = "platform_super_admin"
$env:CARESYNC_BOOTSTRAP_PASSWORD = "12345678"
$env:CARESYNC_BOOTSTRAP_FULL_NAME = "Platform Super Admin"
```

The values shown above are examples, not mandatory account details. Developers may choose different usernames, PINs, passwords, and display names, subject to the validation rules enforced by the application. Keep the environment variable names unchanged because they are the configuration keys consumed by the backend.

Start the backend from the same `backend` directory and PowerShell session:

```powershell
.\mvnw.cmd spring-boot:run
```

**Important configuration and security notes:**

- `NEON_JDBC_URL`, `NEON_DB_USERNAME`, and `NEON_DB_PASSWORD` must match the database credentials and connection details for the target Neon project.
- Use strong, unique values for developer access and platform bootstrap accounts. Do not use example credentials in production.
- The application may enforce password/PIN validation rules. Choose values that satisfy the current backend validation; the examples are not a guarantee that every value will be accepted.
- These environment variables apply to the current PowerShell session. Open a new terminal or close the session to clear session-scoped values.
- Disable developer access and bootstrap provisioning when they are no longer required, unless they are intentionally enabled in a controlled development environment.
- Do not commit credentials, tokens, connection strings, or local secret files to source control.
- Use a dedicated secret manager or secure environment configuration for shared and deployed environments.

### 9.5 Connect the frontend to the backend

After starting the backend and provisioning a backend account, launch the frontend with the backend base URL:

```powershell
cd frontend
flutter run -d chrome --web-port=12221 --dart-define=CARESYNC_API_BASE_URL=http://localhost:12223
```

Backend authentication requires valid backend credentials. Do not assume local demo accounts are backend accounts.

## 10. Tests and Quality Checks

Run the relevant component's tests from its directory.

### Frontend

```powershell
cd frontend
flutter test
```

### Backend

```powershell
cd backend
.\mvnw.cmd clean test
```

Use focused tests while iterating, then run the wider suite when appropriate. A passing test run should be recorded with the command and environment used; the existence of test files alone is not evidence that tests passed.

## 11. Safe Development Practices

- Never commit passwords, tokens, private keys, or production connection strings.
- Use synthetic patient and hospital data for development and tests.
- Do not use production databases for local testing.
- Do not accept client-supplied hospital identifiers as authorization.
- Preserve existing local data and migrations unless a task explicitly requires changing them.
- Validate API behavior and tenant isolation when changing backend controllers, services, repositories, or DTOs.
- Treat documented target architecture as a proposal unless the corresponding behavior is verified in source and tests.

Production deployment requires separate review of secrets, account provisioning, database migrations, tenant isolation, CORS origins, backups, monitoring, and recovery procedures. The local launcher is not a production deployment process.

## 12. Current Limitations and Design Notes

The repository contains both implemented behavior and design/assessment documents describing desired future behavior. In particular:

- Frontend/backend API compatibility is mixed; some calls and payloads do not match current backend routes or DTOs.
- Offline synchronization covers selected workflows rather than all features.
- Multiple hospital identifier formats remain in parts of the codebase.
- Tenant isolation is implemented differently across newer and legacy modules; review the endpoint-level audit before modifying tenant-sensitive code.
- Database configuration and schema management vary by profile and require production-specific validation.

These are areas requiring careful verification, not assumptions that every listed risk is fully resolved. The architecture decision register and technical assessments are in `backend/docs/architecture/`.

## 13. New Team Member Reading Path

1. Read `README.md` for the quickest setup and feature overview.
2. Read `feature.md` for a non-technical feature list.
3. Trace app startup through `frontend/lib/main.dart`, `frontend/lib/app.dart`, and `frontend/lib/core/router/app_router.dart`.
4. Pick one small feature and follow its screen, provider, repository/API client, backend controller, service, and repository.
5. Read the corresponding database entity and migration before changing persisted data.
6. Review API compatibility and tenant documentation before changing sync, authentication, or hospital-scoped behavior.
7. Run focused tests for the changed component.

## 14. Glossary

| Term | Meaning |
|---|---|
| API | A defined interface used by the frontend to communicate with the backend |
| DAO | Data Access Object; frontend helper for local database queries and updates |
| Drift | Dart library used to work with the frontend's SQLite database |
| DTO | Data Transfer Object; request or response structure used by an API |
| Flyway | Tool used to version and apply database migrations |
| IPD | Inpatient Department; workflows for admitted patients |
| JWT | Signed token used to authenticate API requests |
| OPD | Outpatient Department; workflows for patients who are not admitted |
| RBAC | Role-Based Access Control; permissions associated with user roles |
| Tenant | A hospital's logically isolated data scope in a shared application |
