package com.caresync.backend.security;

import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.repository.HospitalRegistrationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.patient.repository.PatientRepository;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-test-secret-change-before-deployment-123456789",
        "caresync.security.cors.allowed-origins=https://client.caresync.test",
        "caresync.security.cors.allow-localhost-any-port=true"
})
@AutoConfigureMockMvc
class AuthControllerTests {
    private static final long TEST_HOSPITAL_ID = 123_456_789_042L;
    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalRegistrationRepository registrations;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired MembershipAuditEventRepository membershipAuditEvents;
    @Autowired PatientRepository patients;
    @Autowired RefreshTokenRepository refreshTokens;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired SecurityAuditEventRepository auditEvents;
    @Autowired JwtEncoder jwtEncoder;
    @Autowired JwtDecoder jwtDecoder;
    @Autowired AuthService authService;
    @Autowired JdbcTemplate jdbc;
    @Autowired RefreshTokenCleanupJob cleanupJob;

    @BeforeEach
    void prepareAccount() {
        jdbc.update("delete from appointment_events");
        jdbc.update("delete from appointments");
        jdbc.update("delete from doctor_schedule_exceptions");
        jdbc.update("delete from doctor_schedules");
        jdbc.update("delete from doctor_profiles");
        refreshTokens.deleteAll();
        membershipAuditEvents.deleteAll();
        memberships.deleteAll();
        patients.deleteAll();
        jdbc.update("delete from departments");
        registrations.deleteAll();
        auditEvents.deleteAll();
        hospitals.deleteAll();
        accounts.deleteAll();
        Hospital activeHospital = new Hospital(java.util.UUID.randomUUID(), "Auth Test Hospital", "AUTH-TEST",
                "Clinic", null, null, null, null, Instant.now());
        activeHospital.approve(TEST_HOSPITAL_ID);
        hospitals.saveAndFlush(activeHospital);
        AuthAccount doctor = accounts.saveAndFlush(new AuthAccount("doctor1", passwordEncoder.encode("CorrectHorseBattery9!"),
                "Test Doctor", "DOCTOR", TEST_HOSPITAL_ID));
        memberships.saveAndFlush(new HospitalMembership(java.util.UUID.randomUUID(), doctor,
                activeHospital, MembershipRole.DOCTOR, Instant.now()));
    }

