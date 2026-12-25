package com.caresync.backend.hospital.service;

import com.caresync.backend.hospital.dto.CompleteHospitalRegistrationRequest;
import com.caresync.backend.hospital.dto.CompleteHospitalRegistrationResponse;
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
import com.caresync.backend.hospital.dto.OrganizationCreateRequest;
import com.caresync.backend.hospital.dto.OrganizationResponse;
import com.caresync.backend.hospital.dto.PlatformHospitalResponse;
import com.caresync.backend.hospital.dto.SuperAdminProvisionedResponse;
import com.caresync.backend.hospital.dto.SuperAdminSetupRequest;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalOrganization;
import com.caresync.backend.hospital.entity.HospitalRegistration;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalOrganizationRepository;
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
    private final HospitalOrganizationRepository organizations;
    private final HospitalIdGenerator hospitalIds;
    private final HospitalRegistrationRepository registrations;
    private final AuthAccountRepository accounts;
    private final SecurityAuditEventRepository auditEvents;
    private final PasswordEncoder passwordEncoder;
    private final MembershipService memberships;
    private final HospitalMembershipRepository membershipRepository;
    private final TenantContextHolder tenantContext;
    private static final String ORG_EXISTS_CODE = "ORGANIZATION_ALREADY_EXISTS";
    private static final String ORG_EXISTS_MESSAGE =
            "An organization with this name is already registered. Please select the existing organization.";
    private static final String HOSPITAL_EXISTS_CODE = "HOSPITAL_ALREADY_EXISTS";
    private static final String HOSPITAL_EXISTS_MESSAGE =
            "This hospital is already registered with CareSync. Please verify the existing hospital details or contact your organization administrator.";
    private static final String BRANCH_CODE_EXISTS_CODE = "BRANCH_CODE_ALREADY_EXISTS";

    private static final Object[] ORG_NAME_LOCKS = new Object[64];
    static {
        for (int i = 0; i < ORG_NAME_LOCKS.length; i++) {
            ORG_NAME_LOCKS[i] = new Object();
        }
    }

    private final java.time.Duration pendingRegistrationTtl;
    private final SecureRandom secureRandom = new SecureRandom();

    public HospitalManagementService(HospitalRepository hospitals,
                                     HospitalOrganizationRepository organizations,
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
        this.organizations = organizations;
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
    public OrganizationResponse createOrganization(OrganizationCreateRequest request,
                                                   BearerTokenFilter.AuthPrincipal actor) {
        requireOrganizationCreator(actor);
        Instant now = Instant.now();
        HospitalOrganization organization = createUniqueOrganization(request.organizationName(), now);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_ORGANIZATION_CREATED", actor.userId(), now));
        return OrganizationResponse.from(organization);
    }

    @Transactional(readOnly = true)
    public List<OrganizationResponse> listOrganizations() {
        return organizations.findAllByOrderByOrganizationNameAscIdAsc().stream()
                .map(OrganizationResponse::from)
                .toList();
    }

    @Transactional(readOnly = true)
    public OrganizationResponse getOrganization(UUID organizationId) {
        HospitalOrganization organization = organizations.findById(organizationId)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Organization not found"));
        return OrganizationResponse.from(organization);
    }

    @Transactional
    public HospitalRegistrationSubmitted submit(HospitalRegistrationRequest request) {
        String username = request.adminUsername().trim().toLowerCase(java.util.Locale.ROOT);
        if (accounts.existsByUsername(username)
                || registrations.existsByAdminUsernameIgnoreCaseAndStatus(username, HospitalStatus.PENDING)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        Instant now = Instant.now();
        String branchCode = normalizeBranchCode(request.code());
        HospitalOrganization organization = resolveOrCreateOrganization(
                request.organizationId(), request.organizationName(), request.name(), now);
        ensureBranchCodeAvailable(organization.getId(), branchCode);
        ensureHospitalNotDuplicate(organization.getId(), request.name(), request.email(), request.phone());
        Hospital hospital = new Hospital(UUID.randomUUID(), organization.getId(), request.name().trim(), branchCode,
                request.type().trim(), request.address(), request.phone(), request.email(), request.taxId(), now);
        long hospitalId = nextUniqueHospitalId();
        hospital.assignPendingHospitalId(hospitalId);
        saveHospitalOrThrowDuplicateCode(hospital, organization.getId(), branchCode);

        HospitalRegistration registration = new HospitalRegistration(UUID.randomUUID(), hospital, username,
                request.adminFullName().trim(), passwordEncoder.encode(request.adminPassword()), now);
        try {
            registrations.saveAndFlush(registration);
        } catch (org.springframework.dao.DataIntegrityViolationException duplicatePendingUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        // Mandatory Platform Super Admin approval workflow: keep hospital and registration PENDING.
        // Do NOT create AuthAccount, memberships, or operational access until explicitly approved.
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_REGISTRATION_SUBMITTED", null, now));
        return new HospitalRegistrationSubmitted(registration.getId(), registration.getStatus().name(),
                now, Long.toString(hospitalId), hospital.getName(), username,
                organization.getId(), organization.getOrganizationName());
    }

    /**
     * BUG-009: Single atomic hospital registration & provisioning workflow.
     * Validates all organization, hospital, branch code, duplicate identity,
     * Hospital Super Admin, and starter role-account constraints BEFORE creating
     * any permanent UUID, Hospital ID, organization, hospital, user, or membership.
     */
    @Transactional
    public CompleteHospitalRegistrationResponse registerComplete(CompleteHospitalRegistrationRequest request) {
        final String selectedTimeZone = request.timeZone();
        try {
            ZoneId.of(selectedTimeZone);
        } catch (DateTimeException invalidZone) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid IANA time zone is required");
        }
        if (!"UTC".equals(selectedTimeZone) && !ZoneId.getAvailableZoneIds().contains(selectedTimeZone)) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A valid IANA time zone is required");
        }

        if (request.adminPassword().getBytes(StandardCharsets.UTF_8).length > 72) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                    "Hospital Super Admin password must not exceed 72 UTF-8 bytes");
        }
        String adminUsername = request.adminUsername().trim().toLowerCase(Locale.ROOT);
        if (accounts.existsByUsername(adminUsername)
                || registrations.existsByAdminUsernameIgnoreCaseAndStatus(adminUsername, HospitalStatus.PENDING)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        java.util.Set<MembershipRole> allowedInitialRoles = java.util.Set.of(
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.DOCTOR,
                MembershipRole.NURSE, MembershipRole.STAFF);
        java.util.Set<String> requestedUsernames = new java.util.HashSet<>();
        java.util.Set<MembershipRole> createdRoles = new java.util.HashSet<>();
        java.util.List<SuperAdminSetupRequest.InitialRoleAccount> validatedRoleAccounts = new java.util.ArrayList<>();
        requestedUsernames.add(adminUsername);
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

        // Validate organization, branch code, and duplicate hospital BEFORE allocating any permanent ID.
        String branchCode = normalizeBranchCode(request.code());
        boolean hasOrgName = request.organizationName() != null && !request.organizationName().isBlank();
        if (request.organizationId() != null && hasOrgName) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                    "Provide either organizationId or organizationName, not both");
        }
        HospitalOrganization existingOrganization = null;
        if (request.organizationId() != null) {
            existingOrganization = organizations.findByIdForUpdate(request.organizationId())
                    .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Organization not found"));
            ensureBranchCodeAvailable(existingOrganization.getId(), branchCode);
            ensureHospitalNotDuplicate(existingOrganization.getId(), request.name(), request.email(), request.phone());
        } else {
            String orgName = hasOrgName ? request.organizationName().trim() : request.name().trim();
            String normalizedOrgName = orgName.toUpperCase(Locale.ROOT);
            if (normalizedOrgName.isEmpty()) {
                throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Organization name is required");
            }
            if (organizations.existsByNormalizedName(normalizedOrgName)) {
                throw new HospitalApiException(HttpStatus.CONFLICT, ORG_EXISTS_MESSAGE, ORG_EXISTS_CODE);
            }
            String normalizedEmail = (request.email() == null || request.email().isBlank())
                    ? null : request.email().trim().toUpperCase(Locale.ROOT);
            String normalizedPhone = (request.phone() == null || request.phone().isBlank())
                    ? null : request.phone().trim();
            if (normalizedEmail != null && normalizedPhone != null
                    && hospitals.existsByNormalizedEmailAndPhone(normalizedEmail, normalizedPhone)) {
                throw new HospitalApiException(HttpStatus.CONFLICT, HOSPITAL_EXISTS_MESSAGE, HOSPITAL_EXISTS_CODE);
            }
        }

        // Hash all 5 passwords in parallel before persisting any permanent identities.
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

        // All validations passed — now allocate and persist permanent identities atomically.
        Instant now = Instant.now();
        HospitalOrganization organization = existingOrganization != null
                ? existingOrganization
                : createUniqueOrganization(
                        hasOrgName ? request.organizationName() : request.name(), now);

        ensureBranchCodeAvailable(organization.getId(), branchCode);
        ensureHospitalNotDuplicate(organization.getId(), request.name(), request.email(), request.phone());

        Hospital hospital = new Hospital(UUID.randomUUID(), organization.getId(), request.name().trim(),
                branchCode, request.type().trim(), request.address(), request.phone(), request.email(),
                request.taxId(), now);
        hospital.configureTimeZone(selectedTimeZone);
        long hospitalId = nextUniqueHospitalId();
        hospital.assignPendingHospitalId(hospitalId);
        saveHospitalOrThrowDuplicateCode(hospital, organization.getId(), branchCode);

        HospitalRegistration registration = new HospitalRegistration(UUID.randomUUID(), hospital, adminUsername,
                request.adminFullName().trim(), adminPasswordHash, now);
        registration.setPendingRoleAccountsJson(serializePendingRoleAccounts(validatedRoleAccounts, rolePasswordHashes));
        try {
            registrations.saveAndFlush(registration);
        } catch (org.springframework.dao.DataIntegrityViolationException duplicatePendingUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }

        // Mandatory Platform Super Admin approval workflow:
        // Hospital & registration remain PENDING. Accounts & memberships are created only upon approval.
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_REGISTRATION_SUBMITTED", null, now));
        return new CompleteHospitalRegistrationResponse(
                registration.getId(),
                hospital.getStatus().name(),
                now,
                hospital.getId(),
                Long.toString(hospitalId),
                hospital.getName(),
                hospital.getTimeZone(),
                organization.getId(),
                organization.getOrganizationName(),
                adminUsername);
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
        String branchCode = normalizeBranchCode(request.code());
        HospitalOrganization organization = resolveOrCreateOrganization(
                request.organizationId(), request.organizationName(), request.name(), now);
        ensureBranchCodeAvailable(organization.getId(), branchCode);
        ensureHospitalNotDuplicate(organization.getId(), request.name(), request.email(), request.phone());
        Hospital hospital = new Hospital(UUID.randomUUID(), organization.getId(), request.name().trim(),
                branchCode,
                request.type().trim(), request.address(), request.phone(), request.email(), request.taxId(), now);
        hospital.configureTimeZone(selectedTimeZone);
        long hospitalId = nextUniqueHospitalId();
        hospital.assignPendingHospitalId(hospitalId);
        saveHospitalOrThrowDuplicateCode(hospital, organization.getId(), branchCode);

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
                setupToken,
                organization.getId(),
                organization.getOrganizationName());
    }

    /** Step 2: Provisions the sole initial Hospital Super Admin for a newly registered hospital. */
    @Transactional
    public SuperAdminProvisionedResponse provisionInitialSuperAdmin(String hospitalIdParam,
                                                                    SuperAdminSetupRequest request) {
        if (hospitalIdParam == null || !hospitalIdParam.matches("[0-9]{12}")) {
            throw new HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found");
        }
        long hospitalId = Long.parseLong(hospitalIdParam);
        Hospital hospital = hospitals.findByHospitalId(hospitalId)
                .filter(h -> h.getStatus() == HospitalStatus.PENDING || h.getStatus().isOperational())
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

        // Store BCrypt-hashed credentials while keeping the hospital and registration PENDING
        // until a Platform Super Admin explicitly approves the request.
        String pendingRolesJson = serializePendingRoleAccounts(validatedRoleAccounts, rolePasswordHashes);
        registration.recordPendingInitialSuperAdminSetup(
                username, request.adminFullName().trim(), adminPasswordHash, pendingRolesJson);
        try {
            registrations.saveAndFlush(registration);
        } catch (org.springframework.dao.DataIntegrityViolationException duplicatePendingUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }
        Instant now = Instant.now();
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_REGISTRATION_SUBMITTED", null, now));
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
        if (registration.getStatus() == HospitalStatus.APPROVED) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Registration is already approved");
        }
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
        if (hospital.getStatus() == HospitalStatus.PENDING || hospital.getStatus() == HospitalStatus.UNDER_REVIEW
                || hospital.getHospitalId() == null) {
            hospital.approve(hospitalId);
        }
        hospitals.saveAndFlush(hospital);
        AuthAccount hospitalAdmin;
        try {
            hospitalAdmin = accounts.saveAndFlush(new AuthAccount(registration.getAdminUsername(),
                    registration.getAdminPasswordHash(), registration.getAdminFullName(),
                    "HOSPITAL_SUPER_ADMIN", hospitalId));
        } catch (org.springframework.dao.DataIntegrityViolationException duplicateAccountUsername) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "The requested administrator username is unavailable");
        }
        memberships.provisionHospitalSuperAdmin(hospitalAdmin, hospital, actor.userId());

        // Provision any deferred starter role accounts stored as BCrypt hashes during registration.
        List<PendingRoleAccount> deferredRoles = deserializePendingRoleAccounts(
                registration.getPendingRoleAccountsJson());
        for (PendingRoleAccount roleAccount : deferredRoles) {
            if (accounts.existsByUsername(roleAccount.username())) {
                throw new HospitalApiException(HttpStatus.CONFLICT,
                        "The requested role-account username is unavailable: " + roleAccount.username());
            }
            try {
                memberships.provisionAccountWithEncodedPassword(
                        hospitalAdmin.getId(),
                        roleAccount.username(),
                        roleAccount.passwordHash(),
                        roleAccount.role().name().replace('_', ' '),
                        roleAccount.role());
            } catch (org.springframework.dao.DataIntegrityViolationException duplicateAccountUsername) {
                throw new HospitalApiException(HttpStatus.CONFLICT,
                        "The requested role-account username is unavailable: " + roleAccount.username());
            }
        }

        Instant now = Instant.now();
        registration.approve(actor.userId(), now);
        registrations.save(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_APPROVED", actor.userId(), now));
        return new HospitalApprovalResponse(hospital.getId(), Long.toString(hospitalId), hospital.getName(), hospital.getStatus().name());
    }

    @Transactional
    public void reject(UUID registrationId, BearerTokenFilter.AuthPrincipal actor) {
        reject(registrationId, null, actor);
    }

    @Transactional
    public void reject(UUID registrationId, String reason, BearerTokenFilter.AuthPrincipal actor) {
        requirePlatformAdministrator(actor);
        String trimmedReason = reason == null ? null : reason.trim();
        if (trimmedReason == null || trimmedReason.isEmpty()) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "A rejection reason is required.");
        }
        HospitalRegistration registration = registrations.findByIdForUpdate(registrationId)
                .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Registration not found"));
        if (registration.getStatus() != HospitalStatus.PENDING) {
            throw new HospitalApiException(HttpStatus.CONFLICT, "Registration is no longer pending");
        }
        Instant now = Instant.now();
        registration.getHospital().transitionPlatformStatus(HospitalStatus.REJECTED, trimmedReason, now);
        registration.reject(actor.userId(), trimmedReason, now);
        hospitals.save(registration.getHospital());
        registrations.save(registration);
        auditEvents.save(new SecurityAuditEvent("HOSPITAL_REJECTED", actor.userId(), now));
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
        return hospitals.findAll().stream()
                .filter(hospital -> hospital.getStatus().isOperational() && hospital.getHospitalId() != null)
                .sorted(java.util.Comparator.comparing(Hospital::getName, String.CASE_INSENSITIVE_ORDER))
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
        Hospital hospital = hospitals.findByHospitalId(hospitalId)
                .filter(h -> h.getStatus().isOperational())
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
        Hospital hospital = result.filter(value -> value.getStatus().isOperational()
                        && value.getHospitalId() != null && value.getHospitalId() == tenant.hospitalId())
                .orElseThrow(() -> new HospitalApiException(HttpStatus.FORBIDDEN, "Hospital access is unavailable"));
        return hospital;
    }

    private HospitalProfileResponse toProfileResponse(Hospital hospital) {
        return new HospitalProfileResponse(Long.toString(hospital.getHospitalId()), hospital.getName(),
                hospital.getCode(), hospital.getType(), hospital.getAddress(), hospital.getPhone(), hospital.getEmail(),
                hospital.getTimeZone(), hospital.getId(), hospital.getStatus().name(), hospital.getOrganizationId());
    }

    private HospitalOrganization resolveOrCreateOrganization(UUID requestedOrganizationId,
                                                             String requestedOrganizationName,
                                                             String fallbackHospitalName,
                                                             Instant now) {
        boolean hasName = requestedOrganizationName != null && !requestedOrganizationName.isBlank();
        if (requestedOrganizationId != null && hasName) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST,
                    "Provide either organizationId or organizationName, not both");
        }
        if (requestedOrganizationId != null) {
            return organizations.findByIdForUpdate(requestedOrganizationId)
                    .orElseThrow(() -> new HospitalApiException(HttpStatus.NOT_FOUND, "Organization not found"));
        }
        String organizationName = hasName ? requestedOrganizationName.trim() : fallbackHospitalName.trim();
        return createUniqueOrganization(organizationName, now);
    }

    private HospitalOrganization createUniqueOrganization(String rawOrganizationName, Instant now) {
        String trimmedName = rawOrganizationName == null ? "" : rawOrganizationName.trim();
        String normalizedName = trimmedName.toUpperCase(Locale.ROOT);
        if (normalizedName.isEmpty()) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Organization name is required");
        }
        Object lock = ORG_NAME_LOCKS[Math.floorMod(normalizedName.hashCode(), ORG_NAME_LOCKS.length)];
        synchronized (lock) {
            if (organizations.existsByNormalizedName(normalizedName)) {
                throw new HospitalApiException(HttpStatus.CONFLICT, ORG_EXISTS_MESSAGE, ORG_EXISTS_CODE);
            }
            try {
                return organizations.saveAndFlush(
                        new HospitalOrganization(UUID.randomUUID(), trimmedName, now, now));
            } catch (org.springframework.dao.DataIntegrityViolationException ex) {
                String message = ex.getMostSpecificCause() != null ? ex.getMostSpecificCause().getMessage() : "";
                String lower = message == null ? "" : message.toLowerCase(Locale.ROOT);
                if (lower.contains("uk_hospital_organization_name_norm")
                        || lower.contains("organization_name")
                        || organizations.existsByNormalizedName(normalizedName)) {
                    throw new HospitalApiException(HttpStatus.CONFLICT, ORG_EXISTS_MESSAGE, ORG_EXISTS_CODE);
                }
                throw ex;
            }
        }
    }

    private static String normalizeBranchCode(String rawCode) {
        String normalized = rawCode == null ? "" : rawCode.trim().toUpperCase(Locale.ROOT);
        if (normalized.isEmpty()) {
            throw new HospitalApiException(HttpStatus.BAD_REQUEST, "Branch code is required");
        }
        return normalized;
    }

    private void ensureBranchCodeAvailable(UUID organizationId, String branchCode) {
        if (hospitals.existsByOrganizationIdAndCodeIgnoreCase(organizationId, branchCode)) {
            throw new HospitalApiException(
                    HttpStatus.CONFLICT,
                    "A hospital branch with code '" + branchCode + "' already exists in this organization.",
                    BRANCH_CODE_EXISTS_CODE);
        }
    }

    private void ensureHospitalNotDuplicate(UUID organizationId,
                                            String rawName,
                                            String rawEmail,
                                            String rawPhone) {
        String normalizedName = rawName == null ? "" : rawName.trim().toUpperCase(Locale.ROOT);
        String normalizedEmail = (rawEmail == null || rawEmail.isBlank())
                ? null : rawEmail.trim().toUpperCase(Locale.ROOT);
        String normalizedPhone = (rawPhone == null || rawPhone.isBlank())
                ? null : rawPhone.trim();

        if (hospitals.existsDuplicateHospitalInOrganization(
                organizationId, normalizedName, normalizedEmail, normalizedPhone)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, HOSPITAL_EXISTS_MESSAGE, HOSPITAL_EXISTS_CODE);
        }
        if (normalizedEmail != null && normalizedPhone != null
                && hospitals.existsByNormalizedEmailAndPhone(normalizedEmail, normalizedPhone)) {
            throw new HospitalApiException(HttpStatus.CONFLICT, HOSPITAL_EXISTS_MESSAGE, HOSPITAL_EXISTS_CODE);
        }
    }

    private void saveHospitalOrThrowDuplicateCode(Hospital hospital, UUID organizationId, String branchCode) {
        try {
            hospitals.saveAndFlush(hospital);
        } catch (org.springframework.dao.DataIntegrityViolationException ex) {
            String message = ex.getMostSpecificCause() != null ? ex.getMostSpecificCause().getMessage() : "";
            String lower = message == null ? "" : message.toLowerCase(Locale.ROOT);
            if (lower.contains("uk_hospital_organization_code")
                    || lower.contains("organization_id")
                    || hospitals.existsByOrganizationIdAndCodeIgnoreCase(organizationId, branchCode)) {
                throw new HospitalApiException(
                        HttpStatus.CONFLICT,
                        "A hospital branch with code '" + branchCode + "' already exists in this organization.",
                        BRANCH_CODE_EXISTS_CODE);
            }
            throw ex;
        }
    }

    private static void requireOrganizationCreator(BearerTokenFilter.AuthPrincipal actor) {
        if (actor == null) {
            throw new HospitalApiException(HttpStatus.UNAUTHORIZED, "Unauthorized");
        }
        String role = actor.role();
        if (!"SUPER_ADMIN".equals(role)
                && !"HOSPITAL_SUPER_ADMIN".equals(role)
                && !"HOSPITAL_ADMIN".equals(role)
                && !"ADMIN".equals(role)) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Forbidden");
        }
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

    private record PendingRoleAccount(MembershipRole role, String username, String passwordHash) {}

    /**
     * Serializes BCrypt-hashed starter role accounts without adding external dependencies.
     * Format: one line per entry -> ROLE|username|passwordHash
     */
    private static String serializePendingRoleAccounts(
            List<SuperAdminSetupRequest.InitialRoleAccount> accountsList,
            java.util.Map<MembershipRole, String> passwordHashes) {
        if (accountsList == null || accountsList.isEmpty()) return null;
        StringBuilder sb = new StringBuilder();
        for (SuperAdminSetupRequest.InitialRoleAccount acc : accountsList) {
            if (sb.length() > 0) sb.append('\n');
            String username = acc.username().trim().toLowerCase(Locale.ROOT);
            String hash = passwordHashes.get(acc.role());
            sb.append(acc.role().name()).append('|').append(username).append('|').append(hash);
        }
        return sb.toString();
    }

    private static List<PendingRoleAccount> deserializePendingRoleAccounts(String raw) {
        if (raw == null || raw.isBlank()) return List.of();
        List<PendingRoleAccount> result = new java.util.ArrayList<>();
        for (String line : raw.split("\n")) {
            if (line.isBlank()) continue;
            String[] parts = line.split("\\|", 3);
            if (parts.length != 3) {
                throw new IllegalStateException("Corrupted pending role accounts payload");
            }
            result.add(new PendingRoleAccount(
                    MembershipRole.valueOf(parts[0].trim()),
                    parts[1].trim().toLowerCase(Locale.ROOT),
                    parts[2]));
        }
        return result;
    }

    private HospitalRegistrationReviewResponse toReviewResponse(HospitalRegistration registration) {
        Hospital hospital = registration.getHospital();
        String orgName = organizations.findById(hospital.getOrganizationId())
                .map(HospitalOrganization::getOrganizationName)
                .orElse(null);
        return new HospitalRegistrationReviewResponse(
                registration.getId(),
                registration.getStatus().name(),
                hospital.getHospitalId() == null ? null : Long.toString(hospital.getHospitalId()),
                hospital.getName(),
                hospital.getCode(),
                hospital.getType(),
                hospital.getOrganizationId(),
                orgName,
                hospital.getAddress(),
                hospital.getCity(),
                hospital.getState(),
                hospital.getPhone(),
                hospital.getEmail(),
                hospital.getTaxId(),
                registration.getAdminUsername(),
                registration.getAdminFullName(),
                registration.getRejectionReason(),
                registration.getSubmittedAt(),
                registration.getReviewedAt(),
                registration.getReviewedByAccountId());
    }

    private static void requirePlatformAdministrator(BearerTokenFilter.AuthPrincipal actor) {
        if (actor == null || !"SUPER_ADMIN".equals(actor.role()) || actor.hospitalId() != null) {
            throw new HospitalApiException(HttpStatus.FORBIDDEN, "Forbidden");
        }
    }
}
