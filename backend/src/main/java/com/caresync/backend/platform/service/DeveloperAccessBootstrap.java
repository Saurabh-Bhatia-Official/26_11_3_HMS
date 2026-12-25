package com.caresync.backend.platform.service;

import com.caresync.backend.platform.entity.DeveloperAccessCredential;
import com.caresync.backend.platform.entity.PlatformAuditLog;
import com.caresync.backend.platform.repository.DeveloperAccessCredentialRepository;
import com.caresync.backend.platform.repository.PlatformAuditLogRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;

import java.time.Instant;
import java.util.UUID;

/**
 * One-time deployment provisioning for Stage 1 Developer Access credentials.
 * Never hardcoded; skips immediately if credentials already exist.
 */
@Component
public class DeveloperAccessBootstrap implements CommandLineRunner {
    private static final Logger log = LoggerFactory.getLogger(DeveloperAccessBootstrap.class);

    private final DeveloperAccessCredentialRepository credentials;
    private final PlatformAuditLogRepository auditLogs;
    private final PasswordEncoder passwordEncoder;
    private final boolean enabled;
    private final String username;
    private final String pin;

    public DeveloperAccessBootstrap(DeveloperAccessCredentialRepository credentials,
                                    PlatformAuditLogRepository auditLogs,
                                    PasswordEncoder passwordEncoder,
                                    @Value("${caresync.dev-access.enabled:false}") boolean enabled,
                                    @Value("${caresync.dev-access.username:}") String username,
                                    @Value("${caresync.dev-access.pin:}") String pin) {
        this.credentials = credentials;
        this.auditLogs = auditLogs;
        this.passwordEncoder = passwordEncoder;
        this.enabled = enabled;
        this.username = username;
        this.pin = pin;
    }

    @Override
    public void run(String... args) {
        if (credentials.existsById(DeveloperAccessCredential.SINGLETON_ID)) {
            log.info("Developer access credentials already provisioned; skipping initial setup");
            return;
        }
        if (!enabled) {
            log.info("Developer access initial provisioning is disabled");
            return;
        }
        if (username.isBlank() || pin == null || !pin.matches("[0-9]{6}")) {
            throw new IllegalStateException(
                    "Developer access provisioning requires CARESYNC_DEV_ACCESS_USERNAME and an exact 6-digit numeric PIN");
        }
        Instant now = Instant.now();
        credentials.save(new DeveloperAccessCredential(
                username.trim().toLowerCase(),
                passwordEncoder.encode(pin),
                now));
        auditLogs.save(new PlatformAuditLog(
                UUID.randomUUID(), null, "system", "DEPLOYMENT",
                "DEV_ACCESS_PROVISIONED", "DEVELOPER_ACCESS", "1",
                null, "username=" + username.trim().toLowerCase(),
                "Initial one-time deployment provisioning", "SUCCESS", now));
        log.info("Developer access credentials provisioned; remove bootstrap PIN from environment");
    }
}
