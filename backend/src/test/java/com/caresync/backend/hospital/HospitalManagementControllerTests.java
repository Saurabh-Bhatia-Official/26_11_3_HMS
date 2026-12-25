package com.caresync.backend.hospital;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalRegistration;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalOrganizationRepository;
import com.caresync.backend.hospital.repository.HospitalRegistrationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.hospital.repository.HospitalIdAllocationRepository;
import com.caresync.backend.hospital.service.HospitalIdGenerator;
import com.caresync.backend.hospital.service.HospitalManagementService;
import com.caresync.backend.hospital.service.HospitalApiException;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.entity.MembershipStatus;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.security.SecurityAuditEventRepository;
import com.caresync.backend.security.BearerTokenFilter;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Import;
import org.springframework.context.annotation.Primary;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;
import com.caresync.backend.security.SecurityAuditEvent;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.ArgumentMatchers.any;

import java.time.Instant;
import java.time.Duration;
import java.sql.Timestamp;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-test-secret-change-before-deployment-123456789",
        "caresync.hospital.registration.rate-limit.max-attempts=1000",
        "spring.datasource.url=${caresync.test.datasource-url:jdbc:h2:mem:caresync-hospital-module-test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE}"
})
@AutoConfigureMockMvc
@Import(HospitalManagementControllerTests.TestBeans.class)
class HospitalManagementControllerTests {
    @Autowired MockMvc mvc;
    @Autowired HospitalOrganizationRepository organizations;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalRegistrationRepository registrations;
    @Autowired AuthAccountRepository accounts;
    @Autowired RefreshTokenRepository refreshTokens;
    @MockitoSpyBean SecurityAuditEventRepository auditEvents;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired MembershipAuditEventRepository membershipAuditEvents;
    @Autowired MembershipService membershipService;
    @Autowired HospitalManagementService hospitalManagementService;
    @Autowired JdbcTemplate jdbc;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired @Qualifier("hospitalIdGenerator") HospitalIdGenerator databaseSequenceIdGenerator;

    @BeforeEach
    void clearIsolatedTestDatabase() {
        jdbc.update("delete from appointment_events");
        jdbc.update("delete from appointments");
        jdbc.update("delete from doctor_schedule_exceptions");
        jdbc.update("delete from doctor_schedules");
        jdbc.update("delete from doctor_profiles");
        jdbc.update("delete from patients");
        jdbc.update("delete from departments");
        refreshTokens.deleteAll();
        registrations.deleteAll();
        membershipAuditEvents.deleteAll();
        memberships.deleteAll();
        hospitals.deleteAll();
        organizations.deleteAll();
        auditEvents.deleteAll();
        accounts.deleteAll();
        TestBeans.candidateIndex.set(0);
    }

    @Test
    void publicRegistrationStartsPendingAndProvisionsOnlyAfterPlatformApproval() throws Exception {
        String response = mvc.perform(post("/api/v1/hospital-registrations")
                        .contentType(MediaType.APPLICATION_JSON).content(registrationJson("first-admin", "RegistrationPassphrase9!")))
                .andExpect(status().isAccepted())
                .andExpect(jsonPath("$.status").value("PENDING"))
                .andExpect(jsonPath("$.hospitalId").exists())
                .andExpect(jsonPath("$.adminUsername").value("first-admin"))
                .andReturn().getResponse().getContentAsString();

        assertEquals(1, registrations.count());
        assertEquals(1, hospitals.count());
        Hospital hospital = hospitals.findAll().getFirst();
        HospitalRegistration registration = registrations.findAll().getFirst();
        assertEquals(HospitalStatus.PENDING, hospital.getStatus());
        assertNotNull(hospital.getHospitalId());
        assertEquals(HospitalStatus.PENDING, registration.getStatus());
        assertTrue(accounts.findByUsername("first-admin").isEmpty());
        assertTrue(response.contains(registration.getId().toString()));

        // Pending hospital must NOT appear in public login options
        mvc.perform(get("/api/v1/hospitals"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$").isEmpty());

        // Platform Super Admin approves -> provisions HOSPITAL_SUPER_ADMIN account & membership
        String superAdminToken = createTokenAccount("platform-approver", "SUPER_ADMIN", null);
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", registration.getId())
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("APPROVED"));

        // Duplicate approval must return 409 and NOT create duplicate accounts
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", registration.getId())
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isConflict());

        Hospital approvedHospital = hospitals.findById(hospital.getId()).orElseThrow();
        HospitalRegistration approvedReg = registrations.findById(registration.getId()).orElseThrow();
        assertEquals(HospitalStatus.APPROVED, approvedHospital.getStatus());
        assertEquals(HospitalStatus.APPROVED, approvedReg.getStatus());
        assertNull(approvedReg.getAdminPasswordHash());
        assertNotNull(approvedReg.getReviewedByAccountId());
        AuthAccount admin = accounts.findByUsername("first-admin").orElseThrow();
        assertEquals("HOSPITAL_SUPER_ADMIN", admin.getRole());
        assertEquals(approvedHospital.getHospitalId(), admin.getHospitalId());
        assertTrue(passwordEncoder.matches("RegistrationPassphrase9!", admin.getPasswordHash()));
        assertTrue(memberships.findByAccount_Id(admin.getId()).isPresent());
    }

