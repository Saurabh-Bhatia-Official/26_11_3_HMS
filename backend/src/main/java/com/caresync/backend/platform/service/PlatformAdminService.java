package com.caresync.backend.platform.service;

import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import com.caresync.backend.hospital.dto.PlatformHospitalResponse;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.hospital.service.HospitalApiException;
import com.caresync.backend.platform.dto.PlatformDtos;
import com.caresync.backend.platform.entity.DeveloperAccessCredential;
import com.caresync.backend.platform.entity.PlatformAuditLog;
import com.caresync.backend.platform.entity.PlatformSettings;
import com.caresync.backend.platform.repository.DeveloperAccessCredentialRepository;
import com.caresync.backend.platform.repository.PlatformAuditLogRepository;
import com.caresync.backend.platform.repository.PlatformSettingsRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.BearerTokenFilter;
import com.caresync.backend.security.RefreshTokenRepository;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

@Service
public class PlatformAdminService {
    private static final String GENERIC_DEV_ERROR = "Invalid developer credentials.";
    private static final Set<HospitalStatus> REASON_REQUIRED_STATUSES = Set.of(
            HospitalStatus.SUSPENDED, HospitalStatus.REJECTED, HospitalStatus.DEACTIVATED);

    private final DeveloperAccessCredentialRepository devCredentials;
    private final PlatformSettingsRepository settingsRepository;
    private final PlatformAuditLogRepository auditLogs;
    private final HospitalRepository hospitals;
    private final AuthAccountRepository accounts;
    private final RefreshTokenRepository refreshTokens;
    private final PasswordEncoder passwordEncoder;
    private final JdbcTemplate jdbcTemplate;
    private final String appVersion;

    public PlatformAdminService(DeveloperAccessCredentialRepository devCredentials,
                                PlatformSettingsRepository settingsRepository,
                                PlatformAuditLogRepository auditLogs,
                                HospitalRepository hospitals,
                                AuthAccountRepository accounts,
                                RefreshTokenRepository refreshTokens,
                                PasswordEncoder passwordEncoder,
                                JdbcTemplate jdbcTemplate,
                                @Value("${caresync.app.version:1.0.0}") String appVersion) {
        this.devCredentials = devCredentials;
        this.settingsRepository = settingsRepository;
        this.auditLogs = auditLogs;
        this.hospitals = hospitals;
        this.accounts = accounts;
        this.refreshTokens = refreshTokens;
        this.passwordEncoder = passwordEncoder;
        this.jdbcTemplate = jdbcTemplate;
        this.appVersion = appVersion;
    }

    /** Stage 1 Developer Access Verification — NEVER issues a JWT or authenticates a user. */
    @Transactional(noRollbackFor = HospitalApiException.class)
    public PlatformDtos.DeveloperVerifyResponse verifyDeveloperAccess(PlatformDtos.DeveloperVerifyRequest request) {
        Instant now = Instant.now();
        String submittedUser = request.username().trim().toLowerCase(Locale.ROOT);
        DeveloperAccessCredential credential = devCredentials.findSingletonForUpdate().orElse(null);
        if (credential == null) {
            recordAudit(null, submittedUser, "DEVELOPER", "DEV_ACCESS_VERIFY",
                    "DEVELOPER_ACCESS", "1", null, null, "Not provisioned", "FAILURE", now);
            throw new HospitalApiException(HttpStatus.UNAUTHORIZED, GENERIC_DEV_ERROR, "DEV_ACCESS_DENIED");
        }
        credential.resetExpiredLockout(now);
        if (credential.getLockedUntil() != null && credential.getLockedUntil().isAfter(now)) {
            recordAudit(null, submittedUser, "DEVELOPER", "DEV_ACCESS_VERIFY",
                    "DEVELOPER_ACCESS", "1", null, null, "Locked out after repeated failures", "BLOCKED", now);
            throw new HospitalApiException(HttpStatus.TOO_MANY_REQUESTS,
                    "Developer access is temporarily locked due to repeated failed attempts.", "DEV_ACCESS_LOCKED");
        }

        boolean userMatches = credential.getUsername().equals(submittedUser);
        boolean pinMatches = passwordEncoder.matches(request.pin(), credential.getPinHash());
        if (!userMatches || !pinMatches) {
            credential.recordFailure(now);
            devCredentials.save(credential);
            recordAudit(null, submittedUser, "DEVELOPER", "DEV_ACCESS_VERIFY",
                    "DEVELOPER_ACCESS", "1", null, null, "Invalid credentials", "FAILURE", now);
            throw new HospitalApiException(HttpStatus.UNAUTHORIZED, GENERIC_DEV_ERROR, "DEV_ACCESS_DENIED");
        }

        credential.recordSuccess();
        devCredentials.save(credential);
        recordAudit(null, submittedUser, "DEVELOPER", "DEV_ACCESS_VERIFY",
                "DEVELOPER_ACCESS", "1", null, null, null, "SUCCESS", now);
        return new PlatformDtos.DeveloperVerifyResponse(true, "Developer access verified.");
    }

