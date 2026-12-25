package com.caresync.backend.security;

import com.caresync.backend.platform.entity.PlatformAuditLog;
import com.caresync.backend.platform.repository.PlatformAuditLogRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Locale;
import java.util.UUID;

@Component
public class AuthAccountBootstrap implements CommandLineRunner {

    private static final Logger log =
            LoggerFactory.getLogger(AuthAccountBootstrap.class);

    private final AuthAccountRepository accounts;
    private final PlatformAuditLogRepository platformAuditLogs;
    private final PasswordEncoder passwords;
    private final String username;
    private final String password;
    private final String fullName;
    private final String hospitalId;
    private final boolean enabled;

    public AuthAccountBootstrap(AuthAccountRepository accounts,
            PlatformAuditLogRepository platformAuditLogs,
            PasswordEncoder passwords,
            @Value("${caresync.bootstrap.username:}") String username,
            @Value("${caresync.bootstrap.password:}") String password,
            @Value("${caresync.bootstrap.full-name:Platform Super Admin}") String fullName,
            @Value("${caresync.bootstrap.hospital-id:}") String hospitalId,
            @Value("${caresync.bootstrap.enabled:false}") boolean enabled) {
        this.accounts = accounts;
        this.platformAuditLogs = platformAuditLogs;
        this.passwords = passwords;
        this.username = username;
        this.password = password;
        this.fullName = fullName;
        this.hospitalId = hospitalId;
        this.enabled = enabled;
    }

    @Override
    public void run(String... args) {
        if (accounts.existsByRoleAndHospitalIdIsNull("SUPER_ADMIN")) {
            log.info("Platform Super Admin account already exists; skipping initial provisioning");
            return;
        }

        if (!enabled) {
            log.info("Initial Platform Super Admin provisioning is disabled");
            return;
        }

        String normalizedUsername = username == null ? "" : username.trim().toLowerCase(Locale.ROOT);
        if (normalizedUsername.isBlank() || password == null || password.length() < 6) {
            throw new IllegalStateException("Bootstrap requires a username and a password of at least 6 characters");
        }
        if (password.getBytes(StandardCharsets.UTF_8).length > 72) {
            throw new IllegalStateException("Bootstrap password must not exceed 72 UTF-8 bytes");
        }
        if (!hospitalId.isBlank()) {
            throw new IllegalStateException(
                    "Platform Super Admin bootstrap must not specify a hospitalId");
        }
        if (accounts.existsByUsername(normalizedUsername)) {
            throw new IllegalStateException(
                    "Cannot provision Platform Super Admin: username is already in use");
        }

        AuthAccount created = accounts.saveAndFlush(new AuthAccount(
                normalizedUsername,
                passwords.encode(password),
                fullName == null || fullName.isBlank() ? "Platform Super Admin" : fullName.trim(),
                "SUPER_ADMIN",
                null));
        platformAuditLogs.save(new PlatformAuditLog(
                UUID.randomUUID(),
                created.getId(),
                "system",
                "DEPLOYMENT",
                "PLATFORM_SUPER_ADMIN_PROVISIONED",
                "AUTH_ACCOUNT",
                created.getId().toString(),
                null,
                "username=" + normalizedUsername + ", role=SUPER_ADMIN, hospitalId=null",
                "One-time initial deployment provisioning",
                "SUCCESS",
                Instant.now()));
        log.info("Initial Platform Super Admin account provisioned; remove bootstrap credentials from the environment");
    }
}
