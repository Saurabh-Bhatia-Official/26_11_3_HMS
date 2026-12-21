package com.caresync.backend.hospital.service;

import com.caresync.backend.hospital.dto.HospitalApprovalResponse;
import com.caresync.backend.hospital.dto.HospitalLoginOption;
import com.caresync.backend.hospital.dto.HospitalOnlyRegistrationRequest;
import com.caresync.backend.hospital.dto.HospitalRegistrationRequest;
import com.caresync.backend.hospital.dto.HospitalRegistrationReviewResponse;
import com.caresync.backend.hospital.dto.HospitalRegistrationSubmitted;
import com.caresync.backend.hospital.dto.HospitalStepRegistrationResponse;
import com.caresync.backend.hospital.dto.HospitalProfileResponse;
import com.caresync.backend.hospital.dto.HospitalProfileUpdateRequest;
import com.caresync.backend.hospital.dto.HospitalTimeZoneRequest;
import com.caresync.backend.hospital.dto.PlatformHospitalResponse;
import com.caresync.backend.hospital.dto.SuperAdminProvisionedResponse;
import com.caresync.backend.hospital.dto.SuperAdminSetupRequest;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalRegistration;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRegistrationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.BearerTokenFilter;
import com.caresync.backend.security.SecurityAuditEvent;
import com.caresync.backend.security.SecurityAuditEventRepository;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Instant;
import java.time.DateTimeException;
import java.time.ZoneId;
import java.util.Base64;
import java.util.HexFormat;
import java.util.List;
import java.util.Locale;
import java.util.UUID;

@Service
public class HospitalManagementService {
    private final HospitalRepository hospitals;
    private final HospitalIdGenerator hospitalIds;
    private final HospitalRegistrationRepository registrations;
    private final AuthAccountRepository accounts;
    private final SecurityAuditEventRepository auditEvents;
    private final PasswordEncoder passwordEncoder;
    private final MembershipService memberships;
    private final HospitalMembershipRepository membershipRepository;
    private final TenantContextHolder tenantContext;
    private final java.time.Duration pendingRegistrationTtl;
    private final SecureRandom secureRandom = new SecureRandom();

    public HospitalManagementService(HospitalRepository hospitals,
                                     HospitalRegistrationRepository registrations,
                                     AuthAccountRepository accounts,
                                     SecurityAuditEventRepository auditEvents,
                                     PasswordEncoder passwordEncoder,
                                     HospitalIdGenerator hospitalIds,
                                     MembershipService memberships,
                                     HospitalMembershipRepository membershipRepository,
                                     TenantContextHolder tenantContext,
                                     @Value("${caresync.hospital.registration.pending-ttl:PT168H}")
                                     java.time.Duration pendingRegistrationTtl) {
        this.hospitals = hospitals;
        this.registrations = registrations;
        this.accounts = accounts;
        this.auditEvents = auditEvents;
        this.passwordEncoder = passwordEncoder;
        this.hospitalIds = hospitalIds;
        this.memberships = memberships;
        this.membershipRepository = membershipRepository;
        this.tenantContext = tenantContext;
        if (pendingRegistrationTtl.isZero() || pendingRegistrationTtl.isNegative()) {
            throw new IllegalArgumentException("Pending registration TTL must be positive");
        }
        this.pendingRegistrationTtl = pendingRegistrationTtl;
    }