    @Transactional(readOnly = true)
    public PlatformDtos.DeveloperAccessStatusResponse getDeveloperAccessStatus(BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        return devCredentials.findById(DeveloperAccessCredential.SINGLETON_ID)
                .map(PlatformDtos.DeveloperAccessStatusResponse::from)
                .orElseGet(() -> new PlatformDtos.DeveloperAccessStatusResponse(false, null, null, null, 0, null));
    }

    @Transactional
    public PlatformDtos.DeveloperAccessStatusResponse updateDeveloperCredentials(
            PlatformDtos.UpdateDeveloperCredentialsRequest request,
            BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        Instant now = Instant.now();
        DeveloperAccessCredential credential = devCredentials.findSingletonForUpdate()
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND,
                        "Developer access credentials have not been provisioned during deployment."));
        if (!passwordEncoder.matches(request.currentPin(), credential.getPinHash())) {
            recordAudit(actor.userId(), actor.username(), actor.role(), "DEV_CREDENTIALS_UPDATED",
                    "DEVELOPER_ACCESS", "1", null, null, "Incorrect current PIN", "FAILURE", now);
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Current developer PIN is incorrect.");
        }
        String newUsername = (request.newUsername() == null || request.newUsername().isBlank())
                ? null : request.newUsername().trim().toLowerCase(Locale.ROOT);
        String newPinHash = (request.newPin() == null || request.newPin().isBlank())
                ? null : passwordEncoder.encode(request.newPin());
        if (newUsername == null && newPinHash == null) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Provide a new username or new PIN.");
        }
        String prev = "username=" + credential.getUsername();
        credential.updateCredentials(newUsername, newPinHash, now);
        devCredentials.save(credential);
        String next = "username=" + credential.getUsername() + (newPinHash != null ? ", pin=<rotated>" : "");
        recordAudit(actor.userId(), actor.username(), actor.role(), "DEV_CREDENTIALS_UPDATED",
                "DEVELOPER_ACCESS", "1", prev, next, "Authorized credential update", "SUCCESS", now);
        return PlatformDtos.DeveloperAccessStatusResponse.from(credential);
    }

    @Transactional(readOnly = true)
    public PlatformDtos.DashboardResponse dashboard(BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        long approved = hospitals.countByStatus(HospitalStatus.APPROVED);
        long active = hospitals.countByStatus(HospitalStatus.ACTIVE);
        PlatformSettings settings = loadOrCreateSettings();
        return new PlatformDtos.DashboardResponse(
                hospitals.count(),
                active + approved,
                approved,
                hospitals.countByStatus(HospitalStatus.PENDING),
                hospitals.countByStatus(HospitalStatus.UNDER_REVIEW),
                hospitals.countByStatus(HospitalStatus.SUSPENDED),
                hospitals.countByStatus(HospitalStatus.REJECTED),
                hospitals.countByStatus(HospitalStatus.DEACTIVATED),
                settings.isMaintenanceMode(),
                hospitals.findTop10ByOrderByCreatedAtDesc().stream()
                        .map(PlatformHospitalResponse::from).toList(),
                auditLogs.findTop15ByOrderByOccurredAtDesc().stream()
                        .map(PlatformDtos.AuditLogResponse::from).toList());
    }

    @Transactional(readOnly = true)
    public PaginationResponse<PlatformHospitalResponse> searchHospitals(
            String query, String status, int page, int size, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        PaginationRequest pagination = new PaginationRequest(page, size);
        HospitalStatus statusFilter = parseStatus(status);
        String normalizedQuery = (query == null || query.isBlank())
                ? null : "%" + query.trim().toLowerCase(Locale.ROOT) + "%";
        Page<Hospital> result = hospitals.searchForPlatform(statusFilter, normalizedQuery, PageRequest.of(page, size));
        return PaginationResponse.of(
                result.getContent().stream().map(PlatformHospitalResponse::from).toList(),
                pagination,
                result.getTotalElements());
    }

    @Transactional
    public PlatformHospitalResponse updateHospitalProfile(
            UUID hospitalUuid, PlatformDtos.UpdateHospitalProfileRequest request,
            BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        Hospital hospital = hospitals.findByIdForUpdate(hospitalUuid)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found"));
        String prev = "name=" + hospital.getName() + ", email=" + hospital.getEmail() + ", phone=" + hospital.getPhone();
        Instant now = Instant.now();
        hospital.updatePlatformProfile(request.name(), request.type(), request.address(),
                request.city(), request.district(), request.state(), request.pincode(),
                request.phone(), request.email(), now);
        hospitals.saveAndFlush(hospital);
        String next = "name=" + hospital.getName() + ", email=" + hospital.getEmail() + ", phone=" + hospital.getPhone();
        recordAudit(actor.userId(), actor.username(), actor.role(), "HOSPITAL_PROFILE_UPDATED",
                "HOSPITAL", hospitalUuid.toString(), prev, next, null, "SUCCESS", now);
        return PlatformHospitalResponse.from(hospital);
    }

    @Transactional
    public PlatformHospitalResponse updateHospitalStatus(
            UUID hospitalUuid, PlatformDtos.UpdateHospitalStatusRequest request,
            BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        HospitalStatus targetStatus = parseStatus(request.status());
        if (targetStatus == null) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid hospital status is required.");
        }
        String reason = request.reason() == null ? null : request.reason().trim();
        if (REASON_REQUIRED_STATUSES.contains(targetStatus) && (reason == null || reason.isEmpty())) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                    "A reason is required when setting status to " + targetStatus.name() + ".");
        }
        Hospital hospital = hospitals.findByIdForUpdate(hospitalUuid)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found"));
        HospitalStatus previous = hospital.getStatus();
        Instant now = Instant.now();
        hospital.transitionPlatformStatus(targetStatus, reason, now);
        hospitals.saveAndFlush(hospital);
        recordAudit(actor.userId(), actor.username(), actor.role(), "HOSPITAL_STATUS_CHANGED",
                "HOSPITAL", hospitalUuid.toString(), previous.name(), targetStatus.name(), reason, "SUCCESS", now);
        return PlatformHospitalResponse.from(hospital);
    }

    @Transactional(readOnly = true)
    public PlatformDtos.SettingsResponse getSettings(BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        return PlatformDtos.SettingsResponse.from(loadOrCreateSettings());
    }

    @Transactional
    public PlatformDtos.SettingsResponse updateSettings(
            PlatformDtos.UpdateSettingsRequest request, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        PlatformSettings settings = loadOrCreateSettings();
        String prev = "platformName=" + settings.getPlatformName()
                + ", maintenanceMode=" + settings.isMaintenanceMode();
        Instant now = Instant.now();
        settings.update(request.platformName(), request.platformLogoUrl(), request.supportEmail(),
                request.supportPhone(), request.globalAnnouncement(), request.maintenanceMode(),
                actor.userId(), now);
        settingsRepository.saveAndFlush(settings);
        String next = "platformName=" + settings.getPlatformName()
                + ", maintenanceMode=" + settings.isMaintenanceMode();
        recordAudit(actor.userId(), actor.username(), actor.role(), "PLATFORM_SETTINGS_UPDATED",
                "PLATFORM_SETTINGS", "1", prev, next, null, "SUCCESS", now);
        return PlatformDtos.SettingsResponse.from(settings);
    }

    @Transactional(readOnly = true)
    public List<PlatformDtos.PlatformAdminResponse> listPlatformAdmins(BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        return accounts.findAllByHospitalIdIsNullOrderByUsernameAsc().stream()
                .map(PlatformDtos.PlatformAdminResponse::from).toList();
    }

    @Transactional
    public PlatformDtos.PlatformAdminResponse createPlatformAdmin(
            PlatformDtos.CreatePlatformAdminRequest request, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        String username = request.username().trim().toLowerCase(Locale.ROOT);
        if (request.password().getBytes(StandardCharsets.UTF_8).length > 72) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Password must not exceed 72 UTF-8 bytes.");
        }
        if (accounts.existsByUsername(username)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Username is already in use.");
        }
        Instant now = Instant.now();
        AuthAccount created = accounts.saveAndFlush(new AuthAccount(
                username, passwordEncoder.encode(request.password()), request.fullName().trim(), "SUPER_ADMIN", null));
        recordAudit(actor.userId(), actor.username(), actor.role(), "PLATFORM_ADMIN_CREATED",
                "AUTH_ACCOUNT", created.getId().toString(), null, "username=" + username + ", role=SUPER_ADMIN",
                null, "SUCCESS", now);
        return PlatformDtos.PlatformAdminResponse.from(created);
    }

    @Transactional
    public PlatformDtos.PlatformAdminResponse deactivatePlatformAdmin(
            Long accountId, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        if (accountId != null && actor.userId() == accountId) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "You cannot deactivate your own account.");
        }
        AuthAccount account = accounts.findByIdForUpdate(accountId)
                .filter(a -> a.getHospitalId() == null)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Platform admin not found"));
        account.deactivate();
        accounts.saveAndFlush(account);
        refreshTokens.revokeAllForAccount(accountId);
        recordAudit(actor.userId(), actor.username(), actor.role(), "PLATFORM_ADMIN_DEACTIVATED",
                "AUTH_ACCOUNT", accountId.toString(), "active=true", "active=false", null, "SUCCESS", Instant.now());
        return PlatformDtos.PlatformAdminResponse.from(account);
    }

    @Transactional
    public void revokePlatformAdminSessions(Long accountId, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        AuthAccount account = accounts.findByIdForUpdate(accountId)
                .filter(a -> a.getHospitalId() == null)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Platform admin not found"));
        account.invalidateTokens();
        accounts.saveAndFlush(account);
        refreshTokens.revokeAllForAccount(accountId);
        recordAudit(actor.userId(), actor.username(), actor.role(), "PLATFORM_ADMIN_SESSIONS_REVOKED",
                "AUTH_ACCOUNT", accountId.toString(), null, "tokens_revoked", null, "SUCCESS", Instant.now());
    }

    @Transactional(readOnly = true)
    public PaginationResponse<PlatformDtos.AuditLogResponse> auditLogs(
            String query, String action, String result, int page, int size,
            BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        PaginationRequest pagination = new PaginationRequest(page, size);
        String q = (query == null || query.isBlank()) ? null : "%" + query.trim().toLowerCase(Locale.ROOT) + "%";
        String act = (action == null || action.isBlank()) ? null : action.trim().toUpperCase(Locale.ROOT);
        String res = (result == null || result.isBlank()) ? null : result.trim().toUpperCase(Locale.ROOT);
        Page<PlatformAuditLog> found = auditLogs.search(act, res, q, PageRequest.of(page, size));
        return PaginationResponse.of(
                found.getContent().stream().map(PlatformDtos.AuditLogResponse::from).toList(),
                pagination,
                found.getTotalElements());
    }

    @Transactional(readOnly = true)
    public PlatformDtos.MonitoringResponse monitoring(BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdmin(actor);
        String dbStatus = "UP";
        try {
            jdbcTemplate.queryForObject("SELECT 1", Integer.class);
        } catch (Exception ex) {
            dbStatus = "DOWN";
        }
        PlatformSettings settings = loadOrCreateSettings();
        return new PlatformDtos.MonitoringResponse(
                "UP".equals(dbStatus) ? "UP" : "DEGRADED",
                dbStatus,
                "UP",
                appVersion,
                settings.isMaintenanceMode(),
                Instant.now());
    }

    public void recordPlatformEvent(BearerTokenFilter.AuthPrincipal actor, String action,
                                    String targetEntity, String targetId, String previousValue,
                                    String newValue, String reason, String result) {
        recordAudit(actor == null ? null : actor.userId(),
                actor == null ? "system" : actor.username(),
                actor == null ? "SYSTEM" : actor.role(),
                action, targetEntity, targetId, previousValue, newValue, reason, result, Instant.now());
    }

    private void recordAudit(Long actorId, String actorUsername, String actorRole, String action,
                             String targetEntity, String targetId, String previousValue,
                             String newValue, String reason, String result, Instant now) {
        auditLogs.save(new PlatformAuditLog(
                UUID.randomUUID(), actorId, actorUsername, actorRole, action,
                targetEntity, targetId, previousValue, newValue, reason, result, now));
    }

    private PlatformSettings loadOrCreateSettings() {
        return settingsRepository.findById(PlatformSettings.SINGLETON_ID)
                .orElseGet(() -> settingsRepository.saveAndFlush(new PlatformSettings(Instant.now())));
    }

    private static HospitalStatus parseStatus(String status) {
        if (status == null || status.isBlank()) return null;
        try {
            return HospitalStatus.valueOf(status.trim().toUpperCase(Locale.ROOT));
        } catch (IllegalArgumentException ex) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Invalid hospital status.");
        }
    }

    private static void requirePlatformAdmin(BearerTokenFilter.AuthPrincipal actor) {
        if (actor == null || !"SUPER_ADMIN".equals(actor.role()) || actor.hospitalId() != null) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Forbidden");
        }
    }
}
