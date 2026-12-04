@echo off
setlocal
cd /d "%~dp0"
set "SERVER_PORT=12223"
set "SPRING_PROFILES_ACTIVE=local"
REM Enable initial Super Admin account creation
set "SPRING_DATASOURCE_URL=jdbc:postgresql://localhost:5432/YOUR_DATABASE"
set "SPRING_DATASOURCE_USERNAME=caresync_app"
set "SPRING_DATASOURCE_PASSWORD=123456789"
set "CARESYNC_BOOTSTRAP_ENABLED=true"
set "CARESYNC_BOOTSTRAP_USERNAME=superadmin"
set "CARESYNC_BOOTSTRAP_PASSWORD=superadmin@1234"
set "CARESYNC_BOOTSTRAP_FULL_NAME=Platform Administrator"

if not defined CARESYNC_CORS_ALLOWED_ORIGINS set "CARESYNC_CORS_ALLOWED_ORIGINS=http://localhost:12221"

for /f "delims=" %%S in ('powershell.exe -NoLogo -NoProfile -NonInteractive -Command "$bytes = New-Object byte[] 32; $rng = [Security.Cryptography.RandomNumberGenerator]::Create(); try { $rng.GetBytes($bytes); [Convert]::ToBase64String($bytes) } finally { $rng.Dispose() }"') do set "CARESYNC_JWT_SECRET=%%S"

if not defined CARESYNC_JWT_SECRET (
    echo Failed to generate CARESYNC_JWT_SECRET. 1>&2
    exit /b 1
)

call mvnw.cmd spring-boot:run
exit /b %ERRORLEVEL%
