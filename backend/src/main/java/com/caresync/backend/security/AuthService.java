package com.caresync.backend.security;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Instant;
import java.util.Base64;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.tenant.TenantContext;

@Service
public class AuthService {
    private static final long REFRESH_LIFETIME_SECONDS = 30L * 24 * 60 * 60;
    private static final String LOGIN_SUCCESS = "LOGIN_SUCCESS";
    private static final String LOGIN_FAILED = "LOGIN_FAILED";
    private static final String ACCOUNT_LOCKED = "ACCOUNT_LOCKED";
    private static final String REFRESH_SUCCESS = "REFRESH_SUCCESS";
    private static final String REFRESH_FAILED = "REFRESH_FAILED";
    private static final String REFRESH_REUSE = "REFRESH_REUSE";
    private static final String LOGOUT = "LOGOUT";
    private static final String ACCOUNT_DEACTIVATED = "ACCOUNT_DEACTIVATED";

    private final AuthAccountRepository accounts;
    private final HospitalRepository hospitals;
    private final MembershipService memberships;
    private final RefreshTokenRepository refreshTokens;
    private final SecurityAuditEventRepository auditEvents;
    private final PasswordEncoder passwordEncoder;
    private final AccessTokenService accessTokens;
    private final String timingHash;
    private final SecureRandom random = new SecureRandom();

    public AuthService(AuthAccountRepository accounts, HospitalRepository hospitals, MembershipService memberships,
                       RefreshTokenRepository refreshTokens,
                       SecurityAuditEventRepository auditEvents, PasswordEncoder passwordEncoder,
                       AccessTokenService accessTokens) {
        this.accounts = accounts;
        this.hospitals = hospitals;
        this.memberships = memberships;
        this.refreshTokens = refreshTokens;
        this.auditEvents = auditEvents;
        this.passwordEncoder = passwordEncoder;
        this.accessTokens = accessTokens;
        this.timingHash = passwordEncoder.encode("non-user-password-timing-value");
    }

    @Transactional
    public Optional<AuthDtos.TokenResponse> login(AuthDtos.LoginRequest request) {
        // The legacy credentials-only endpoint is hospital-user-only.
        // Platform SUPER_ADMIN must authenticate through /hospital-id-login
        // with loginType=SUPER_ADMIN; otherwise a normal login page could
        // bypass the platform-vs-hospital login separation.
        return authenticateLogin(request.username(), request.password(), true);
    }

    @Transactional
    public Optional<AuthDtos.TokenResponse> hospitalLogin(AuthDtos.HospitalLoginRequest request) {
        // A legacy hospitalId request property is accepted by the DTO but never selects or authorizes a tenant.
        return authenticateLogin(request.username(), request.password(), true);
    }