    @Test
    void invalidRegistrationIsRejectedByValidation() throws Exception {
        mvc.perform(post("/api/v1/hospital-registrations")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"\",\"code\":\"X\",\"type\":\"Clinic\",\"adminUsername\":\"ab\",\"adminPassword\":\"short\",\"adminFullName\":\"\"}"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.error").value("Invalid request"));
        assertEquals(0, registrations.count());
    }

    @Test
    void duplicatePendingAdminUsernameIsRejectedWithoutCreatingAnotherHospital() throws Exception {
        mvc.perform(post("/api/v1/hospital-registrations").contentType(MediaType.APPLICATION_JSON)
                        .content(registrationJson("shared-admin", "RegistrationPassphrase9!")))
                .andExpect(status().isAccepted());
        mvc.perform(post("/api/v1/hospital-registrations").contentType(MediaType.APPLICATION_JSON)
                        .content(registrationJson("SHARED-ADMIN", "AnotherPassphrase9!")))
                .andExpect(status().isConflict());
        assertEquals(1, hospitals.count());
        assertEquals(1, registrations.count());
    }

    @Test
    void concurrentDuplicateAdminUsernameSubmissionCreatesOnlyOnePendingRegistration() throws Exception {
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService executor = Executors.newFixedThreadPool(2);
        try {
            Future<Integer> first = executor.submit(() -> submitAfter(start, "racing-admin"));
            Future<Integer> second = executor.submit(() -> submitAfter(start, "RACING-ADMIN"));
            start.countDown();
            int firstStatus = first.get(30, TimeUnit.SECONDS);
            int secondStatus = second.get(30, TimeUnit.SECONDS);
            assertTrue((firstStatus == 202 && secondStatus == 409) || (firstStatus == 409 && secondStatus == 202));
            assertEquals(1, registrations.count());
            assertEquals(1, hospitals.count());
        } finally {
            executor.shutdownNow();
        }
    }

    @Test
    void expiredPendingRegistrationReleasesCredentialsAndWritesLifecycleAudit() throws Exception {
        String id = createLegacyPendingRegistration("expired-admin", "HospitalPassword9!");
        HospitalRegistration pending = registrations.findById(UUID.fromString(id)).orElseThrow();
        UUID hospitalUuid = pending.getHospital().getId();
        Instant expiryTime = pending.getSubmittedAt().plus(Duration.ofHours(168));

        assertEquals(1, hospitalManagementService.expirePendingRegistrations(expiryTime));
        HospitalRegistration expired = registrations.findById(UUID.fromString(id)).orElseThrow();
        assertEquals(HospitalStatus.REJECTED, expired.getStatus());
        assertNull(expired.getAdminPasswordHash());
        assertEquals(HospitalStatus.REJECTED, hospitals.findById(hospitalUuid).orElseThrow().getStatus());
        assertTrue(auditEvents.findAll().stream()
                .anyMatch(event -> "HOSPITAL_REGISTRATION_EXPIRED".equals(event.getEventType())));
        assertEquals(0, hospitalManagementService.expirePendingRegistrations(expiryTime));
    }

    @Test
    void expiredRegistrationCannotBeListedOrApprovedBeforeScheduledCleanup() throws Exception {
        String id = createLegacyPendingRegistration("too-old-admin", "HospitalPassword9!");
        UUID registrationUuid = UUID.fromString(id);
        HospitalRegistration pending = registrations.findById(registrationUuid).orElseThrow();
        Instant submittedTooLongAgo = Instant.now().minus(Duration.ofDays(8));
        jdbc.update("UPDATE hospital_registrations SET submitted_at = ? WHERE registration_uuid = ?",
                Timestamp.from(submittedTooLongAgo), registrationUuid);
        AuthAccount reviewer = accounts.saveAndFlush(new AuthAccount("expiry-reviewer",
                passwordEncoder.encode("StrongPassword9!"), "Central Reviewer", "SUPER_ADMIN", null));
        BearerTokenFilter.AuthPrincipal principal = new BearerTokenFilter.AuthPrincipal(reviewer.getId(),
                reviewer.getUsername(), reviewer.getFullName(), reviewer.getRole(), null);

        assertTrue(hospitalManagementService.pendingRegistrations(principal).isEmpty());
        assertThrows(HospitalApiException.class, () -> hospitalManagementService.approve(registrationUuid, principal));
        HospitalRegistration stillPending = registrations.findById(registrationUuid).orElseThrow();
        assertEquals(HospitalStatus.PENDING, stillPending.getStatus());
        assertNotNull(stillPending.getAdminPasswordHash());

        assertEquals(1, hospitalManagementService.expirePendingRegistrations(Instant.now()));
        HospitalRegistration cleaned = registrations.findById(registrationUuid).orElseThrow();
        assertEquals(HospitalStatus.REJECTED, cleaned.getStatus());
        assertNull(cleaned.getAdminPasswordHash());
        assertEquals(0, accounts.findAll().stream().filter(a -> "too-old-admin".equals(a.getUsername())).count());
    }

    @Test
    void approvalFailureAfterProvisioningRollsBackHospitalAccountMembershipAndAudit() throws Exception {
        String registrationId = createLegacyPendingRegistration("rollback-admin", "HospitalPassword9!");
        HospitalRegistration pending = registrations.findById(UUID.fromString(registrationId)).orElseThrow();
        AuthAccount reviewer = accounts.saveAndFlush(new AuthAccount("rollback-reviewer",
                passwordEncoder.encode("StrongPassword9!"), "Central Reviewer", "SUPER_ADMIN", null));
        doAnswer(invocation -> {
            SecurityAuditEvent event = invocation.getArgument(0);
            if ("HOSPITAL_APPROVED".equals(event.getEventType())) {
                throw new IllegalStateException("Simulated audit persistence failure");
            }
            return invocation.callRealMethod();
        }).when(auditEvents).save(any(SecurityAuditEvent.class));

        assertThrows(IllegalStateException.class, () -> hospitalManagementService.approve(
                UUID.fromString(registrationId), new BearerTokenFilter.AuthPrincipal(reviewer.getId(),
                        reviewer.getUsername(), reviewer.getFullName(), reviewer.getRole(), null)));

        HospitalRegistration afterRollback = registrations.findById(UUID.fromString(registrationId)).orElseThrow();
        assertEquals(HospitalStatus.PENDING, afterRollback.getStatus());
        assertNotNull(afterRollback.getAdminPasswordHash());
        assertEquals(HospitalStatus.PENDING, hospitals.findById(pending.getHospital().getId()).orElseThrow().getStatus());
        assertEquals(0, accounts.findAll().stream().filter(a -> "rollback-admin".equals(a.getUsername())).count());
        assertEquals(0, memberships.count());
        assertTrue(auditEvents.findAll().stream().noneMatch(event -> "HOSPITAL_APPROVED".equals(event.getEventType())));
    }

    @Test
    void approvalIsPlatformAdminOnlyAndAllocatesUniqueTwelveDigitId() throws Exception {
        String firstId = createLegacyPendingRegistration("hospital-admin", "HospitalPassword9!");
        Hospital collision = new Hospital(UUID.randomUUID(), "Existing", "EXIST", "Clinic", null, null,
                null, null, Instant.now());
        collision.approve(123_456_789_012L);
        hospitals.saveAndFlush(collision);

        mvc.perform(get("/api/v1/platform/hospital-registrations"))
                .andExpect(status().isUnauthorized());

        String doctorToken = createTokenAccount("review-doctor", "DOCTOR", 123_456_789_012L);
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", firstId)
                        .header("Authorization", "Bearer " + doctorToken))
                .andExpect(status().isForbidden());
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/reject", firstId)
                        .header("Authorization", "Bearer " + doctorToken))
                .andExpect(status().isForbidden());
        assertEquals(1, accounts.count());
        assertEquals(HospitalStatus.PENDING,
                registrations.findById(UUID.fromString(firstId)).orElseThrow().getStatus());