    @Test
    void protectedEndpointRejectsAnonymousAndAcceptsValidAccessToken() throws Exception {
        mvc.perform(get("/api/auth/me")).andExpect(status().isUnauthorized());
        JsonNode tokens = login("doctor1", "CorrectHorseBattery9!");
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + tokens.path("accessToken").asText()))
                .andExpect(status().isOk());
    }

    @Test
    void staffCanReadOwnProfileButHasNoUnassignedOperationalApiPermission() throws Exception {
        AuthAccount staff = accounts.saveAndFlush(new AuthAccount("staff1",
                passwordEncoder.encode("StaffPassword9!"), "Test Staff", "STAFF", TEST_HOSPITAL_ID));
        Hospital hospital = hospitals.findByHospitalIdAndStatus(TEST_HOSPITAL_ID,
                com.caresync.backend.hospital.entity.HospitalStatus.APPROVED).orElseThrow();
        memberships.saveAndFlush(new HospitalMembership(java.util.UUID.randomUUID(), staff,
                hospital, MembershipRole.STAFF, Instant.now()));

        JsonNode tokens = login("staff1", "StaffPassword9!");
        String authorization = "Bearer " + tokens.path("accessToken").asText();

        mvc.perform(get("/api/auth/me").header("Authorization", authorization))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/patients").header("Authorization", authorization))
                .andExpect(status().isForbidden());
    }

    @Test
    void badPasswordIsGenericAndAccountLocksAfterFiveFailures() throws Exception {
        for (int i = 0; i < 5; i++) loginStatus("doctor1", "wrong-password", 401);
        loginStatus("doctor1", "CorrectHorseBattery9!", 401);
    }

    @Test
    void legacyCredentialsOnlyLoginRejectsPlatformAdminAndStrictPlatformLoginAcceptsIt() throws Exception {
        loginStatus("doctor1", "CorrectHorseBattery9!", 200);
        accounts.save(new AuthAccount("platform-admin", passwordEncoder.encode("CentralPassword9!"),
                "Platform Admin", "SUPER_ADMIN", null));

        // The generic/normal login endpoint must never authenticate platform admins.
        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of(
                                "username", "platform-admin", "password", "CentralPassword9!"))))
                .andExpect(status().isUnauthorized());

        // Only the dedicated platform login mode can authenticate SUPER_ADMIN.
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of(
                                "username", "platform-admin", "password", "CentralPassword9!",
                                "loginType", "SUPER_ADMIN"))))
                .andExpect(status().isOk());

        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of(
                                "username", "platform-admin", "password", "CentralPassword9!",
                                "hospitalId", Long.toString(TEST_HOSPITAL_ID)))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void hospitalSessionRequiresAnActiveMembershipForLoginAccessAndRefresh() throws Exception {
        accounts.saveAndFlush(new AuthAccount("orphan", passwordEncoder.encode("CorrectHorseBattery9!"),
                "Unlinked Account", "DOCTOR", TEST_HOSPITAL_ID));
        loginStatus("orphan", "CorrectHorseBattery9!", 401);

        JsonNode tokens = login("doctor1", "CorrectHorseBattery9!");
        HospitalMembership membership = memberships.findByAccount_Id(
                accounts.findByUsername("doctor1").orElseThrow().getId()).orElseThrow();
        membership.deactivate(Instant.now());
        memberships.saveAndFlush(membership);

        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + tokens.path("accessToken").asText()))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", tokens.path("refreshToken").asText()))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void hospitalLoginNeedsOnlyCredentialsAndTokenTenantComesFromMembershipUuid() throws Exception {
        Hospital hospital = hospitals.findByHospitalIdAndStatus(TEST_HOSPITAL_ID,
                com.caresync.backend.hospital.entity.HospitalStatus.APPROVED).orElseThrow();
        HospitalMembership membership = memberships.findByAccount_Id(
                accounts.findByUsername("doctor1").orElseThrow().getId()).orElseThrow();

        JsonNode response = mapper.readTree(mvc.perform(post("/api/auth/hospital-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"doctor1\",\"password\":\"CorrectHorseBattery9!\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString());

        var jwt = jwtDecoder.decode(response.path("accessToken").asText());
        assertEquals(hospital.getId().toString(), jwt.getClaimAsString("hospitalUuid"));
        assertEquals(membership.getId().toString(), jwt.getClaimAsString("membershipId"));
        assertEquals(hospital.getId().toString(), response.path("user").path("hospitalUuid").asText());
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + response.path("accessToken").asText()))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.hospitalUuid")
                        .value(hospital.getId().toString()));

        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"doctor1\",\"password\":\"CorrectHorseBattery9!\"}"))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.role")
                        .value("DOCTOR"));
    }

    @Test
    void emailShapedRegisteredUsernameCanAuthenticateWithoutPublicHospitalId() throws Exception {
        Hospital hospital = hospitals.findByHospitalIdAndStatus(TEST_HOSPITAL_ID,
                com.caresync.backend.hospital.entity.HospitalStatus.APPROVED).orElseThrow();
        AuthAccount emailUsername = accounts.saveAndFlush(new AuthAccount("doctor@example.test",
                passwordEncoder.encode("CorrectHorseBattery9!"), "Email User", "DOCTOR", TEST_HOSPITAL_ID));
        memberships.saveAndFlush(new HospitalMembership(java.util.UUID.randomUUID(), emailUsername, hospital,
                MembershipRole.DOCTOR, Instant.now()));

        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"doctor@example.test\",\"password\":\"CorrectHorseBattery9!\"}"))
                .andExpect(status().isOk());
    }

    @Test
    void existingMembershipConstraintRejectsMultipleHospitalAssignmentsForOneAccount() {
        Hospital otherHospital = new Hospital(java.util.UUID.randomUUID(), "Second Auth Hospital", "AUTH-2",
                "Clinic", null, null, null, null, Instant.now());
        otherHospital.approve(123_456_789_043L);
        hospitals.saveAndFlush(otherHospital);
        AuthAccount account = accounts.findByUsername("doctor1").orElseThrow();

        org.junit.jupiter.api.Assertions.assertThrows(DataIntegrityViolationException.class,
                () -> memberships.saveAndFlush(new HospitalMembership(java.util.UUID.randomUUID(), account,
                        otherHospital, MembershipRole.DOCTOR, Instant.now())));
    }

    @Test
    void inactiveHospitalInvalidatesExistingAccessAndRefreshSessions() throws Exception {
        JsonNode tokens = login("doctor1", "CorrectHorseBattery9!");
        Hospital hospital = hospitals.findByHospitalIdAndStatus(TEST_HOSPITAL_ID,
                com.caresync.backend.hospital.entity.HospitalStatus.APPROVED).orElseThrow();
        hospital.suspend();
        hospitals.saveAndFlush(hospital);

        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + tokens.path("accessToken").asText()))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", tokens.path("refreshToken").asText()))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void refreshRotatesTokenAndLogoutRevokesRenewal() throws Exception {
        JsonNode initial = login("doctor1", "CorrectHorseBattery9!");
        String firstRefresh = initial.path("refreshToken").asText();
        JsonNode rotated = mapper.readTree(mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", firstRefresh))))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString());

        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", firstRefresh))))
                .andExpect(status().isUnauthorized());

        String secondRefresh = rotated.path("refreshToken").asText();
        mvc.perform(post("/api/auth/logout").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", secondRefresh))))
                .andExpect(status().isNoContent());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", secondRefresh))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void malformedLoginRequestIsRejected() throws Exception {
        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON).content("{}"))
                .andExpect(status().isBadRequest());
        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON).content("{"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void authenticationDtoDiagnosticsRedactPasswordsAndTokens() {
        String password = "SensitivePasswordValue";
        String refresh = "SensitiveRefreshTokenValue";
        assertFalse(new AuthDtos.LoginRequest("private-user", password).toString().contains(password));
        assertFalse(new AuthDtos.LoginRequest("private-user", password).toString().contains("private-user"));
        assertFalse(new AuthDtos.RefreshRequest(refresh).toString().contains(refresh));
        assertFalse(new AuthDtos.LogoutRequest(refresh).toString().contains(refresh));
        String diagnostics = new AuthDtos.TokenResponse("access-secret", "refresh-secret", "Bearer", 900,
                new AuthDtos.UserResponse(1, "private-user", "Private Name", "DOCTOR", 1L)).toString();
        assertFalse(diagnostics.contains("access-secret"));
        assertFalse(diagnostics.contains("refresh-secret"));
        assertFalse(diagnostics.contains("private-user"));
    }

    @Test
    void jwtRejectsExpiryIssuerAudienceSignatureAndMalformedInput() throws Exception {
        Instant now = Instant.now();
        expectUnauthorized(jwt("caresync", "caresync-api", now.minusSeconds(1200), now.minusSeconds(600)));
        expectUnauthorized(jwt("wrong-issuer", "caresync-api", now, now.plusSeconds(300)));
        expectUnauthorized(jwt("caresync", "another-api", now, now.plusSeconds(300)));

        String valid = jwt("caresync", "caresync-api", now, now.plusSeconds(300));
        int signatureStart = valid.lastIndexOf('.') + 1;
        expectUnauthorized(valid.substring(0, signatureStart) + "AAAA");
        expectUnauthorized("not.a.jwt");
        expectUnauthorized(jwtMissingRequiredClaim());
        expectUnauthorized(jwtWithWrongClaimType());
        expectUnauthorized(jwtUsingWrongAlgorithm());
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer ")).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/auth/me").header("Authorization", "Basic abc")).andExpect(status().isUnauthorized());
    }

    @Test
    void configuredCorsOriginIsAllowedAndOtherOriginsAreRejected() throws Exception {
        mvc.perform(org.springframework.test.web.servlet.request.MockMvcRequestBuilders.options("/api/auth/me")
                        .header("Origin", "https://client.caresync.test")
                        .header("Access-Control-Request-Method", "GET"))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.header()
                        .string("Access-Control-Allow-Origin", "https://client.caresync.test"));

        mvc.perform(org.springframework.test.web.servlet.request.MockMvcRequestBuilders
                        .options("/api/v1/hospital-registrations/hospital")
                        .header("Origin", "http://localhost:55101")
                        .header("Access-Control-Request-Method", "POST")
                        .header("Access-Control-Request-Headers", "content-type"))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.header()
                        .string("Access-Control-Allow-Origin", "http://localhost:55101"));

        mvc.perform(org.springframework.test.web.servlet.request.MockMvcRequestBuilders.options("/api/auth/me")
                        .header("Origin", "https://untrusted.example")
                        .header("Access-Control-Request-Method", "GET"))
                .andExpect(status().isForbidden());
    }

    @Test
    void unknownRoutesAreDeniedByDefaultAndSecurityHeadersArePresent() throws Exception {
        JsonNode issued = login("doctor1", "CorrectHorseBattery9!");
        String bearer = "Bearer " + issued.path("accessToken").asText();
        mvc.perform(get("/api/unmapped-business-route").header("Authorization", bearer))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/unmapped-business-route"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/auth/me").header("Authorization", bearer))
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.header()
                        .string("X-Frame-Options", "DENY"))
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.header()
                        .string("X-Content-Type-Options", "nosniff"))
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.header()
                        .string("Referrer-Policy", "no-referrer"));
    }

    @Test
    void accountDeactivationInvalidatesAccessAndRefreshTokensImmediately() throws Exception {
        JsonNode issued = login("doctor1", "CorrectHorseBattery9!");
        long id = accounts.findByUsername("doctor1").orElseThrow().getId();
        authService.deactivateAccount(id);

        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + issued.path("accessToken").asText()))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", issued.path("refreshToken").asText()))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void accountLegacyHospitalIdDoesNotOverrideMembershipTenantContext() throws Exception {
        JsonNode issued = login("doctor1", "CorrectHorseBattery9!");
        Hospital hospital = hospitals.findByHospitalIdAndStatus(TEST_HOSPITAL_ID,
                com.caresync.backend.hospital.entity.HospitalStatus.APPROVED).orElseThrow();
        long id = accounts.findByUsername("doctor1").orElseThrow().getId();
        jdbc.update("UPDATE auth_accounts SET hospital_id = ? WHERE id = ?", 99L, id);
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + issued.path("accessToken").asText()))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.hospitalUuid")
                        .value(hospital.getId().toString()));
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", issued.path("refreshToken").asText()))))
                .andExpect(status().isOk());
    }

    @Test
    void hospitalLoginDoesNotRequireLegacyAccountHospitalIdWhenMembershipIsActive() throws Exception {
        jdbc.update("UPDATE auth_accounts SET hospital_id = NULL WHERE username = ?", "doctor1");
        mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"doctor1\",\"password\":\"CorrectHorseBattery9!\"}"))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalUuid")
                        .isNotEmpty());
    }

    @Test
    void changedRoleInvalidatesPreviouslyIssuedToken() throws Exception {
        JsonNode issued = login("doctor1", "CorrectHorseBattery9!");
        long id = accounts.findByUsername("doctor1").orElseThrow().getId();
        jdbc.update("UPDATE auth_accounts SET role = ? WHERE id = ?", "NURSE", id);
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + issued.path("accessToken").asText()))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void tokenVersionMismatchInvalidatesPreviouslyIssuedToken() throws Exception {
        JsonNode issued = login("doctor1", "CorrectHorseBattery9!");
        long id = accounts.findByUsername("doctor1").orElseThrow().getId();
        jdbc.update("UPDATE auth_accounts SET token_version = token_version + 1 WHERE id = ?", id);
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + issued.path("accessToken").asText()))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void inactiveAccountCannotLoginAndExpiredLockoutStartsANewAttemptWindow() throws Exception {
        jdbc.update("UPDATE auth_accounts SET active = FALSE WHERE username = ?", "doctor1");
        loginStatus("doctor1", "CorrectHorseBattery9!", 401);

        jdbc.update("UPDATE auth_accounts SET active = TRUE, failed_login_attempts = 5, locked_until = ? WHERE username = ?",
                Timestamp.from(Instant.now().minusSeconds(1)), "doctor1");
        loginStatus("doctor1", "wrong-password", 401);
        AuthAccount afterExpiredLock = accounts.findByUsername("doctor1").orElseThrow();
        assertEquals(1, afterExpiredLock.getFailedLoginAttempts());
        assertEquals(null, afterExpiredLock.getLockedUntil());
    }

    @Test
    void successfulLoginResetsFailedAttemptCounter() throws Exception {
        loginStatus("doctor1", "wrong-password", 401);
        loginStatus("doctor1", "wrong-password", 401);
        login("doctor1", "CorrectHorseBattery9!");
        AuthAccount account = accounts.findByUsername("doctor1").orElseThrow();
        assertEquals(0, account.getFailedLoginAttempts());
        assertEquals(null, account.getLockedUntil());
    }

    @Test
    void superAdminCannotChooseHospitalBySubmittingClientSuppliedId() throws Exception {
        accounts.save(new AuthAccount("root", passwordEncoder.encode("AnotherStrongPassphrase9!"),
                "Platform Admin", "SUPER_ADMIN", null));
        String body = mapper.writeValueAsString(java.util.Map.of(
                "username", "root", "password", "AnotherStrongPassphrase9!", "hospitalId", 999L));
        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isUnauthorized());
        JsonNode response = mapper.readTree(mvc.perform(post("/api/auth/hospital-id-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of(
                                "username", "root", "password", "AnotherStrongPassphrase9!",
                                "loginType", "SUPER_ADMIN"))))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString());
        assertEquals(true, response.path("user").path("hospitalId").isNull());
    }

    @Test
    void platformSuperAdminCannotAccessClinicalOrLegacyBusinessEndpoints() throws Exception {
        accounts.save(new AuthAccount("platform-clinical-check", passwordEncoder.encode("AnotherStrongPassphrase9!"),
                "Platform Admin", "SUPER_ADMIN", null));
        JsonNode tokens = login("platform-clinical-check", "AnotherStrongPassphrase9!");
        String bearer = "Bearer " + tokens.path("accessToken").asText();

        mvc.perform(get("/api/v1/patients").header("Authorization", bearer))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/patients").header("Authorization", bearer))
                .andExpect(status().isForbidden());
    }

    @Test
    void reusingRefreshTokenRevokesItsEntireFamily() throws Exception {
        JsonNode initial = login("doctor1", "CorrectHorseBattery9!");
        JsonNode rotated = refresh(initial.path("refreshToken").asText());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", initial.path("refreshToken").asText()))))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", rotated.path("refreshToken").asText()))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void concurrentRefreshRequestsAllowOneRotationAndRevokeFamilyOnReplay() throws Exception {
        JsonNode initial = login("doctor1", "CorrectHorseBattery9!");
        String refreshToken = initial.path("refreshToken").asText();
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(2);
        try {
            Future<MvcResult> first = pool.submit(() -> refreshConcurrently(start, refreshToken));
            Future<MvcResult> second = pool.submit(() -> refreshConcurrently(start, refreshToken));
            start.countDown();
            MvcResult a = first.get();
            MvcResult b = second.get();
            int successCount = (a.getResponse().getStatus() == 200 ? 1 : 0) + (b.getResponse().getStatus() == 200 ? 1 : 0);
            assertEquals(1, successCount);
            MvcResult successful = a.getResponse().getStatus() == 200 ? a : b;
            JsonNode rotated = mapper.readTree(successful.getResponse().getContentAsString());
            mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                            .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", rotated.path("refreshToken").asText()))))
                    .andExpect(status().isUnauthorized());
        } finally {
            pool.shutdownNow();
        }
    }

    @Test
    void concurrentFailedLoginsPreserveTheFiveAttemptLockout() throws Exception {
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(5);
        try {
            Future<MvcResult>[] attempts = new Future[5];
            for (int i = 0; i < attempts.length; i++) {
                attempts[i] = pool.submit(() -> {
                    start.await();
                    return mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON)
                            .content(mapper.writeValueAsString(java.util.Map.of("username", "doctor1", "password", "wrong"))))
                            .andReturn();
                });
            }
            start.countDown();
            for (Future<MvcResult> attempt : attempts) assertEquals(401, attempt.get().getResponse().getStatus());
        } finally {
            pool.shutdownNow();
        }
        AuthAccount account = accounts.findByUsername("doctor1").orElseThrow();
        assertEquals(5, account.getFailedLoginAttempts());
        assertEquals(true, account.getLockedUntil().isAfter(Instant.now()));
        loginStatus("doctor1", "CorrectHorseBattery9!", 401);
    }

    @Test
    void expiredRefreshIsDeniedAndCleanupRemovesOnlyExpiredRows() throws Exception {
        AuthAccount account = accounts.findByUsername("doctor1").orElseThrow();
        String token = "expired-test-refresh-token";
        refreshTokens.save(new RefreshToken(account, sha256(token), Instant.now().minusSeconds(1), 42L, "test-family"));
        mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", token))))
                .andExpect(status().isUnauthorized());
        assertEquals(1, cleanupJob.deleteExpiredNow());
    }

  