    /** Strict hospital-ID-validated login for Super Admin and Normal User login flows. */
    @Transactional
    public Optional<AuthDtos.TokenResponse> hospitalIdLogin(AuthDtos.HospitalIdLoginRequest request) {
        String trimmedHospitalId = request.hospitalId() == null ? "" : request.hospitalId().trim();
        boolean superAdminMode = request.isSuperAdminLogin();
        Long expectedHospitalId = (superAdminMode || trimmedHospitalId.isEmpty()) ? null : Long.parseLong(trimmedHospitalId);

        String username = request.username().trim().toLowerCase();
        AuthAccount account = accounts.findByUsernameForUpdate(username).orElse(null);
        Instant now = Instant.now();
        if (account == null) {
            passwordEncoder.matches(request.password(), timingHash);
            audit(LOGIN_FAILED, null, now);
            return Optional.empty();
        }
        account.resetExpiredLockout(now);
        if (!account.isActive() || !account.hasValidHospitalScope() || !SecurityRole.supports(account.getRole())
                || (account.getLockedUntil() != null && account.getLockedUntil().isAfter(now))) {
            passwordEncoder.matches(request.password(), timingHash);
            audit(LOGIN_FAILED, account.getId(), now);
            return Optional.empty();
        }
        if (!passwordEncoder.matches(request.password(), account.getPasswordHash())) {
            account.recordFailure(now);
            audit(LOGIN_FAILED, account.getId(), now);
            if (account.getFailedLoginAttempts() == 5) audit(ACCOUNT_LOCKED, account.getId(), now);
            return Optional.empty();
        }

        if (!superAdminMode && expectedHospitalId != null
                && hospitals.findByHospitalId(expectedHospitalId)
                        .filter(h -> h.getStatus().isOperational())
                        .isEmpty()) {
            audit(LOGIN_FAILED, account.getId(), now);
            return Optional.empty();
        }

        TenantContext resolvedTenant = null;
        if ("SUPER_ADMIN".equals(account.getRole())) {
            // A platform administrator may optionally provide a valid Hospital ID
            // as an additional lookup reference. It never establishes tenant scope.
            if (!superAdminMode || account.getHospitalId() != null) {
                audit(LOGIN_FAILED, account.getId(), now);
                return Optional.empty();
            }
        } else {
            // The Platform Super Admin page is reserved exclusively for the
            // platform-level SUPER_ADMIN role. Hospital Super Admin and all
            // hospital staff must use the normal Hospital ID login page.
            if (superAdminMode) {
                audit(LOGIN_FAILED, account.getId(), now);
                return Optional.empty();
            }
            resolvedTenant = memberships.resolveActiveContext(account.getId()).orElse(null);
            if (resolvedTenant == null) {
                audit(LOGIN_FAILED, account.getId(), now);
                return Optional.empty();
            }
            if (expectedHospitalId == null || resolvedTenant.hospitalId() != expectedHospitalId) {
                audit(LOGIN_FAILED, account.getId(), now);
                return Optional.empty();
            }
        }
        if (!memberships.allowsAuthenticationOrRefresh(account)) {
            audit(LOGIN_FAILED, account.getId(), now);
            return Optional.empty();
        }
        account.recordSuccess();
        audit(LOGIN_SUCCESS, account.getId(), now);
        String familyId = UUID.randomUUID().toString();
        return Optional.of(resolvedTenant == null
                ? issuePair(account, account.getHospitalId(), familyId)
                : issuePair(account, resolvedTenant, familyId));
    }

    private Optional<AuthDtos.TokenResponse> authenticateLogin(String rawUsername, String rawPassword,
                                                                boolean requireHospitalMembership) {
        String username = rawUsername.trim().toLowerCase();
        AuthAccount account = accounts.findByUsernameForUpdate(username).orElse(null);
        Instant now = Instant.now();
        if (account == null) {
            passwordEncoder.matches(rawPassword, timingHash);
            audit(LOGIN_FAILED, null, now);
            return Optional.empty();
        }
        account.resetExpiredLockout(now);
        if (!account.isActive() || !account.hasValidHospitalScope() || !SecurityRole.supports(account.getRole())
                || (account.getLockedUntil() != null && account.getLockedUntil().isAfter(now))) {
            passwordEncoder.matches(rawPassword, timingHash);
            audit(LOGIN_FAILED, account.getId(), now);
            return Optional.empty();
        }
        if (!passwordEncoder.matches(rawPassword, account.getPasswordHash())) {
            account.recordFailure(now);
            audit(LOGIN_FAILED, account.getId(), now);
            if (account.getFailedLoginAttempts() == 5) audit(ACCOUNT_LOCKED, account.getId(), now);
            return Optional.empty();
        }
        TenantContext resolvedTenant = null;
        if ("SUPER_ADMIN".equals(account.getRole())) {
            if (requireHospitalMembership || account.getHospitalId() != null) {
                audit(LOGIN_FAILED, account.getId(), now);
                return Optional.empty();
            }
        } else {
            // Every Hospital role resolves its scope from the sole active membership. No request identifier selects it.
            resolvedTenant = memberships.resolveActiveContext(account.getId()).orElse(null);
            if (resolvedTenant == null) {
                audit(LOGIN_FAILED, account.getId(), now);
                return Optional.empty();
            }
        }
        if (!memberships.allowsAuthenticationOrRefresh(account)) {
            audit(LOGIN_FAILED, account.getId(), now);
            return Optional.empty();
        }
        account.recordSuccess();
        audit(LOGIN_SUCCESS, account.getId(), now);
        String familyId = UUID.randomUUID().toString();
        return Optional.of(resolvedTenant == null
                ? issuePair(account, account.getHospitalId(), familyId)
                : issuePair(account, resolvedTenant, familyId));
    }

