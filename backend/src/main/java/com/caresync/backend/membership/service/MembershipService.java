package com.caresync.backend.membership.service;

import java.time.Instant;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipAuditEvent;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.entity.MembershipStatus;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshToken;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.security.SecurityAuditEvent;
import com.caresync.backend.security.SecurityAuditEventRepository;
import com.caresync.backend.tenant.TenantContext;
import org.springframework.security.crypto.password.PasswordEncoder;

@Service
public class MembershipService {
    private final HospitalMembershipRepository memberships;
    private final MembershipAuditEventRepository auditEvents;
    private final AuthAccountRepository accounts;
    private final HospitalRepository hospitals;
    private final RefreshTokenRepository refreshTokens;
    private final PasswordEncoder passwordEncoder;
    private final SecurityAuditEventRepository securityAuditEvents;

    public MembershipService(HospitalMembershipRepository memberships,
                             MembershipAuditEventRepository auditEvents,
                             AuthAccountRepository accounts,
                             HospitalRepository hospitals,
                             RefreshTokenRepository refreshTokens,
                             PasswordEncoder passwordEncoder,
                             SecurityAuditEventRepository securityAuditEvents) {
        this.memberships = memberships;
        this.auditEvents = auditEvents;
        this.accounts = accounts;
        this.hospitals = hospitals;
        this.refreshTokens = refreshTokens;
        this.passwordEncoder = passwordEncoder;
        this.securityAuditEvents = securityAuditEvents;
    }

    /** Called inside the hospital provisioning transaction; no legacy account backfill occurs. */
    @Transactional
    public HospitalMembership provisionHospitalSuperAdmin(AuthAccount account, Hospital hospital, long actorAccountId) {
        if (account.getId() == null || !"HOSPITAL_SUPER_ADMIN".equals(account.getRole())
                || !hospital.getStatus().isOperational()
                || !java.util.Objects.equals(account.getHospitalId(), hospital.getHospitalId())) {
            throw new IllegalArgumentException("Initial Hospital Super Admin membership is inconsistent");
        }
        if (memberships.findByAccount_Id(account.getId()).isPresent()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Account already has a Hospital membership");
        }
        Instant now = Instant.now();
        HospitalMembership membership = memberships.save(new HospitalMembership(
                UUID.randomUUID(), account, hospital, MembershipRole.HOSPITAL_SUPER_ADMIN, now));
        auditEvents.save(new MembershipAuditEvent(membership, actorAccountId,
                actorAccountId == account.getId() ? "SELF_PROVISIONED" : "PROVISIONED", now));
        return membership;
    }

