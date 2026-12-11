package com.caresync.backend.security;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;
@Component
public class AuthAccountBootstrap implements CommandLineRunner {

    private static final Logger log =
            LoggerFactory.getLogger(AuthAccountBootstrap.class);

    private final AuthAccountRepository accounts;
    private final PasswordEncoder passwords;
    private final String username;
    private final String password;
    private final String fullName;
    private final String hospitalId;
    private final boolean enabled;

    public AuthAccountBootstrap(AuthAccountRepository accounts, PasswordEncoder passwords,
            @Value("${caresync.bootstrap.username:}") String username,
            @Value("${caresync.bootstrap.password:}") String password,
            @Value("${caresync.bootstrap.full-name:Platform Administrator}") String fullName,
            @Value("${caresync.bootstrap.hospital-id:}") String hospitalId,
            @Value("${caresync.bootstrap.enabled:false}") boolean enabled) {
        this.accounts = accounts;
        this.passwords = passwords;
        this.username = username;
        this.password = password;
        this.fullName = fullName;
        this.hospitalId = hospitalId;
        this.enabled = enabled;
    }

    @Override
    public void run(String... args) {
        if (accounts.count() != 0) {
            log.info("Auth accounts already exist; skipping initial provisioning");
            return;
        }

        if (!enabled) {
            log.info("Initial account provisioning is disabled");
            return;
        }

        if (username.isBlank() || password.length() < 12) {
            throw new IllegalStateException("Bootstrap requires a username and a password of at least 12 characters");
        }
        if (!hospitalId.isBlank()) {
            throw new IllegalStateException(
                    "Hospital bootstrap requires an approved Hospital membership provisioning flow");
        }
        accounts.save(new AuthAccount(username, passwords.encode(password), fullName, "SUPER_ADMIN", null));
        log.info("Configured platform bootstrap account created; remove bootstrap credentials from the environment");
    }
}
