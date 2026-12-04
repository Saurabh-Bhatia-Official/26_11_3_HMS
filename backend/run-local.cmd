@echo off
setlocal
cd /d "%~dp0"

REM Server configuration
set "SERVER_PORT=12223"
set "SPRING_PROFILES_ACTIVE=postgres"

REM Database configuration
set "SPRING_DATASOURCE_URL=jdbc:postgresql://localhost:5432/caresync_db"
set "SPRING_DATASOURCE_USERNAME=caresync_app"
set "SPRING_DATASOURCE_PASSWORD=YOUR_POSTGRES_PASSWORD"

REM CORS configuration
if not defined CARESYNC_CORS_ALLOWED_ORIGINS set "CARESYNC_CORS_ALLOWED_ORIGINS=http://localhost:12221"

REM Generate JWT secret
for /f "delims=" %%S in ('powershell.exe -NoLogo -NoProfile -NonInteractive -Command "$bytes = New-Object byte[] 32; $rng = [Security.Cryptography.RandomNumberGenerator]::Create(); try { $rng.GetBytes($bytes); [Convert]::ToBase64String($bytes) } finally { $rng.Dispose() }"') do set "CARESYNC_JWT_SECRET=%%S"

if not defined CARESYNC_JWT_SECRET (
    echo Failed to generate CARESYNC_JWT_SECRET. 1>&2
    exit /b 1
)

REM Start backend
call mvnw.cmd spring-boot:run

exit /b %ERRORLEVEL%