    @Transactional
    public Optional<AuthDtos.TokenResponse> refresh(String rawToken) {
        String tokenHash = hash(rawToken);
        Long accountId = refreshTokens.findAccountIdByTokenHash(tokenHash).orElse(null);
        if (accountId == null) {
            audit(REFRESH_FAILED, null, Instant.now());
            return Optional.empty();
        }

        AuthAccount account = accounts.findByIdForUpdate(accountId).orElse(null);
        RefreshToken old = refreshTokens.findByTokenHashForUpdate(tokenHash).orElse(null);
        Instant now = Instant.now();
        if (old == null || account == null) {
            audit(REFRESH_FAILED, null, now);
            return Optional.empty();
        }
        if (old.isRevoked()) {
            revokeFamily(old.getFamilyId());
            audit(REFRESH_REUSE, account.getId(), now);
            return Optional.empty();
        }
        if (!old.getExpiresAt().isAfter(now) || !account.isActive() || !account.hasValidHospitalScope()
                || !SecurityRole.supports(account.getRole())) {
            old.revoke();
            revokeFamily(old.getFamilyId());
            audit(REFRESH_FAILED, account.getId(), now);
            return Optional.empty();
        }
        TenantContext resolvedTenant = "SUPER_ADMIN".equals(account.getRole())
                ? null : memberships.resolveActiveContext(account.getId()).orElse(null);
        if (("SUPER_ADMIN".equals(account.getRole())
                    && (account.getHospitalId() != null || old.getHospitalId() != null
                        || !memberships.allowsAuthenticationOrRefresh(account)))
                || (!"SUPER_ADMIN".equals(account.getRole()) && resolvedTenant == null)) {
            old.revoke();
            revokeFamily(old.getFamilyId());
            audit(REFRESH_FAILED, account.getId(), now);
            return Optional.empty();
        }

        String familyId = old.getFamilyId() == null ? UUID.randomUUID().toString() : old.getFamilyId();
        old.setFamilyId(familyId); // Adopt legacy active tokens into a family on first use.
        old.revoke();
        AuthDtos.TokenResponse response = resolvedTenant == null
                ? issuePair(account, old.getHospitalId(), familyId)
                : issuePair(account, resolvedTenant, familyId);
        audit(REFRESH_SUCCESS, account.getId(), now);
        return Optional.of(response);
    }

    @Transactional
    public void logout(String rawToken) {
        String tokenHash = hash(rawToken);
        Long accountId = refreshTokens.findAccountIdByTokenHash(tokenHash).orElse(null);
        if (accountId == null) return;
        accounts.findByIdForUpdate(accountId);
        refreshTokens.findByTokenHashForUpdate(tokenHash).ifPresent(token -> {
            token.revoke();
            revokeFamily(token.getFamilyId());
            audit(LOGOUT, token.getAccount().getId(), Instant.now());
        });
    }

