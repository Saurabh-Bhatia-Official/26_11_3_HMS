# CareSync – Hospital Management System

**Connecting Care. Simplifying Healthcare.**

CareSync is a full-stack, offline-capable Hospital Management System (HMS) featuring a cross-platform Flutter frontend and a Spring Boot backend.

## Project Structure

```text
HMS_project_complex/
├── frontend/                     # CareSync Flutter application
│   ├── lib/                      # UI, State, Domain and Data layers
│   ├── assets/                   # Images and branding
│   ├── test/                     # Unit and widget tests
│   ├── android/
│   ├── ios/
│   ├── web/
│   ├── macos/
│   ├── linux/
│   ├── windows/
│   └── pubspec.yaml
├── backend/                      # Spring Boot backend
│   ├── src/main/java/
│   ├── src/main/resources/
│   ├── src/test/java/
│   ├── pom.xml
│   ├── mvnw
│   └── mvnw.cmd
├── .github/
│   └── workflows/
├── .gitignore
├── feature.md
├── PROJECT_DOCUMENTATION.md
└── README.md
```

## 1. Frontend – Flutter

### Technologies
- Flutter and Dart
- SQLite for local/offline storage
- Cross-platform development

### Install dependencies

```powershell
cd frontend
flutter pub get
```

### Run the web application

On Windows:

```powershell
.\run_web.bat
```

Alternatively, use VS Code Run and Debug and select the CareSync Web configuration.

The default local launch options use the local database. Demo credentials shown on the sign-in screen are intended for local demonstration and do not represent backend accounts.

### Run frontend tests

```powershell
cd frontend
flutter test
```

### Key Features
- **Multi-Hospital Management:** Super Admin can manage and switch between hospitals and branches.
- **Role-Based Access Control (RBAC):** Role-specific access for Admin, Doctor, Nurse, Receptionist, Pharmacist, Lab Technician, Accounts and Staff.
- **Patient Management:** Patient registration, demographics, medical history and allergies.
- **OPD & IPD Management:** Outpatient queues, consultations, admissions and bed allocation.
- **Appointment Management:** Scheduling, token generation and status tracking.
- **Pharmacy Management:** Medicine inventory, dispensing and sales.
- **Billing & Invoicing:** Itemized charges, invoice calculation and payment tracking.
- **Bed & Ward Management:** Bed allocation, occupancy tracking and ward management.
- **Audit Logging & Security:** Session timeout, auto-lock and audit logs.
- **Offline Support:** Local SQLite database for offline functionality.

## 2. Backend – Spring Boot

### Technologies
- Java 21+
- Spring Boot 4.x
- Spring Web MVC and Spring Data JPA
- Spring Security and JWT authentication
- Spring Validation and Spring Boot Actuator
- SQLite for local backend development
- Neon PostgreSQL for the Neon database profile

### Run with the local profile

From the repository root:

```powershell
.\backend\run-local.cmd
```

Or run Maven directly:

```powershell
cd backend
.\mvnw.cmd spring-boot:run
```

The backend listens on port `12223` by default. The local profile supports Flutter web apps served from localhost development ports. It generates an ephemeral JWT secret when one is not supplied; restarting the backend invalidates tokens from the previous run.

### Run with the Neon profile

Stop any already-running backend instance first. Open PowerShell in the `backend` directory and configure the Neon database connection:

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

Replace the database placeholders with the connection details supplied by your Neon project. Keep database credentials private and do not commit them to source control.

### Development access and platform bootstrap

The following environment variables configure two development account provisioning stages. Set them in the same PowerShell session before starting the backend.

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

# Start the backend
.\mvnw.cmd spring-boot:run
```

**Configuration note:** The values assigned to these environment variables are examples and are not fixed. Developers may replace the usernames, PIN, password and full name with values of their choice, provided the values satisfy the application's validation rules. The environment variable names must remain unchanged because they are the configuration keys read by the application.

**Security guidance:**
- Use strong, unique credentials for each environment.
- Do not use the sample PIN or password in production.
- Keep real credentials in a secure secret manager or local environment configuration excluded from Git.
- Disable developer access and bootstrap provisioning after the required accounts have been created, unless they are intentionally needed in a controlled development environment.
- Never commit real PINs, passwords, JWT secrets or database credentials to GitHub.

### JWT configuration

For non-local deployments, provide `CARESYNC_JWT_SECRET` as a unique random secret of at least 32 bytes. Do not reuse a sample value or commit the secret. The application requires a valid secret outside the local development setup.

### Run backend tests

```powershell
cd backend
.\mvnw.cmd clean test
```

### Backend endpoints

| Service | URL |
|---|---|
| Backend Server | `http://localhost:12223` |
| Health Check | `http://localhost:12223/actuator/health` |