    @Transactional
    public HospitalRegistrationSubmitted submit(HospitalRegistrationRequest request) {
        String username = request.adminUsername().trim().toLowerCase(java.util.Locale.ROOT);
        if (accounts.existsByUsername(username)
                || registrations.existsByAdminUsernameIgnoreCaseAndStatus(username, HospitalStatus.PENDING)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        Instant now = Instant.now();
        Hospital hospital = new Hospital(UUID.randomUUID(), request.name().trim(), request.code().trim().toUpperCase(Locale.ROOT),
                request.type().trim(), request.address(), request.phone(), request.email(), request.taxId(), now);
        hospitals.save(hospital);

        HospitalRegistration registration = new HospitalRegistration(UUID.randomUUID(), hospital, username,
                request.adminFullName().trim(), passwordEncoder.encode(request.adminPassword()), now);
        try {
            registrations.saveAndFlush(registration);
        } catch (org.springframework.dao.DataIntegrityViolationException duplicatePendingUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        // Temporary development workflow: provision the hospital administrator immediately.
        // The hospital, account, membership and registration transition share this transaction.
        long hospitalId = nextUniqueHospitalId();
        hospital.approve(hospitalId);
        hospitals.saveAndFlush(hospital);
        AuthAccount hospitalAdmin;
        try {
            hospitalAdmin = accounts.saveAndFlush(new AuthAccount(username,
                    registration.getAdminPasswordHash(), registration.getAdminFullName(),
                    "HOSPITAL_SUPER_ADMIN", hospitalId));
        } catch (org.springframework.dao.DataIntegrityViolationException duplicateAccountUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }
        memberships.provisionHospitalSuperAdmin(hospitalAdmin, hospital, hospitalAdmin.getId());
        Instant provisionedAt = Instant.now();
        registration.completeSelfRegistration(provisionedAt);
        registrations.save(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_SELF_REGISTERED", hospitalAdmin.getId(), provisionedAt));
        return new HospitalRegistrationSubmitted(registration.getId(), registration.getStatus().name(),
                now, Long.toString(hospitalId), hospital.getName(), username);
    }

    /** Step 1: Registers a new hospital, generates a unique backend 12-digit ID, and returns a one-time setup token. */
    @Transactional
    public HospitalStepRegistrationResponse submitHospitalOnly(HospitalOnlyRegistrationRequest request) {
        final String selectedTimeZone = request.timeZone();
        try {
            ZoneId.of(selectedTimeZone);
        } catch (DateTimeException invalidZone) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid IANA time zone is required");
        }
        if (!"UTC".equals(selectedTimeZone) && !ZoneId.getAvailableZoneIds().contains(selectedTimeZone)) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid IANA time zone is required");
        }
        Instant now = Instant.now();
        Hospital hospital = new Hospital(UUID.randomUUID(), request.name().trim(),
                request.code().trim().toUpperCase(Locale.ROOT),
                request.type().trim(), request.address(), request.phone(), request.email(), request.taxId(), now);
        hospital.configureTimeZone(selectedTimeZone);
        long hospitalId = nextUniqueHospitalId();
        hospital.approve(hospitalId);
        hospitals.saveAndFlush(hospital);

        byte[] tokenBytes = new byte[32];
        secureRandom.nextBytes(tokenBytes);
        String setupToken = Base64.getUrlEncoder().withoutPadding().encodeToString(tokenBytes);

        HospitalRegistration registration = HospitalRegistration.awaitingInitialSuperAdmin(
                UUID.randomUUID(), hospital, sha256Hex(setupToken), now);
        registrations.saveAndFlush(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_REGISTERED", null, now));
        return new HospitalStepRegistrationResponse(
                registration.getId(),
                hospital.getStatus().name(),
                now,
                Long.toString(hospitalId),
                hospital.getName(),
                hospital.getTimeZone(),
                setupToken);
    }

    /** Step 2: Provisions the sole initial Hospital Super Admin for a newly registered hospital. */
    @Transactional
    public SuperAdminProvisionedResponse provisionInitialSuperAdmin(String hospitalIdParam,
                                                                    SuperAdminSetupRequest request) {
        if (hospitalIdParam == null || !hospitalIdParam.matches("[0-9]{12}")) {
            throw new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found");
        }
        long hospitalId = Long.parseLong(hospitalIdParam);
        Hospital hospital = hospitals.findByHospitalIdAndStatus(hospitalId, HospitalStatus.APPROVED)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found"));

        HospitalRegistration registration = registrations.findByHospitalIdForUpdate(hospital.getId())
                .orElseThrow(() -> new HospitalApiException(HttpStatus.CONFLICT,
                        "Hospital is not eligible for initial administrator setup"));
        if (registration.getStatus() != HospitalStatus.PENDING || registration.getSetupTokenHash() == null) {
            throw new HospitalApiException(HttpStatus.CONFLICT,
                    "Initial Super Admin has already been created for this hospital");
        }
        if (!registration.getSubmittedAt().isAfter(Instant.now().minus(pendingRegistrationTtl))) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Hospital setup window has expired");
        }
        if (!constantTimeEquals(sha256Hex(request.setupToken()), registration.getSetupTokenHash())) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Invalid hospital setup token");
        }
        if (membershipRepository.existsByHospital_IdAndRole(hospital.getId(), MembershipRole.HOSPITAL_SUPER_ADMIN)) {
            throw new HospitalApiException(HttpStatus.CONFLICT,
                    "Initial Super Admin has already been created for this hospital");
        }

        if (request.adminPassword().getBytes(StandardCharsets.UTF_8).length > 72) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                    "Hospital Super Admin password must not exceed 72 UTF-8 bytes");
        }
        String username = request.adminUsername().trim().toLowerCase(Locale.ROOT);
        if (accounts.existsByUsername(username)
                || registrations.existsByAdminUsernameIgnoreCaseAndStatus(username, HospitalStatus.PENDING)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        // Validate all starter role accounts upfront before paying BCrypt cost.
        java.util.Set<MembershipRole> allowedInitialRoles = java.util.Set.of(
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.DOCTOR,
                MembershipRole.NURSE, MembershipRole.STAFF);
        java.util.Set<String> requestedUsernames = new java.util.HashSet<>();
        java.util.Set<MembershipRole> createdRoles = new java.util.HashSet<>();
        java.util.List<SuperAdminSetupRequest.InitialRoleAccount> validatedRoleAccounts = new java.util.ArrayList<>();
        requestedUsernames.add(username);
        for (SuperAdminSetupRequest.InitialRoleAccount roleAccount : request.roleAccounts()) {
            if (roleAccount == null || !allowedInitialRoles.contains(roleAccount.role())
                    || !createdRoles.add(roleAccount.role())) {
                throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                        "Exactly one Hospital Admin, Doctor, Nurse, and Staff starter account is required");
            }
            String roleUsername = roleAccount.username().trim().toLowerCase(Locale.ROOT);
            if (roleAccount.password().getBytes(StandardCharsets.UTF_8).length > 72) {
                throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                        "Role-account passwords must not exceed 72 UTF-8 bytes");
            }
            if (!requestedUsernames.add(roleUsername) || accounts.existsByUsername(roleUsername)
                    || registrations.existsByAdminUsernameIgnoreCaseAndStatus(roleUsername, HospitalStatus.PENDING)) {
                throw new HospitalApiException(HttpStatus.CONFLICT,
                        "The requested role-account username is unavailable: " + roleUsername);
            }
            validatedRoleAccounts.add(roleAccount);
        }
        if (!createdRoles.equals(allowedInitialRoles)) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                    "Exactly one Hospital Admin, Doctor, Nurse, and Staff starter account is required");
        }

        // Hash all 5 passwords in parallel across CPU cores while preserving exact BCrypt(12) cost.
        java.util.concurrent.CompletableFuture<String> adminHashFuture =
                java.util.concurrent.CompletableFuture.supplyAsync(
                        () -> passwordEncoder.encode(request.adminPassword()));
        java.util.Map<MembershipRole, java.util.concurrent.CompletableFuture<String>> roleHashFutures =
                new java.util.EnumMap<>(MembershipRole.class);
        for (SuperAdminSetupRequest.InitialRoleAccount roleAccount : validatedRoleAccounts) {
            final String rawRolePassword = roleAccount.password();
            roleHashFutures.put(roleAccount.role(),
                    java.util.concurrent.CompletableFuture.supplyAsync(
                            () -> passwordEncoder.encode(rawRolePassword)));
        }
        final String adminPasswordHash = adminHashFuture.join();
        java.util.Map<MembershipRole, String> rolePasswordHashes = new java.util.EnumMap<>(MembershipRole.class);
        for (var entry : roleHashFutures.entrySet()) {
            rolePasswordHashes.put(entry.getKey(), entry.getValue().join());
        }

        AuthAccount hospitalAdmin;
        try {
            hospitalAdmin = accounts.saveAndFlush(new AuthAccount(
                    username,
                    adminPasswordHash,
                    request.adminFullName().trim(),
                    "HOSPITAL_SUPER_ADMIN",
                    hospitalId));
        } catch (org.springframework.dao.DataIntegrityViolationException duplicateAccountUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        memberships.provisionHospitalSuperAdmin(hospitalAdmin, hospital, hospitalAdmin.getId());

        // Provision the validated starter hospital roles in the same transaction using pre-computed hashes.
        for (SuperAdminSetupRequest.InitialRoleAccount roleAccount : validatedRoleAccounts) {
            String roleUsername = roleAccount.username().trim().toLowerCase(Locale.ROOT);
            try {
                memberships.provisionAccountWithEncodedPassword(
                        hospitalAdmin.getId(),
                        roleUsername,
                        rolePasswordHashes.get(roleAccount.role()),
                        roleAccount.role().name().replace('_', ' '),
                        roleAccount.role());
            } catch (org.springframework.dao.DataIntegrityViolationException duplicateAccountUsername) {
                throw new HospitalApiException(HttpStatus.CONFLICT,
                        "The requested role-account username is unavailable: " + roleUsername);
            }
        }
        Instant now = Instant.now();
        registration.completeInitialSuperAdminSetup(username, request.adminFullName().trim(), now);
        registrations.save(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_SUPER_ADMIN_CREATED", hospitalAdmin.getId(), now));
        return new SuperAdminProvisionedResponse(
                registration.getId(),
                registration.getStatus().name(),
                Long.toString(hospitalId),
                hospital.getName(),
                username);
    }

    @Transactional(readOnly = true)
    public List<HospitalRegistrationReviewResponse> pendingRegistrations(BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdministrator(actor);
        Instant pendingCutoff = Instant.now().minus(pendingRegistrationTtl);
        return registrations.findAllByStatusAndSubmittedAtAfterOrderBySubmittedAtAsc(
                        HospitalStatus.PENDING, pendingCutoff).stream()
                .filter(registration -> registration.getAdminPasswordHash() != null)
                .map(this::toReviewResponse).toList();
    }

    @Transactional
    public HospitalApprovalResponse approve(UUID registrationId, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdministrator(actor);
        HospitalRegistration registration = registrations.findByIdForUpdate(registrationId)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Registration not found"));
        if (registration.getStatus() != HospitalStatus.PENDING || registration.getAdminPasswordHash() == null) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Registration is no longer pending");
        }
        if (!registration.getSubmittedAt().isAfter(Instant.now().minus(pendingRegistrationTtl))) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Registration has expired");
        }
        if (accounts.existsByUsername(registration.getAdminUsername())) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        Hospital hospital = registration.getHospital();
        long hospitalId = (hospital.getHospitalId() != null && isTwelveDigitHospitalId(hospital.getHospitalId()))
                ? hospital.getHospitalId()
                : nextUniqueHospitalId();
        if (hospital.getHospitalId() == null) {
            hospital.approve(hospitalId);
        } else if (hospital.getStatus() == HospitalStatus.PENDING) {
            hospital.approve(hospitalId);
        }
        hospitals.saveAndFlush(hospital);
        AuthAccount hospitalAdmin = accounts.saveAndFlush(new AuthAccount(registration.getAdminUsername(),
                registration.getAdminPasswordHash(), registration.getAdminFullName(), "HOSPITAL_SUPER_ADMIN", hospitalId));
        memberships.provisionHospitalSuperAdmin(hospitalAdmin, hospital, actor.userId());
        registration.approve(actor.userId(), Instant.now());
        registrations.save(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_APPROVED", actor.userId(), Instant.now()));
        return new HospitalApprovalResponse(hospital.getId(), Long.toString(hospitalId), hospital.getName(), hospital.getStatus().name());
    }

    @Transactional
    public void reject(UUID registrationId, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdministrator(actor);
        HospitalRegistration registration = registrations.findByIdForUpdate(registrationId)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Registration not found"));
        if (registration.getStatus() != HospitalStatus.PENDING) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Registration is no longer pending");
        }
        registration.getHospital().reject();
        registration.reject(actor.userId(), Instant.now());
        hospitals.save(registration.getHospital());
        registrations.save(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_REJECTED", actor.userId(), Instant.now()));
    }

    @Transactional
    public int expirePendingRegistrations(Instant now) {
        Instant cutoff = now.minus(pendingRegistrationTtl);
        List<HospitalRegistration> expired = registrations.lockExpiredRegistrations(HospitalStatus.PENDING, cutoff);
        for (HospitalRegistration registration : expired) {
            registration.expire(now);
            hospitals.save(registration.getHospital());
            registrations.save(registration);
            auditEvents.save(new SecurityAuditEvent("HOSPITAL_REGISTRATION_EXPIRED", null, now));
        }
        return expired.size();
    }

    @Transactional(readOnly = true)
    public List<HospitalLoginOption> approvedHospitals() {
        return hospitals.findAllByStatusOrderByNameAsc(HospitalStatus.APPROVED).stream()
                .map(hospital -> new HospitalLoginOption(Long.toString(hospital.getHospitalId()),
                        hospital.getName(), hospital.getType())).toList();
    }

    @Transactional(readOnly = true)
    public PaginationResponse<PlatformHospitalResponse> platformHospitals(String status, int page, int size,
                                                                           BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdministrator(actor);
        PaginationRequest pagination = new PaginationRequest(page, size);
        if (page < 0 || size < 1 || size > PaginationRequest.MAX_PAGE_SIZE) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Invalid pagination request");
        }
        HospitalStatus statusFilter = parseHospitalStatus(status);
        PageRequest pageable = PageRequest.of(page, size);
        Page<Hospital> result = statusFilter == null
                ? hospitals.findAllByOrderByNameAscIdAsc(pageable)
                : hospitals.findAllByStatusOrderByNameAscIdAsc(statusFilter, pageable);
        return PaginationResponse.of(result.getContent().stream().map(PlatformHospitalResponse::from).toList(),
                pagination, result.getTotalElements());
    }

    @Transactional(readOnly = true)
    public PlatformHospitalResponse platformHospital(UUID hospitalUuid, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdministrator(actor);
        Hospital hospital = hospitals.findById(hospitalUuid)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found"));
        return PlatformHospitalResponse.from(hospital);
    }

    private HospitalStatus parseHospitalStatus(String status) {
        if (status == null || status.isBlank()) return null;
        try {
            return HospitalStatus.valueOf(status.trim().toUpperCase(Locale.ROOT));
        } catch (IllegalArgumentException invalidStatus) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Invalid hospital status");
        }
    }

    @Transactional(readOnly = true)
    public HospitalLoginOption findApprovedHospital(long hospitalId) {
        if (!isTwelveDigitHospitalId(hospitalId)) {
            throw new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found");
        }
        Hospital hospital = hospitals.findByHospitalIdAndStatus(hospitalId, HospitalStatus.APPROVED)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found"));
        return new HospitalLoginOption(Long.toString(hospitalId), hospital.getName(), hospital.getType());
    }

    @Transactional(readOnly = true)
    public HospitalProfileResponse currentHospital(BearerTokenFilter.AuthPrincipal actor) {
        TenantContext verifiedTenant = requireCurrentHospital(actor);
        Hospital hospital = hospitalForTenant(verifiedTenant, false);
        return toProfileResponse(hospital);
    }

    @Transactional
    public HospitalProfileResponse updateCurrentHospitalProfile(HospitalProfileUpdateRequest request,
                                                                  BearerTokenFilter.AuthPrincipal actor) {
        TenantContext verifiedTenant = requireHospitalAdministrator(actor);
        if (request.name() == null && request.address() == null && request.phone() == null && request.email() == null) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "At least one profile field is required");
        }
        if (request.name() != null && request.name().isBlank()) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Hospital name must not be blank");
        }
        Hospital hospital = hospitalForTenant(verifiedTenant, true);
        hospital.updateProfile(request.name(), request.address(), request.phone(), request.email());
        hospitals.save(hospital);
        return toProfileResponse(hospital);
    }

    @Transactional
    public HospitalProfileResponse configureCurrentHospitalTimeZone(HospitalTimeZoneRequest request,
                                                                      BearerTokenFilter.AuthPrincipal actor) {
        TenantContext verifiedTenant = requireHospitalAdministrator(actor);
        String zone = request.timeZone();
        try {
            ZoneId.of(zone);
        } catch (DateTimeException invalidZone) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid IANA time zone is required");
        }
        if (!"UTC".equals(zone) && !ZoneId.getAvailableZoneIds().contains(zone)) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid IANA time zone is required");
        }
        Hospital hospital = hospitalForTenant(verifiedTenant, true);
        hospital.configureTimeZone(zone);
        hospitals.save(hospital);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_TIMEZONE_UPDATED", verifiedTenant.accountId(), Instant.now()));
        return toProfileResponse(hospital);
    }

    private TenantContext requireHospitalAdministrator(BearerTokenFilter.AuthPrincipal actor) {
        TenantContext verifiedTenant = requireCurrentHospital(actor);
        if ((verifiedTenant.membershipRole() != MembershipRole.HOSPITAL_SUPER_ADMIN
                    && verifiedTenant.membershipRole() != MembershipRole.HOSPITAL_ADMIN
                    && verifiedTenant.membershipRole() != MembershipRole.ADMIN)) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Hospital administrator membership required");
        }
        return verifiedTenant;
    }

    private TenantContext requireCurrentHospital(BearerTokenFilter.AuthPrincipal actor) {
        if (actor == null || actor.hospitalId() == null || "SUPER_ADMIN".equals(actor.role())) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Forbidden");
        }
        TenantContext verifiedTenant = tenantContext.get();
        if (verifiedTenant == null
                || !verifiedTenant.matches(actor.userId(), actor.hospitalId(), actor.role())) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Hospital access is unavailable");
        }
        return verifiedTenant;
    }

    private Hospital hospitalForTenant(TenantContext tenant, boolean lockForUpdate) {
        java.util.Optional<Hospital> result = lockForUpdate
                ? hospitals.findByIdForUpdate(tenant.hospitalUuid())
                : hospitals.findById(tenant.hospitalUuid());
        Hospital hospital = result.filter(value -> value.getStatus() == HospitalStatus.APPROVED
                        && value.getHospitalId() != null && value.getHospitalId() == tenant.hospitalId())
                .orElseThrow(() -> new HospitalApiException(HttpStatus.FORBIDDEN, "Hospital access is unavailable"));
        return hospital;
    }

    private HospitalProfileResponse toProfileResponse(Hospital hospital) {
        return new HospitalProfileResponse(Long.toString(hospital.getHospitalId()), hospital.getName(),
                hospital.getCode(), hospital.getType(), hospital.getAddress(), hospital.getPhone(), hospital.getEmail(),
                hospital.getTimeZone(), hospital.getId(), hospital.getStatus().name());
    }

    private static String sha256Hex(String raw) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(raw.getBytes(StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(digest);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    private static boolean constantTimeEquals(String a, String b) {
        return MessageDigest.isEqual(a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
    }

    private long nextUniqueHospitalId() {
        for (int attempt = 0; attempt < 32; attempt++) {
            final long candidate;
            try {
                candidate = hospitalIds.nextCandidate();
            } catch (org.springframework.dao.DataAccessException allocationFailure) {
                throw new HospitalApiException(HttpStatus.SERVICE_UNAVAILABLE,
                        "Hospital ID allocation is temporarily unavailable");
            }
            if (candidate > 999_999_999_999L) {
                throw new HospitalApiException(HttpStatus.SERVICE_UNAVAILABLE,
                        "Hospital ID allocation is temporarily unavailable");
            }
            if (isTwelveDigitHospitalId(candidate) && !hospitals.existsByHospitalId(candidate)) return candidate;
        }
        throw new HospitalApiException(HttpStatus.SERVICE_UNAVAILABLE, "Hospital ID allocation is temporarily unavailable");
    }

    private static boolean isTwelveDigitHospitalId(long id) {
        return id >= 100_000_000_000L && id <= 999_999_999_999L;
    }

    private HospitalRegistrationReviewResponse toReviewResponse(HospitalRegistration registration) {
        Hospital hospital = registration.getHospital();
        return new HospitalRegistrationReviewResponse(registration.getId(), registration.getStatus().name(), hospital.getName(),
                hospital.getCode(), hospital.getType(), hospital.getAddress(), hospital.getPhone(), hospital.getEmail(),
                hospital.getTaxId(), registration.getAdminUsername(), registration.getAdminFullName(), registration.getSubmittedAt());
    }

    private static void requirePlatformAdministrator(BearerTokenFilter.AuthPrincipal actor) {
        if (actor == null || !"SUPER_ADMIN".equals(actor.role()) || actor.hospitalId() != null) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Forbidden");
        }
    }
}