    @Transactional(readOnly = true)
    public Optional<BearerTokenFilter.AuthPrincipal> authenticate(Jwt jwt) {
        long id = ((Number) jwt.getClaims().get("uid")).longValue();
        long version = ((Number) jwt.getClaims().get("ver")).longValue();
        AuthAccount account = accounts.findById(id).orElse(null);
        if (account == null || !account.isActive() || !account.hasValidHospitalScope()
                || !SecurityRole.supports(account.getRole()) || account.getTokenVersion() != version
                || !account.getUsername().equals(jwt.getSubject())) return Optional.empty();

        if (!account.getRole().equals(jwt.getClaimAsString("role"))) return Optional.empty();
        TenantContext resolvedTenant = "SUPER_ADMIN".equals(account.getRole())
                ? null : memberships.resolveActiveContext(account.getId()).orElse(null);
        if ("SUPER_ADMIN".equals(account.getRole())) {
            Object hospitalValue = jwt.getClaims().get("hospitalId");
            if (account.getHospitalId() != null || hospitalValue != null
                    || !memberships.allowsAuthenticationOrRefresh(account)) return Optional.empty();
        } else {
            if (resolvedTenant == null) return Optional.empty();
            String hospitalUuid = jwt.getClaimAsString("hospitalUuid");
            String membershipId = jwt.getClaimAsString("membershipId");
            if ((hospitalUuid != null && !resolvedTenant.hospitalUuid().toString().equals(hospitalUuid))
                    || (membershipId != null && !resolvedTenant.membershipId().toString().equals(membershipId))) {
                return Optional.empty();
            }
        }
        String sessionId = jwt.getClaimAsString("sid");
        if (sessionId != null && !refreshTokens.existsByFamilyIdAndRevokedFalseAndExpiresAtAfter(sessionId, Instant.now())) {
            return Optional.empty();
        }
        return Optional.of(new BearerTokenFilter.AuthPrincipal(account.getId(), account.getUsername(), account.getFullName(),
                account.getRole(), resolvedTenant == null ? null : resolvedTenant.hospitalId(),
                resolvedTenant == null ? null : resolvedTenant.hospitalUuid(),
                resolvedTenant == null ? null : resolvedTenant.membershipId()));
    }

    @Transactional
    public boolean deactivateAccount(long accountId) {
        AuthAccount account = accounts.findByIdForUpdate(accountId).orElse(null);
        if (account == null || !account.isActive()) return false;
        account.deactivate();
        audit(ACCOUNT_DEACTIVATED, account.getId(), Instant.now());
        return true;
    }

    private void revokeFamily(String familyId) {
        if (familyId == null) return;
        List<RefreshToken> family = refreshTokens.findAllByFamilyId(familyId);
        family.forEach(RefreshToken::revoke);
    }

    private AuthDtos.TokenResponse issuePair(AuthAccount account, Long hospitalId, String familyId) {
        byte[] bytes = new byte[32];
        random.nextBytes(bytes);
        String refresh = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        refreshTokens.save(new RefreshToken(account, hash(refresh), Instant.now().plusSeconds(REFRESH_LIFETIME_SECONDS), hospitalId, familyId));
        return new AuthDtos.TokenResponse(accessTokens.issue(account, hospitalId, familyId), refresh, "Bearer", AccessTokenService.LIFETIME_SECONDS,
                new AuthDtos.UserResponse(account.getId(), account.getUsername(), account.getFullName(), account.getRole(), hospitalId));
    }

    private AuthDtos.TokenResponse issuePair(AuthAccount account, TenantContext tenant, String familyId) {
        byte[] bytes = new byte[32];
        random.nextBytes(bytes);
        String refresh = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        refreshTokens.save(new RefreshToken(account, hash(refresh), Instant.now().plusSeconds(REFRESH_LIFETIME_SECONDS),
                tenant.hospitalId(), familyId));
        return new AuthDtos.TokenResponse(
                accessTokens.issue(account, tenant.hospitalId(), familyId, tenant.hospitalUuid(), tenant.membershipId()),
                refresh, "Bearer", AccessTokenService.LIFETIME_SECONDS,
                new AuthDtos.UserResponse(account.getId(), account.getUsername(), account.getFullName(), account.getRole(),
                        tenant.hospitalId(), tenant.hospitalUuid()));
    }

    private void audit(String eventType, Long accountId, Instant at) {
        auditEvents.save(new SecurityAuditEvent(eventType, accountId, at));
    }

    private static String hash(String token) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(token.getBytes(StandardCharsets.UTF_8));
            return java.util.HexFormat.of().formatHex(digest);
        } catch (Exception e) { throw new IllegalStateException(e); }
    }
}