## 3. Connecting the Flutter App to the Backend

Start the backend, ensure a backend account has been provisioned, and run Flutter with the backend API origin:

```powershell
cd frontend
flutter run -d chrome --web-port=12221 --dart-define=CARESYNC_API_BASE_URL=http://localhost:12223
```

Sign in using a provisioned backend account to enable supported remote reads. When the backend is unreachable, supported screens can fall back to local SQLite data. Local-only accounts and data remain separate from backend accounts and records.

Patient creation, OPD visit starts and IPD admissions from a backend-authenticated session are queued with stable UUID references and retried when connectivity returns. Existing local history is not bulk-uploaded. Other mutations may remain local-only unless sent directly to the corresponding backend APIs. Review the current implementation and project documentation before relying on synchronization for workflows not listed as supported.

## 4. Database Configuration

- **Local backend database:** `jdbc:sqlite:./data/caresyncdb.sqlite`
- **SQLite storage:** `backend/data/`
- **Remote database:** Neon PostgreSQL, activated with the `neon` Spring profile.
- The Flutter app maintains its own local SQLite database for offline use.

For Neon, configure `NEON_JDBC_URL`, `NEON_DB_USERNAME` and `NEON_DB_PASSWORD` securely before starting the backend. The JDBC URL should use TLS, for example `sslmode=require`.

## 5. Authentication and API Overview

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/auth/login` | Authenticate and issue access/refresh tokens |
| `POST` | `/api/auth/refresh` | Rotate refresh tokens |
| `POST` | `/api/auth/logout` | Revoke a refresh token |
| `GET` | `/api/auth/me` | Return the authenticated account |

Business APIs are available under `/api/staff`, `/api/patients`, `/api/visits`, `/api/admissions`, `/api/prescriptions`, `/api/billing`, `/api/pharmacy`, `/api/lab` and `/api/reports`. They require bearer-token authentication and apply role-based authorization and hospital-scoped data access.

| API group | Main resources |
|---|---|
| `/api/patients` | Patient identity lookup and creation by stable UUID |
| `/api/visits` | Hospital-scoped visit references |
| `/api/admissions` | Admission references linked to patient visits |
| `/api/prescriptions` | Prescription references linked to visits |
| `/api/staff` | Departments and staff records |
| `/api/billing` | Service catalogue, invoices and payments |
| `/api/pharmacy` | Suppliers, medicines, batches, stock adjustments and dispensing |
| `/api/lab` | Test catalogue, lab orders, results, verification and delivery |
| `/api/reports` | Summary, daily revenue and low-stock alerts |

Unmapped backend routes are denied by default. Configure browser origins through `CARESYNC_CORS_ALLOWED_ORIGINS`.

For authorization rules, request formats, data scope and deployment limitations, see [backend/SECURITY.md](backend/SECURITY.md).

## 6. Development and Testing

Run frontend and backend tests independently.

**Frontend**

```powershell
cd frontend
flutter pub get
flutter test
```

**Backend**

```powershell
cd backend
.\mvnw.cmd clean test
```

## 7. Security Notice

- Never commit real passwords, PINs, API keys, database credentials or private configuration files.
- Use strong, unique credentials outside local development.
- Keep `.env` files and local secret files excluded from version control.
- Disable temporary developer-access and bootstrap mechanisms when they are no longer required.
- Use a private JWT signing secret of at least 32 bytes for non-local environments.
- Rotate credentials immediately if they are exposed.

## 8. Project Information

- **Project Name:** CareSync – Hospital Management System
- **Repository:** `HMS_project_complex`
- **Frontend:** Flutter
- **Backend:** Spring Boot
- **Databases:** SQLite and Neon PostgreSQL

---

**CareSync – Connecting Care. Simplifying Healthcare.**

## Documentation

For the structured project overview, architecture guide, setup instructions, workflows and current limitations, see [PROJECT_DOCUMENTATION.md](PROJECT_DOCUMENTATION.md). For the feature list, see [feature.md](feature.md).