private JsonNode login(String username, String password) throws Exception {
    AuthAccount account = accounts.findByUsername(username).orElseThrow();

    boolean isSuperAdmin = "SUPER_ADMIN".equals(account.getRole());
    String path = isSuperAdmin
            ? "/api/auth/hospital-id-login"
            : "/api/auth/hospital-login";

    java.util.Map<String, String> body = new java.util.HashMap<>();
    body.put("username", username);
    body.put("password", password);
    if (isSuperAdmin) body.put("loginType", "SUPER_ADMIN");

    return mapper.readTree(
            mvc.perform(post(path)
                    .contentType(MediaType.APPLICATION_JSON)
                    .content(mapper.writeValueAsString(body)))
                    .andExpect(status().isOk())
                    .andReturn()
                    .getResponse()
                    .getContentAsString()
    );
}


    private void loginStatus(String username, String password, int status) throws Exception {
        boolean isSuperAdmin = accounts.findByUsername(username)
                .map(account -> account.getRole().equals("SUPER_ADMIN")).orElse(false);
        String path = isSuperAdmin ? "/api/auth/hospital-id-login" : "/api/auth/hospital-login";
        java.util.Map<String, String> body = new java.util.HashMap<>();
        body.put("username", username);
        body.put("password", password);
        if (isSuperAdmin) body.put("loginType", "SUPER_ADMIN");
        mvc.perform(post(path).contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(body)))
                .andExpect(status().is(status));
    }

    private JsonNode refresh(String refreshToken) throws Exception {
        return mapper.readTree(mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", refreshToken))))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString());
    }

    private MvcResult refreshConcurrently(CountDownLatch start, String refreshToken) throws Exception {
        start.await();
        return mvc.perform(post("/api/auth/refresh").contentType(MediaType.APPLICATION_JSON)
                .content(mapper.writeValueAsString(java.util.Map.of("refreshToken", refreshToken)))).andReturn();
    }

    private void expectUnauthorized(String token) throws Exception {
        mvc.perform(get("/api/auth/me").header("Authorization", "Bearer " + token))
                .andExpect(status().isUnauthorized());
    }

    private String jwt(String issuer, String audience, Instant issuedAt, Instant expiresAt) {
        var claims = JwtClaimsSet.builder().issuer(issuer).audience(List.of(audience)).subject("doctor1")
                .issuedAt(issuedAt).expiresAt(expiresAt).claim("uid", accounts.findByUsername("doctor1").orElseThrow().getId())
                .claim("name", "Test Doctor").claim("role", "DOCTOR").claim("hospitalId", TEST_HOSPITAL_ID).claim("ver", 0L).build();
        return jwtEncoder.encode(JwtEncoderParameters.from(JwsHeader.with(MacAlgorithm.HS256).type("JWT").build(), claims))
                .getTokenValue();
    }

    private String jwtMissingRequiredClaim() {
        var claims = JwtClaimsSet.builder().issuer("caresync").audience(List.of("caresync-api"))
                .subject("doctor1").issuedAt(Instant.now()).expiresAt(Instant.now().plusSeconds(300))
                .claim("name", "Test Doctor").claim("role", "DOCTOR").claim("hospitalId", TEST_HOSPITAL_ID).claim("ver", 0L).build();
        return jwtEncoder.encode(JwtEncoderParameters.from(JwsHeader.with(MacAlgorithm.HS256).type("JWT").build(), claims))
                .getTokenValue();
    }

    private String jwtWithWrongClaimType() {
        var claims = JwtClaimsSet.builder().issuer("caresync").audience(List.of("caresync-api"))
                .subject("doctor1").issuedAt(Instant.now()).expiresAt(Instant.now().plusSeconds(300))
                .claim("uid", "not-an-integer").claim("name", "Test Doctor").claim("role", "DOCTOR")
                .claim("hospitalId", TEST_HOSPITAL_ID).claim("ver", 0L).build();
        return jwtEncoder.encode(JwtEncoderParameters.from(JwsHeader.with(MacAlgorithm.HS256).type("JWT").build(), claims))
                .getTokenValue();
    }

    private String jwtUsingWrongAlgorithm() throws Exception {
        var claims = new com.nimbusds.jwt.JWTClaimsSet.Builder().issuer("caresync").audience("caresync-api")
                .subject("doctor1").issueTime(java.util.Date.from(Instant.now()))
                .expirationTime(java.util.Date.from(Instant.now().plusSeconds(300)))
                .claim("uid", accounts.findByUsername("doctor1").orElseThrow().getId())
                .claim("name", "Test Doctor").claim("role", "DOCTOR").claim("hospitalId", 42L).claim("ver", 0L).build();
        var signed = new com.nimbusds.jwt.SignedJWT(
                new com.nimbusds.jose.JWSHeader(com.nimbusds.jose.JWSAlgorithm.HS384), claims);
        signed.sign(new com.nimbusds.jose.crypto.MACSigner(
                "local-test-secret-change-before-deployment-123456789".getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        return signed.serialize();
    }

    private String sha256(String value) throws Exception {
        return java.util.HexFormat.of().formatHex(java.security.MessageDigest.getInstance("SHA-256")
                .digest(value.getBytes(java.nio.charset.StandardCharsets.UTF_8)));
    }

    @Test
    void hospitalIdLoginEnforcesHospitalScopeAndLoginType() throws Exception {
        accounts.saveAndFlush(new AuthAccount("platform_scope", passwordEncoder.encode("PlatformPassword12!"),
                "Platform Administrator", "SUPER_ADMIN", null));
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"username":"platform_scope","password":"PlatformPassword12!","loginType":"SUPER_ADMIN"}
                                """))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.role")
                        .value("SUPER_ADMIN"));
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"%d","username":"platform_scope","password":"PlatformPassword12!","loginType":"USER"}
                                """.formatted(TEST_HOSPITAL_ID)))
                .andExpect(status().isUnauthorized());

        Hospital secondHospital = new Hospital(java.util.UUID.randomUUID(), "Second Scope Hospital", "SSH-2",
                "Clinic", null, null, null, null, Instant.now());
        secondHospital.approve(123_456_789_099L);
        hospitals.saveAndFlush(secondHospital);

        // Platform login may include a valid Hospital ID as a reference only;
        // the returned platform identity remains unscoped to hospital data.
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"123456789099","username":"platform_scope","password":"PlatformPassword12!","loginType":"SUPER_ADMIN"}
                                """))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.role")
                        .value("SUPER_ADMIN"))
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalId")
                        .value(org.hamcrest.Matchers.nullValue()));

        AuthAccount hospSuper = accounts.saveAndFlush(new AuthAccount("hosp_super",
                passwordEncoder.encode("HospitalSuperPass12!"), "Hospital Super", "HOSPITAL_SUPER_ADMIN",
                123_456_789_099L));
        memberships.saveAndFlush(new HospitalMembership(java.util.UUID.randomUUID(), hospSuper,
                secondHospital, MembershipRole.HOSPITAL_SUPER_ADMIN, Instant.now()));

        // Normal user succeeds with matching 12-digit hospital ID
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"%d","username":"doctor1","password":"CorrectHorseBattery9!","loginType":"USER"}
                                """.formatted(TEST_HOSPITAL_ID)))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalId")
                        .value(TEST_HOSPITAL_ID));

        // Cross-hospital access denial: doctor1 cannot log in against secondHospital ID
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"123456789099","username":"doctor1","password":"CorrectHorseBattery9!","loginType":"USER"}
                                """))
                .andExpect(status().isUnauthorized());

        // Non-existent 12-digit Hospital ID is rejected
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"999999999999","username":"doctor1","password":"CorrectHorseBattery9!","loginType":"USER"}
                                """))
                .andExpect(status().isUnauthorized());

        // Malformed Hospital ID is rejected as Bad Request
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"abc","username":"doctor1","password":"CorrectHorseBattery9!","loginType":"USER"}
                                """))
                .andExpect(status().isBadRequest());

        // Normal doctor cannot sign in using SUPER_ADMIN loginType
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"%d","username":"doctor1","password":"CorrectHorseBattery9!","loginType":"SUPER_ADMIN"}
                                """.formatted(TEST_HOSPITAL_ID)))
                .andExpect(status().isUnauthorized());

        // Hospital Super Admin must use normal Hospital ID login, not the platform login page.
        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"123456789099","username":"hosp_super","password":"HospitalSuperPass12!","loginType":"SUPER_ADMIN"}
                                """))
                .andExpect(status().isUnauthorized());

        mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"hospitalId":"123456789099","username":"hosp_super","password":"HospitalSuperPass12!","loginType":"USER"}
                                """))
                .andExpect(status().isOk())
                .andExpect(org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath("$.user.hospitalId")
                        .value(123_456_789_099L));
    }
}