        String centralToken = createTokenAccount("central-reviewer", "SUPER_ADMIN", null);
        mvc.perform(get("/api/v1/platform/hospital-registrations")
                        .header("Authorization", "Bearer " + centralToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].firstAdminUsername").value("hospital-admin"));
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", firstId)
                        .header("Authorization", "Bearer " + centralToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("123456789013"))
                .andExpect(jsonPath("$.status").value("APPROVED"));
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", firstId)
                        .header("Authorization", "Bearer " + centralToken))
                .andExpect(status().isConflict());

        Hospital approved = hospitals.findAll().stream()
                .filter(hospital -> "North Clinic".equals(hospital.getName())).findFirst().orElseThrow();
        assertNotNull(approved.getId());
        assertEquals(HospitalStatus.APPROVED, approved.getStatus());
        assertEquals(123_456_789_013L, approved.getHospitalId());
        assertTrue(accounts.findByUsername("hospital-admin").isPresent());
        AuthAccount admin = accounts.findByUsername("hospital-admin").orElseThrow();
        assertEquals("HOSPITAL_SUPER_ADMIN", admin.getRole());
        assertEquals(123_456_789_013L, admin.getHospitalId());
        var membership = memberships.findByAccount_Id(admin.getId()).orElseThrow();
        assertEquals(MembershipStatus.ACTIVE, membership.getStatus());
        assertEquals(MembershipRole.HOSPITAL_SUPER_ADMIN, membership.getRole());
        assertEquals(2, memberships.count());
        HospitalRegistration approvedRegistration = registrations.findById(UUID.fromString(firstId)).orElseThrow();
        assertEquals(HospitalStatus.APPROVED, approvedRegistration.getStatus());
        assertNotNull(approvedRegistration.getReviewedAt());
        assertEquals(accounts.findByUsername("central-reviewer").orElseThrow().getId(),
                approvedRegistration.getReviewedByAccountId());
        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"hospital-admin\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"123456789013\"}"))
                .andExpect(status().isOk());
        assertNull(registrations.findAll().stream().filter(r -> r.getId().toString().equals(firstId))
                .findFirst().orElseThrow().getAdminPasswordHash());
        mvc.perform(get("/api/v1/hospitals")).andExpect(status().isOk())
                .andExpect(jsonPath("$[1].hospitalId").value("123456789013"))
                .andExpect(jsonPath("$[1].hospitalUuid").doesNotExist());
    }

    @Test
    void hospitalLoginIgnoresLegacyHospitalIdAndResolvesTheAccountMembership() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Login Clinic", "LC", "Clinic", null, null,
                null, null, Instant.now());
        hospital.approve(456_789_012_345L);
        hospitals.saveAndFlush(hospital);
        Hospital otherHospital = new Hospital(UUID.randomUUID(), "Other Clinic", "OC", "Clinic", null, null,
                null, null, Instant.now());
        otherHospital.approve(456_789_012_346L);
        hospitals.saveAndFlush(otherHospital);
        AuthAccount loginAdmin = accounts.saveAndFlush(new AuthAccount("login-admin", passwordEncoder.encode("HospitalPassword9!"),
                "Hospital Admin", "HOSPITAL_SUPER_ADMIN", 456_789_012_345L));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), loginAdmin, hospital,
                MembershipRole.HOSPITAL_SUPER_ADMIN, Instant.now()));

        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"login-admin\",\"password\":\"HospitalPassword9!\"}"))
                .andExpect(status().isOk());
        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"login-admin\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"456789012346\"}"))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalId")
                        .value(456789012345L))
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalUuid")
                        .value(hospital.getId().toString()));
        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"login-admin\",\"password\":\"HospitalPassword9!\"}"))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalUuid")
                        .value(hospital.getId().toString()));
    }

    @Test
    void hospitalLoginRejectsPendingSuspendedRejectedAndInvalidCredentials() throws Exception {
        Hospital pending = new Hospital(UUID.randomUUID(), "Pending", "P", "Clinic", null, null, null, null, Instant.now());
        hospitals.saveAndFlush(pending);
        Hospital suspended = new Hospital(UUID.randomUUID(), "Suspended", "S", "Clinic", null, null, null, null, Instant.now());
        suspended.approve(456_789_012_345L);
        suspended.suspend();
        hospitals.saveAndFlush(suspended);
        Hospital rejected = new Hospital(UUID.randomUUID(), "Rejected", "R", "Clinic", null, null, null, null, Instant.now());
        rejected.reject();
        hospitals.saveAndFlush(rejected);

        accounts.save(new AuthAccount("pending-admin", passwordEncoder.encode("HospitalPassword9!"),
                "Pending Admin", "HOSPITAL_SUPER_ADMIN", 456_789_012_344L));
        accounts.save(new AuthAccount("suspended-admin", passwordEncoder.encode("HospitalPassword9!"),
                "Suspended Admin", "HOSPITAL_SUPER_ADMIN", 456_789_012_345L));
        accounts.save(new AuthAccount("rejected-admin", passwordEncoder.encode("HospitalPassword9!"),
                "Rejected Admin", "HOSPITAL_SUPER_ADMIN", 456_789_012_346L));

        for (String credentials : new String[] {
                "\"username\":\"pending-admin\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"456789012344\"",
                "\"username\":\"suspended-admin\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"456789012345\"",
                "\"username\":\"rejected-admin\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"456789012346\"",
                "\"username\":\"suspended-admin\",\"password\":\"WrongPassword9!\",\"hospitalId\":\"456789012345\""
        }) {
            mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                            .content("{" + credentials + "}"))
                    .andExpect(status().isUnauthorized());
        }
    }

    @Test
    void hospitalProfileIsResolvedFromAuthenticatedHospitalOnly() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Scoped Clinic", "SC", "Clinic", "1 Main St",
                null, null, null, Instant.now());
        hospital.approve(678_901_234_567L);
        hospitals.saveAndFlush(hospital);
        String hospitalToken = createTokenAccount("scoped-admin", "HOSPITAL_SUPER_ADMIN", 678_901_234_567L);
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + hospitalToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("678901234567"))
                .andExpect(jsonPath("$.name").value("Scoped Clinic"));
        mvc.perform(get("/api/v1/hospitals/me").param("hospitalId", "111111111111")
                        .header("Authorization", "Bearer " + hospitalToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("678901234567"));

        String centralToken = createTokenAccount("central-profile", "SUPER_ADMIN", null);
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + centralToken))
                .andExpect(status().isForbidden());

        hospital.suspend();
        hospitals.saveAndFlush(hospital);
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + hospitalToken))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void hospitalAdministratorCanPartiallyUpdateOnlyTheirHospitalProfile() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Profile Clinic", "PC", "Clinic", "Old address",
                "111", "old@example.test", null, Instant.now());
        hospital.approve(678_901_234_568L);
        hospitals.saveAndFlush(hospital);
        String adminToken = createTokenAccount("profile-admin", "HOSPITAL_ADMIN", hospital.getHospitalId());

        mvc.perform(patch("/api/v1/hospitals/me").header("Authorization", "Bearer " + adminToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Updated Clinic\",\"phone\":\"222\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.name").value("Updated Clinic"))
                .andExpect(jsonPath("$.address").value("Old address"))
                .andExpect(jsonPath("$.phone").value("222"))
                .andExpect(jsonPath("$.email").value("old@example.test"));

        mvc.perform(patch("/api/v1/hospitals/me").header("Authorization", "Bearer " + adminToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"address\":\"  \",\"email\":null}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.address").doesNotExist());

        Hospital persisted = hospitals.findById(hospital.getId()).orElseThrow();
        assertEquals("Updated Clinic", persisted.getName());
        assertNull(persisted.getAddress());
        assertEquals("222", persisted.getPhone());
        assertEquals("old@example.test", persisted.getEmail());
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + adminToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("678901234568"))
                .andExpect(jsonPath("$.email").value("old@example.test"));
    }

    @Test
    void hospitalProfileUpdateRejectsInvalidOrUnauthorizedRequests() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Profile Validation Clinic", "PVC", "Clinic", null,
                null, null, null, Instant.now());
        hospital.approve(678_901_234_569L);
        hospitals.saveAndFlush(hospital);
        String adminToken = createTokenAccount("profile-validation-admin", "ADMIN", hospital.getHospitalId());
        String doctorToken = createTokenAccount("profile-validation-doctor", "DOCTOR", hospital.getHospitalId());
        String superAdminToken = createTokenAccount("profile-validation-platform", "SUPER_ADMIN", null);

        for (String body : new String[] {"{}", "{\"name\":\"   \"}", "{\"email\":\"not-an-email\"}"}) {
            mvc.perform(patch("/api/v1/hospitals/me").header("Authorization", "Bearer " + adminToken)
                            .contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest());
        }
        mvc.perform(patch("/api/v1/hospitals/me").header("Authorization", "Bearer " + doctorToken)
                        .contentType(MediaType.APPLICATION_JSON).content("{\"name\":\"Unauthorized\"}"))
                .andExpect(status().isForbidden());
        mvc.perform(patch("/api/v1/hospitals/me").header("Authorization", "Bearer " + superAdminToken)
                        .contentType(MediaType.APPLICATION_JSON).content("{\"name\":\"Unauthorized\"}"))
                .andExpect(status().isForbidden());
        mvc.perform(patch("/api/v1/hospitals/me").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Unauthenticated\"}"))
                .andExpect(status().isUnauthorized());
        assertEquals("Profile Validation Clinic", hospitals.findById(hospital.getId()).orElseThrow().getName());
    }

    @Test
    void profileReadAndUpdateRemainBoundToAuthenticatedHospital() throws Exception {
        Hospital owner = new Hospital(UUID.randomUUID(), "Owner Clinic", "OWN", "Clinic", null,
                null, null, null, Instant.now());
        owner.approve(678_901_234_570L);
        hospitals.saveAndFlush(owner);
        Hospital other = new Hospital(UUID.randomUUID(), "Other Clinic", "OTH", "Clinic", null,
                null, null, null, Instant.now());
        other.approve(678_901_234_571L);
        hospitals.saveAndFlush(other);
        String ownerToken = createTokenAccount("profile-owner", "HOSPITAL_SUPER_ADMIN", owner.getHospitalId());
        String otherToken = createTokenAccount("profile-other", "HOSPITAL_ADMIN", other.getHospitalId());

        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + otherToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("678901234571"))
                .andExpect(jsonPath("$.name").value("Other Clinic"));
        mvc.perform(patch("/api/v1/hospitals/me").header("Authorization", "Bearer " + otherToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Updated Other\",\"hospitalId\":\"678901234570\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("678901234571"))
                .andExpect(jsonPath("$.name").value("Updated Other"));
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + ownerToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("678901234570"))
                .andExpect(jsonPath("$.name").value("Owner Clinic"));
        assertEquals("Owner Clinic", hospitals.findById(owner.getId()).orElseThrow().getName());
    }

    @Test
    void membershiplessLegacyAccountCannotStartAHospitalSession() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Legacy Clinic", "LEG", "Clinic", null, null,
                null, null, Instant.now());
        hospital.approve(678_901_234_567L);
        hospitals.saveAndFlush(hospital);
        accounts.saveAndFlush(new AuthAccount("legacy-hospital-user", passwordEncoder.encode("HospitalPassword9!"),
                "Legacy User", "DOCTOR", 678_901_234_567L));
        assertTrue(membershipService.resolveActiveContext(
                accounts.findByUsername("legacy-hospital-user").orElseThrow().getId(), 678_901_234_567L).isEmpty());

        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"legacy-hospital-user\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"678901234567\"}"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void revokedMembershipInvalidatesRefreshAndTenantContext() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Membership Clinic", "MEM", "Clinic", null, null,
                null, null, Instant.now());
        hospital.approve(789_012_345_678L);
        hospitals.saveAndFlush(hospital);
        String adminToken = createTokenAccount("membership-admin", "HOSPITAL_SUPER_ADMIN", 789_012_345_678L);
        AuthAccount employee = accounts.saveAndFlush(new AuthAccount("membership-doctor", passwordEncoder.encode("HospitalPassword9!"),
                "Doctor", "DOCTOR", 789_012_345_678L));
        HospitalMembership employeeMembership = memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), employee,
                hospital, MembershipRole.DOCTOR, Instant.now()));
        Hospital otherHospital = new Hospital(UUID.randomUUID(), "Other Membership Clinic", "OTH", "Clinic", null, null,
                null, null, Instant.now());
        otherHospital.approve(789_012_345_679L);
        hospitals.saveAndFlush(otherHospital);
        assertTrue(membershipService.resolveActiveContext(employee.getId(), otherHospital.getHospitalId()).isEmpty());
        String login = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"membership-doctor\",\"password\":\"HospitalPassword9!\",\"hospitalId\":\"789012345678\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        var json = new tools.jackson.databind.ObjectMapper().readTree(login);
        String accessToken = json.path("accessToken").asText();
        String refreshToken = json.path("refreshToken").asText();

        membershipService.changeStatus(accounts.findByUsername("membership-admin").orElseThrow().getId(),
                employeeMembership.getId(), MembershipStatus.REVOKED);

        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + accessToken))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + refreshToken + "\"}"))
                .andExpect(status().isUnauthorized());
        assertTrue(!adminToken.isBlank());
    }

    @Test
    void refreshRotationAndLogoutRevokeAccessForTheSessionFamily() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Session Clinic", "SC", "Clinic", null, null,
                null, null, Instant.now());
        hospital.approve(789_012_345_678L);
        hospitals.saveAndFlush(hospital);
        saveHospitalMember("session-admin", "HOSPITAL_SUPER_ADMIN", hospital);
        String loginBody = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"session-admin\",\"password\":\"StrongPassword9!\",\"hospitalId\":\"789012345678\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        var mapper = new tools.jackson.databind.ObjectMapper();
        var loginJson = mapper.readTree(loginBody);
        String access = loginJson.path("accessToken").asText();
        String originalRefresh = loginJson.path("refreshToken").asText();

        String rotatedBody = mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + originalRefresh + "\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        var rotatedJson = mapper.readTree(rotatedBody);
        String rotatedAccess = rotatedJson.path("accessToken").asText();
        String rotatedRefresh = rotatedJson.path("refreshToken").asText();
        assertTrue(!originalRefresh.equals(rotatedRefresh));
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + rotatedAccess))
                .andExpect(status().isOk());

        mvc.perform(post("/api/auth/logout").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + rotatedRefresh + "\"}"))
                .andExpect(status().isNoContent());
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + rotatedAccess))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + rotatedRefresh + "\"}"))
                .andExpect(status().isUnauthorized());
        assertTrue(!access.isBlank());
    }

    @Test
    void refreshRejectsAndRevokesFamilyWhenHospitalIsSuspended() throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "Suspension Clinic", "SC", "Clinic", null, null,
                null, null, Instant.now());
        hospital.approve(789_012_345_678L);
        hospitals.saveAndFlush(hospital);
        saveHospitalMember("suspended-session", "HOSPITAL_SUPER_ADMIN", hospital);
        String loginBody = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"suspended-session\",\"password\":\"StrongPassword9!\",\"hospitalId\":\"789012345678\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        String refresh = new tools.jackson.databind.ObjectMapper().readTree(loginBody).path("refreshToken").asText();

        hospital.suspend();
        hospitals.saveAndFlush(hospital);
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + refresh + "\"}"))
                .andExpect(status().isUnauthorized());
        assertTrue(refreshTokens.findAll().stream().noneMatch(token -> !token.isRevoked()));
    }

    @Test
    void exhaustedHospitalIdCollisionsReturnSafeUnavailableResponse() throws Exception {
        for (int index = 0; index < 32; index++) {
            long id = 123_456_789_012L + index;
            Hospital existing = new Hospital(UUID.randomUUID(), "Existing " + id, "EX" + id, "Clinic",
                    null, null, null, null, Instant.now());
            existing.approve(id);
            hospitals.saveAndFlush(existing);
        }
        mvc.perform(post("/api/v1/hospital-registrations").contentType(MediaType.APPLICATION_JSON)
                        .content(registrationJson("exhausted-id-admin", "HospitalPassword9!")))
                .andExpect(status().isServiceUnavailable())
                .andExpect(jsonPath("$.error").value("Hospital ID allocation is temporarily unavailable"));
        assertEquals(0, registrations.count());
        assertEquals(32, hospitals.count());
        assertTrue(accounts.findByUsername("exhausted-id-admin").isEmpty());
    }

    @Test
    void concurrentApprovalsReceiveDistinctTwelveDigitIds() throws Exception {
        String first = createLegacyPendingRegistration("concurrent-admin-one", "HospitalPassword9!");
        String second = createLegacyPendingRegistration("concurrent-admin-two", "HospitalPassword9!");
        String centralToken = createTokenAccount("concurrent-reviewer", "SUPER_ADMIN", null);
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService executor = Executors.newFixedThreadPool(2);
        try {
            Future<String> firstResponse = executor.submit(() -> approveAfter(start, first, centralToken));
            Future<String> secondResponse = executor.submit(() -> approveAfter(start, second, centralToken));
            start.countDown();
            String firstId = firstResponse.get(30, TimeUnit.SECONDS);
            String secondId = secondResponse.get(30, TimeUnit.SECONDS);
            assertTrue(firstId.matches("[0-9]{12}"));
            assertTrue(secondId.matches("[0-9]{12}"));
            assertTrue(!firstId.equals(secondId));
        } finally {
            executor.shutdownNow();
        }
    }

    @Test
    void databaseSequenceAllocatesDistinctIdsConcurrently() throws Exception {
        ExecutorService executor = Executors.newFixedThreadPool(4);
        try {
            var candidates = java.util.stream.IntStream.range(0, 8)
                    .mapToObj(index -> executor.submit(databaseSequenceIdGenerator::nextCandidate))
                    .map(future -> {
                        try {
                            return future.get(20, TimeUnit.SECONDS);
                        } catch (Exception exception) {
                            throw new AssertionError("Hospital ID sequence allocation failed", exception);
                        }
                    })
                    .toList();
            assertEquals(8, candidates.stream().distinct().count());
            assertTrue(candidates.stream().allMatch(id -> id >= 100_000_000_000L && id <= 999_999_999_999L));
        } finally {
            executor.shutdownNow();
        }
    }

    private String approveAfter(CountDownLatch start, String registrationId, String token) throws Exception {
        if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Approval test did not start");
        String body = mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", registrationId)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return new tools.jackson.databind.ObjectMapper().readTree(body).path("hospitalId").asText();
    }

    @Test
    void rejectedRegistrationDoesNotProvisionAccountOrAppearInLoginOptions() throws Exception {
        String registrationId = createLegacyPendingRegistration("rejected-admin", "HospitalPassword9!");
        String centralToken = createTokenAccount("central-reviewer", "SUPER_ADMIN", null);

        // Missing rejection reason must fail validation
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/reject", registrationId)
                        .header("Authorization", "Bearer " + centralToken))
                .andExpect(status().isBadRequest());

        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/reject", registrationId)
                        .header("Authorization", "Bearer " + centralToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"reason\":\"Missing valid license documentation\"}"))
                .andExpect(status().isNoContent());
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/reject", registrationId)
                        .header("Authorization", "Bearer " + centralToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"reason\":\"Duplicate rejection attempt\"}"))
                .andExpect(status().isConflict());

        assertEquals(0, accounts.findAll().stream().filter(a -> "rejected-admin".equals(a.getUsername())).count());
        assertEquals(HospitalStatus.REJECTED, hospitals.findAll().getFirst().getStatus());
        HospitalRegistration reviewed = registrations.findById(UUID.fromString(registrationId)).orElseThrow();
        assertNull(reviewed.getAdminPasswordHash());
        assertEquals(HospitalStatus.REJECTED, reviewed.getStatus());
        assertEquals("Missing valid license documentation", reviewed.getRejectionReason());
        assertNotNull(reviewed.getReviewedAt());
        assertEquals(accounts.findByUsername("central-reviewer").orElseThrow().getId(), reviewed.getReviewedByAccountId());
        mvc.perform(get("/api/v1/hospitals")).andExpect(status().isOk()).andExpect(jsonPath("$").isEmpty());
    }

    @Test
    void platformHospitalListingAndDetailsAreSuperAdminOnlyAndExcludeTaxData() throws Exception {
        String pendingId = createLegacyPendingRegistration("platform-list-pending", "HospitalPassword9!");
        Hospital approved = new Hospital(UUID.randomUUID(), "Approved Platform Clinic", "APC", "Clinic",
                "2 Main St", "555-0100", "ops@example.test", "SENSITIVE-TAX-ID", Instant.now());
        approved.approve(456_789_012_347L);
        hospitals.saveAndFlush(approved);

        String superAdminToken = createTokenAccount("platform-hospital-reader", "SUPER_ADMIN", null);
        mvc.perform(get("/api/v1/platform/hospitals?page=0&size=10")
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(2))
                .andExpect(jsonPath("$.items[0].hospitalUuid").exists())
                .andExpect(jsonPath("$.items[0].taxId").doesNotExist());
        mvc.perform(get("/api/v1/platform/hospitals?status=APPROVED")
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(1))
                .andExpect(jsonPath("$.items[0].hospitalId").value("456789012347"));
        mvc.perform(get("/api/v1/platform/hospitals?status=UNKNOWN")
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/platform/hospitals?size=101")
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/platform/hospitals/{id}", approved.getId())
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalUuid").value(approved.getId().toString()))
                .andExpect(jsonPath("$.status").value("APPROVED"))
                .andExpect(jsonPath("$.email").value("ops@example.test"))
                .andExpect(jsonPath("$.taxId").doesNotExist());
        mvc.perform(get("/api/v1/platform/hospitals/{id}", UUID.randomUUID())
                        .header("Authorization", "Bearer " + superAdminToken))
                .andExpect(status().isNotFound());

        String hospitalAdminToken = createTokenAccount("platform-hospital-denied", "HOSPITAL_ADMIN",
                approved.getHospitalId());
        mvc.perform(get("/api/v1/platform/hospitals").header("Authorization", "Bearer " + hospitalAdminToken))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/v1/platform/hospitals/{id}", approved.getId())
                        .header("Authorization", "Bearer " + hospitalAdminToken))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/v1/platform/hospitals"))
                .andExpect(status().isUnauthorized());
        assertNotNull(registrations.findById(UUID.fromString(pendingId)).orElseThrow());
    }

    @Test
    void hospitalRegistrationRejectsUnknownTimeZone() throws Exception {
        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Invalid Zone Hospital","code":"IZH-1","type":"Clinic","timeZone":"Mars/Olympus"}
                                """))
                .andExpect(status().isBadRequest());
        assertEquals(0, hospitals.count());
        assertEquals(0, registrations.count());
    }

    @Test
    void twoStepRegistrationGeneratesTwelveDigitIdAndProvisionsSoleSuperAdmin() throws Exception {
        String step1Body = mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Sunrise Care\",\"code\":\"SUN-1\",\"type\":\"General Hospital\",\"address\":\"10 Main Rd\",\"email\":\"ops@sunrise.test\",\"timeZone\":\"Asia/Kolkata\"}"))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.hospitalId").value(org.hamcrest.Matchers.matchesPattern("[0-9]{12}")))
                .andExpect(jsonPath("$.status").value("PENDING"))
                .andExpect(jsonPath("$.timeZone").value("Asia/Kolkata"))
                .andExpect(jsonPath("$.setupToken").isNotEmpty())
                .andReturn().getResponse().getContentAsString();

        var step1Json = new tools.jackson.databind.ObjectMapper().readTree(step1Body);
        String hospitalId = step1Json.path("hospitalId").asText();
        String setupToken = step1Json.path("setupToken").asText();
        Hospital persisted = hospitals.findByHospitalIdAndStatus(Long.parseLong(hospitalId), HospitalStatus.PENDING)
                .orElseThrow();
        assertEquals("Asia/Kolkata", persisted.getTimeZone());

        // Unauthorized claim with wrong setup token is rejected
        mvc.perform(post("/api/v1/hospital-registrations/{hospitalId}/super-admin", hospitalId)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"setupToken":"wrong-token","adminUsername":"hijacker","adminPassword":"StrongPassword12!","adminFullName":"Hijacker","roleAccounts":[{"username":"hijack-ops","password":"AdminPassword12!","role":"HOSPITAL_ADMIN"},{"username":"hijack-doc","password":"DoctorPassword12!","role":"DOCTOR"},{"username":"hijack-nurse","password":"NursePassword12!","role":"NURSE"},{"username":"hijack-staff","password":"StaffPassword12!","role":"STAFF"}]}
                                """))
                .andExpect(status().isForbidden());
        assertTrue(accounts.findByUsername("hijacker").isEmpty());

        // Valid initial Super Admin setup stores credentials as PENDING awaiting Platform Super Admin approval
        String step2Body = mvc.perform(post("/api/v1/hospital-registrations/{hospitalId}/super-admin", hospitalId)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"setupToken":"%s","adminUsername":"sunrise-admin","adminPassword":"StrongPassword12!","adminFullName":"Dr. Sunrise","roleAccounts":[{"username":"sunrise-ops","password":"AdminPassword12!","role":"HOSPITAL_ADMIN"},{"username":"sunrise-doctor","password":"DoctorPassword12!","role":"DOCTOR"},{"username":"sunrise-nurse","password":"NursePassword12!","role":"NURSE"},{"username":"sunrise-staff","password":"StaffPassword12!","role":"STAFF"}]}
                                """.formatted(setupToken)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.status").value("PENDING"))
                .andExpect(jsonPath("$.hospitalId").value(hospitalId))
                .andExpect(jsonPath("$.adminUsername").value("sunrise-admin"))
                .andReturn().getResponse().getContentAsString();

        String regId = new tools.jackson.databind.ObjectMapper().readTree(step2Body).path("registrationId").asText();
        assertTrue(accounts.findByUsername("sunrise-admin").isEmpty());

        // Platform Super Admin approves -> provisions HOSPITAL_SUPER_ADMIN and all 4 starter role accounts
        String approverToken = createTokenAccount("two-step-approver", "SUPER_ADMIN", null);
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", regId)
                        .header("Authorization", "Bearer " + approverToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("APPROVED"));

        persisted = hospitals.findByHospitalIdAndStatus(Long.parseLong(hospitalId), HospitalStatus.APPROVED)
                .orElseThrow();

        AuthAccount admin = accounts.findByUsername("sunrise-admin").orElseThrow();
        assertEquals("HOSPITAL_SUPER_ADMIN", admin.getRole());
        assertEquals(persisted.getHospitalId(), admin.getHospitalId());
        var membership = memberships.findByAccount_Id(admin.getId()).orElseThrow();
        assertEquals(persisted.getId(), membership.getHospital().getId());
        assertEquals(MembershipRole.HOSPITAL_SUPER_ADMIN, membership.getRole());
        for (var starter : java.util.Map.of(
                "sunrise-ops", MembershipRole.HOSPITAL_ADMIN,
                "sunrise-doctor", MembershipRole.DOCTOR,
                "sunrise-nurse", MembershipRole.NURSE,
                "sunrise-staff", MembershipRole.STAFF).entrySet()) {
            AuthAccount roleAccount = accounts.findByUsername(starter.getKey()).orElseThrow();
            assertEquals(starter.getValue().name(), roleAccount.getRole());
            assertEquals(persisted.getHospitalId(), roleAccount.getHospitalId());
            assertEquals(starter.getValue(), memberships.findByAccount_Id(roleAccount.getId()).orElseThrow().getRole());
        }

        // Duplicate initial Super Admin creation is rejected
        mvc.perform(post("/api/v1/hospital-registrations/{hospitalId}/super-admin", hospitalId)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"setupToken":"%s","adminUsername":"second-admin","adminPassword":"StrongPassword12!","adminFullName":"Second Admin","roleAccounts":[{"username":"second-ops","password":"AdminPassword12!","role":"HOSPITAL_ADMIN"},{"username":"second-doc","password":"DoctorPassword12!","role":"DOCTOR"},{"username":"second-nurse","password":"NursePassword12!","role":"NURSE"},{"username":"second-staff","password":"StaffPassword12!","role":"STAFF"}]}
                                """.formatted(setupToken)))
                .andExpect(status().isConflict());
        assertTrue(accounts.findByUsername("second-admin").isEmpty());

        // Hospital Super Admin uses normal Hospital ID login and profile update preserves Hospital ID
        String loginRes = mvc.perform(post("/api/auth/hospital-id-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"%s","username":"sunrise-admin","password":"StrongPassword12!","loginType":"USER"}
                                """.formatted(hospitalId)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.user.hospitalId").value(Long.parseLong(hospitalId)))
                .andReturn().getResponse().getContentAsString();
        String token = new tools.jackson.databind.ObjectMapper().readTree(loginRes).path("accessToken").asText();

        mvc.perform(patch("/api/v1/hospitals/me")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Sunrise Care Updated\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value(hospitalId))
                .andExpect(jsonPath("$.name").value("Sunrise Care Updated"))
                .andExpect(jsonPath("$.status").value("APPROVED"));
    }

    @Test
    void concurrentTwoStepHospitalRegistrationsProduceUniqueTwelveDigitIds() throws Exception {
        int count = 4;
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService executor = Executors.newFixedThreadPool(count);
        try {
            java.util.List<Future<String>> futures = new java.util.ArrayList<>();
            for (int i = 0; i < count; i++) {
                final int idx = i;
                futures.add(executor.submit(() -> {
                    if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Not started");
                    String body = mvc.perform(post("/api/v1/hospital-registrations/hospital")
                                    .contentType(MediaType.APPLICATION_JSON)
                                    .content("""
                                            {"name":"Concurrent %d","code":"C-%d","type":"Clinic","timeZone":"Asia/Kolkata"}
                                            """.formatted(idx, idx)))
                            .andExpect(status().isCreated())
                            .andReturn().getResponse().getContentAsString();
                    return new tools.jackson.databind.ObjectMapper().readTree(body).path("hospitalId").asText();
                }));
            }
            start.countDown();
            java.util.Set<String> ids = new java.util.HashSet<>();
            for (Future<String> future : futures) {
                String id = future.get(30, TimeUnit.SECONDS);
                assertTrue(id.matches("[0-9]{12}"));
                ids.add(id);
            }
            assertEquals(count, ids.size());
        } finally {
            executor.shutdownNow();
        }
    }

    private String createLegacyPendingRegistration(String username, String password) {
        Instant now = Instant.now();
        String suffix = UUID.randomUUID().toString();
        Hospital hospital = hospitals.saveAndFlush(new Hospital(UUID.randomUUID(), "North Clinic", "NC-" + suffix,
                "Clinic", "1 Health Way", "+1 555 123 4567", "north@example.test", "TAX-123", now));
        HospitalRegistration registration = registrations.saveAndFlush(new HospitalRegistration(UUID.randomUUID(),
                hospital, username, "Hospital Admin", passwordEncoder.encode(password), now));
        return registration.getId().toString();
    }


    private int submitAfter(CountDownLatch start, String username) throws Exception {
        if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Registration test did not start");
        return mvc.perform(post("/api/v1/hospital-registrations").contentType(MediaType.APPLICATION_JSON)
                        .content(registrationJson(username, "HospitalPassword9!")))
                .andReturn().getResponse().getStatus();
    }

    private String createTokenAccount(String username, String role, Long hospitalId) {
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username, passwordEncoder.encode("StrongPassword9!"),
                "Test Account", role, hospitalId));
        if (hospitalId != null) {
            Hospital hospital = hospitals.findByHospitalIdAndStatus(hospitalId, HospitalStatus.APPROVED).orElseThrow();
            memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital,
                    MembershipRole.valueOf(role), Instant.now()));
        }
        // The normal login API produces the same signed JWT and loads authoritative account state.
        try {
            boolean isSuperAdmin = "SUPER_ADMIN".equals(role);
            String path = isSuperAdmin ? "/api/auth/hospital-id-login" : "/api/auth/hospital-login";
            java.util.Map<String, String> loginBody = new java.util.HashMap<>();
            loginBody.put("username", username);
            loginBody.put("password", "StrongPassword9!");
            if (isSuperAdmin) {
                loginBody.put("loginType", "SUPER_ADMIN");
            } else if (hospitalId != null) {
                loginBody.put("hospitalId", Long.toString(hospitalId));
            }
            String response = mvc.perform(post(path).contentType(MediaType.APPLICATION_JSON)
                            .content(new tools.jackson.databind.ObjectMapper().writeValueAsString(loginBody)))
                    .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
            return new tools.jackson.databind.ObjectMapper().readTree(response).path("accessToken").asText();
        } catch (Exception exception) {
            throw new AssertionError("Test account could not obtain an access token: " + account.getId(), exception);
        }
    }

    private AuthAccount saveHospitalMember(String username, String role, Hospital hospital) {
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username,
                passwordEncoder.encode("StrongPassword9!"), "Test Account", role, hospital.getHospitalId()));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital,
                MembershipRole.valueOf(role), Instant.now()));
        return account;
    }

    private static String registrationJson(String username, String password) {
        return """
                {"name":"North Clinic","code":"NC-1","type":"Clinic","address":"1 Health Way",
                 "phone":"+1 555 123 4567","email":"north@example.test","taxId":"TAX-123",
                 "adminUsername":"%s","adminPassword":"%s","adminFullName":"Hospital Admin"}
                """.formatted(username, password);
    }

    @TestConfiguration(proxyBeanMethods = false)
    static class TestBeans {
        static final AtomicInteger candidateIndex = new AtomicInteger();

        @Bean
        @Primary
        HospitalIdGenerator deterministicHospitalIdGenerator(HospitalIdAllocationRepository allocations) {
            return new HospitalIdGenerator(allocations) {
                @Override
                public long nextCandidate() {
                    return 123_456_789_012L + candidateIndex.getAndIncrement();
                }
            };
        }
    }
}