    /** Creates an account and its sole active membership atomically for the actor's hospital. */
    @Transactional
    public HospitalMembership provisionAccount(long actorAccountId, String rawUsername, String rawPassword,
                                               String rawFullName, MembershipRole role) {
        if (rawPassword == null || rawPassword.isBlank()
                || rawPassword.length() < 6
                || rawPassword.getBytes(StandardCharsets.UTF_8).length > 72) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Password must be at least 6 characters and no more than 72 UTF-8 bytes");
        }
        return provisionAccountWithEncodedPassword(actorAccountId, rawUsername,
                passwordEncoder.encode(rawPassword), rawFullName, role);
    }

    /**
     * Same RBAC, validation, uniqueness, and audit guarantees as {@link #provisionAccount},
     * accepting a password already encoded with the configured {@link PasswordEncoder}
     * so bulk onboarding can hash starter passwords in parallel without weakening BCrypt cost.
     */
    @Transactional
    public HospitalMembership provisionAccountWithEncodedPassword(long actorAccountId, String rawUsername,
                                                                  String encodedPassword, String rawFullName,
                                                                  MembershipRole role) {
        if (role == null || !MembershipRole.isGrantableByHospitalAdmin(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,
                    "Role cannot be granted by a Hospital administrator");
        }
        TenantContext actor = requireMembershipAdmin(actorAccountId);
        if (actor.membershipRole() == MembershipRole.HOSPITAL_ADMIN && isPrivilegedAdminRole(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,
                    "Hospital Admin cannot grant another Hospital Admin role");
        }

        String username = rawUsername == null ? "" : rawUsername.trim().toLowerCase(java.util.Locale.ROOT);
        String fullName = rawFullName == null ? "" : rawFullName.trim();
        if (username.isBlank() || username.length() > 64 || username.chars().anyMatch(Character::isWhitespace)
                || fullName.isBlank() || fullName.length() > 160
                || encodedPassword == null || encodedPassword.isBlank()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid account details");
        }
        if (accounts.existsByUsername(username)) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Username is already in use");
        }

        Hospital hospital = hospitals.findById(actor.hospitalUuid())
                .filter(value -> value.getStatus().isOperational())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.FORBIDDEN,
                        "Active Hospital is unavailable"));
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username,
                encodedPassword, fullName, role.name(), actor.hospitalId()));
        Instant now = Instant.now();
        HospitalMembership membership = memberships.saveAndFlush(new HospitalMembership(
                UUID.randomUUID(), account, hospital, role, now));
        auditEvents.save(new MembershipAuditEvent(membership, actorAccountId, "ACCOUNT_PROVISIONED", now));
        securityAuditEvents.save(new SecurityAuditEvent("HOSPITAL_ACCOUNT_PROVISIONED", actorAccountId, now));
        return membership;
    }

    /** Hospital administrators may grant scoped roles; only the Hospital Super Admin may delegate the admin role. */
    @Transactional
    public HospitalMembership grant(long actorAccountId, long targetAccountId, MembershipRole role) {
        if (!MembershipRole.isGrantableByHospitalAdmin(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Role cannot be granted by a Hospital administrator");
        }
        TenantContext actorContext = requireMembershipAdmin(actorAccountId);
        if (actorContext.membershipRole() == MembershipRole.HOSPITAL_ADMIN && isPrivilegedAdminRole(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital Admin cannot grant another Hospital Admin role");
        }
        AuthAccount target = accounts.findByIdForUpdate(targetAccountId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Account not found"));
        if (!target.isActive() || !java.util.Objects.equals(target.getHospitalId(), actorContext.hospitalId())
                || "SUPER_ADMIN".equals(target.getRole()) || "HOSPITAL_SUPER_ADMIN".equals(target.getRole())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Account is not eligible for this Hospital membership");
        }
        if (memberships.findByAccount_Id(targetAccountId).isPresent()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Account already has a Hospital membership");
        }
        Hospital hospital = hospitals.findById(actorContext.hospitalUuid())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital access unavailable"));
        Instant now = Instant.now();
        target.changeRole(role.name());
        HospitalMembership membership = memberships.save(new HospitalMembership(
                UUID.randomUUID(), target, hospital, role, now));
        auditEvents.save(new MembershipAuditEvent(membership, actorAccountId, "GRANTED", now));
        return membership;
    }

    @Transactional(readOnly = true)
    public List<HospitalMembership> listForHospitalSuperAdmin(long actorAccountId) {
        TenantContext actor = requireMembershipAdmin(actorAccountId);
        return memberships.findAllByHospital_IdOrderByCreatedAtDesc(actor.hospitalUuid());
    }

    @Transactional(readOnly = true)
    public HospitalMembership getForHospitalSuperAdmin(long actorAccountId, UUID membershipId) {
        TenantContext actor = requireMembershipAdmin(actorAccountId);
        return memberships.findByIdAndHospital_Id(membershipId, actor.hospitalUuid())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Membership not found"));
    }

    @Transactional
    public HospitalMembership changeRole(long actorAccountId, UUID membershipId, MembershipRole role) {
        if (!MembershipRole.isGrantableByHospitalAdmin(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Role cannot be granted by a Hospital administrator");
        }
        TenantContext actor = requireMembershipAdmin(actorAccountId);
        HospitalMembership membership = memberships.findByIdAndHospitalIdForUpdate(membershipId, actor.hospitalUuid())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Membership not found"));
        if (actor.membershipRole() == MembershipRole.HOSPITAL_ADMIN && isPrivilegedAdminRole(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,
                    "Hospital Admin cannot grant another Hospital Admin role");
        }
        if (membership.getRole() == MembershipRole.HOSPITAL_SUPER_ADMIN
                || (actor.membershipRole() == MembershipRole.HOSPITAL_ADMIN
                    && membership.getRole() == MembershipRole.HOSPITAL_ADMIN)
                || membership.getStatus() == MembershipStatus.REVOKED) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Membership role cannot be changed by this actor");
        }
        AuthAccount target = accounts.findByIdForUpdate(membership.getAccount().getId()).orElseThrow();
        Instant now = Instant.now();
        membership.changeRole(role, now);
        target.changeRole(role.name());
        refreshTokens.findAllByAccount_Id(target.getId()).forEach(RefreshToken::revoke);
        auditEvents.save(new MembershipAuditEvent(membership, actorAccountId, "ROLE_CHANGED", now));
        return membership;
    }

    @Transactional
    public HospitalMembership changeStatus(long actorAccountId, UUID membershipId, MembershipStatus status) {
        TenantContext actor = requireMembershipAdmin(actorAccountId);
        HospitalMembership membership = memberships.findByIdAndHospitalIdForUpdate(membershipId, actor.hospitalUuid())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Membership not found"));
        if (membership.getRole() == MembershipRole.HOSPITAL_SUPER_ADMIN
                || (actor.membershipRole() == MembershipRole.HOSPITAL_ADMIN
                    && membership.getRole() == MembershipRole.HOSPITAL_ADMIN)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Membership cannot be changed by this actor");
        }
        if (status == MembershipStatus.INACTIVE && membership.getStatus() == MembershipStatus.REVOKED) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Revoked membership must be activated explicitly");
        }
        Instant now = Instant.now();
        switch (status) {
            case ACTIVE -> membership.activate(now);
            case INACTIVE -> membership.deactivate(now);
            case REVOKED -> membership.revoke(actorAccountId, now);
        }
        AuthAccount target = accounts.findByIdForUpdate(membership.getAccount().getId()).orElseThrow();
        if (status == MembershipStatus.REVOKED || status == MembershipStatus.INACTIVE) {
            target.invalidateTokens();
            refreshTokens.findAllByAccount_Id(target.getId()).forEach(RefreshToken::revoke);
        }
        auditEvents.save(new MembershipAuditEvent(membership, actorAccountId, status.name(), now));
        return membership;
    }

    @Transactional(readOnly = true)
    public Optional<TenantContext> resolveActiveContext(long accountId, long hospitalId) {
        return memberships.findByAccount_IdAndStatusAndHospital_HospitalId(accountId, MembershipStatus.ACTIVE, hospitalId)
                .filter(membership -> membership.getHospital().getStatus().isOperational())
                .filter(membership -> membership.getAccount().isActive())
                .filter(membership -> java.util.Objects.equals(membership.getAccount().getHospitalId(), hospitalId))
                .filter(membership -> membership.getAccount().getRole().equals(membership.getRole().name()))
                .map(membership -> new TenantContext(accountId, membership.getId(), membership.getHospital().getId(),
                        hospitalId, membership.getRole()));
    }

    /** Resolve the account's sole membership without using a request or token Hospital ID to select a tenant. */
    @Transactional(readOnly = true)
    public Optional<TenantContext> resolveActiveContext(long accountId) {
        return memberships.findByAccount_Id(accountId)
                .filter(membership -> membership.getStatus() == MembershipStatus.ACTIVE)
                .filter(membership -> membership.getHospital().getStatus().isOperational())
                .filter(membership -> membership.getAccount().isActive())
                .filter(membership -> membership.getAccount().getRole().equals(membership.getRole().name()))
                .filter(membership -> membership.getHospital().getHospitalId() != null)
                .map(membership -> new TenantContext(accountId, membership.getId(), membership.getHospital().getId(),
                        membership.getHospital().getHospitalId(), membership.getRole()));
    }

    /** Hospital sessions require one active, same-hospital membership. Platform accounts are membership-free. */
    @Transactional(readOnly = true)
    public boolean allowsAuthenticationOrRefresh(AuthAccount account) {
        if (account == null || account.getId() == null) return false;
        if ("SUPER_ADMIN".equals(account.getRole())) {
            return account.getHospitalId() == null
                    && memberships.findByAccount_Id(account.getId()).isEmpty();
        }
        return resolveActiveContext(account.getId()).isPresent();
    }

    private TenantContext requireMembershipAdmin(long accountId) {
        Long hospitalId = accounts.findById(accountId).map(AuthAccount::getHospitalId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Unauthorized"));
        if (hospitalId == null) throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital membership required");
        Optional<TenantContext> context = resolveActiveContext(accountId, hospitalId);
        if (context.isEmpty() || (context.get().membershipRole() != MembershipRole.HOSPITAL_SUPER_ADMIN
                && context.get().membershipRole() != MembershipRole.HOSPITAL_ADMIN)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital administrator membership required");
        }
        return context.get();
    }

    private static boolean isPrivilegedAdminRole(MembershipRole role) {
        return role == MembershipRole.HOSPITAL_ADMIN || role == MembershipRole.ADMIN;
    }
}
