
package com.caresync.backend.security;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipAuditEvent;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.context.annotation.Profile;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.UUID;

@Component
@Profile("dev")
public class DevWardAdminBootstrap implements CommandLineRunner {

    private final AuthAccountRepository accounts;
    private final PasswordEncoder passwords;
    private final HospitalRepository hospitals;
    private final HospitalMembershipRepository memberships;
    private final MembershipAuditEventRepository auditEvents;

    @Value("${caresync.dev-ward-admin.username:}")
    private String username;

    @Value("${caresync.dev-ward-admin.password:}")
    private String password;

    @Value("${caresync.dev-ward-admin.hospital-id:42}")
    private Long hospitalId;

    public DevWardAdminBootstrap(
            AuthAccountRepository accounts,
            PasswordEncoder passwords,
            HospitalRepository hospitals,
            HospitalMembershipRepository memberships,
            MembershipAuditEventRepository auditEvents
    ) {
        this.accounts = accounts;
        this.passwords = passwords;
        this.hospitals = hospitals;
        this.memberships = memberships;
        this.auditEvents = auditEvents;
    }

    @Override
    @Transactional
    public void run(String... args) {

        if (username.isBlank() || password.length() < 12) {
            throw new IllegalStateException(
                    "Development Ward ADMIN requires a username and password of at least 12 characters"
            );
        }

        if (hospitalId == null || hospitalId <= 0) {
            throw new IllegalStateException("A valid development hospital ID is required");
        }

        Hospital hospital = hospitals.findByHospitalIdAndStatus(hospitalId, HospitalStatus.APPROVED)
                .orElseThrow(() -> new IllegalStateException("Development hospital must exist and be approved"));
        AuthAccount account = accounts.findByUsername(username).orElseGet(() -> accounts.saveAndFlush(new AuthAccount(
                username, passwords.encode(password), "Ward Test Administrator", "ADMIN", hospitalId)));
        if (!"ADMIN".equals(account.getRole()) || !hospitalId.equals(account.getHospitalId())) {
            throw new IllegalStateException("Existing development account has an unexpected role or hospital ID");
        }
        var existingMembership = memberships.findByAccount_Id(account.getId());
        if (existingMembership.isPresent()) {
            HospitalMembership membership = existingMembership.get();
            if (!membership.getHospital().getId().equals(hospital.getId())
                    || membership.getRole() != MembershipRole.ADMIN) {
                throw new IllegalStateException("Existing development membership has an unexpected hospital or role");
            }
            return;
        }
        Instant now = Instant.now();
        HospitalMembership membership = memberships.save(new HospitalMembership(
                UUID.randomUUID(), account, hospital, MembershipRole.ADMIN, now));
        auditEvents.save(new MembershipAuditEvent(membership, account.getId(), "DEV_BOOTSTRAPPED", now));
    }
}
