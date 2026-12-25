package com.caresync.backend.platform;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalOrganization;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalOrganizationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.platform.entity.DeveloperAccessCredential;
import com.caresync.backend.platform.repository.DeveloperAccessCredentialRepository;
import com.caresync.backend.platform.repository.PlatformAuditLogRepository;
import com.caresync.backend.platform.repository.PlatformSettingsRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshTokenRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import tools.jackson.databind.ObjectMapper;

import java.time.Instant;
import java.util.Map;
import java.util.UUID;

import static org.hamcrest.Matchers.not;
import static org.hamcrest.Matchers.containsString;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-test-secret-change-before-deployment-123456789",
        "caresync.dev-access.rate-limit.max-attempts=100",
        "spring.datasource.url=jdbc:h2:mem:caresync-platform-admin-test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE"
})
@AutoConfigureMockMvc
class PlatformAdminModuleTests {
    private static final String DEV_USER = "dev.gate";
    private static final String DEV_PIN = "202601";
    private static final String PASSWORD = "StrongPassphrase9!";

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired DeveloperAccessCredentialRepository devCredentials;
    @Autowired PlatformSettingsRepository settings;
    @Autowired PlatformAuditLogRepository auditLogs;
    @Autowired HospitalOrganizationRepository organizations;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired AuthAccountRepository accounts;
    @Autowired RefreshTokenRepository refreshTokens;
    @Autowired PasswordEncoder passwordEncoder;

    @BeforeEach
    void reset() {
        refreshTokens.deleteAll();
        memberships.deleteAll();
        hospitals.deleteAll();
        organizations.deleteAll();
        auditLogs.deleteAll();
        settings.deleteAll();
        devCredentials.deleteAll();
        accounts.deleteAll();
    }

    @Test
    void developerVerificationLocksOutAfterRepeatedFailuresAndNeverIssuesToken() throws Exception {
        devCredentials.saveAndFlush(new DeveloperAccessCredential(
                DEV_USER, passwordEncoder.encode(DEV_PIN), Instant.now()));

        // Valid verification returns verified=true and NO accessToken
        mvc.perform(post("/api/v1/platform-access/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("username", DEV_USER, "pin", DEV_PIN))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.verified").value(true))
                .andExpect(jsonPath("$.accessToken").doesNotExist());

        // 5 invalid attempts trigger lockout (429) with generic message
        for (int i = 0; i < 5; i++) {
            mvc.perform(post("/api/v1/platform-access/verify")
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(mapper.writeValueAsString(Map.of("username", "wrong.user", "pin", "000000"))))
                    .andExpect(status().isUnauthorized())
                    .andExpect(jsonPath("$.error").value("Invalid developer credentials."));
        }
        mvc.perform(post("/api/v1/platform-access/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("username", DEV_USER, "pin", DEV_PIN))))
                .andExpect(status().isTooManyRequests())
                .andExpect(jsonPath("$.errorCode").value("DEV_ACCESS_LOCKED"));
    }

    @Test
    void platformEndpointsEnforceRoleSeparationAndManageHospitalsSettingsAdminsAndAuditLogs() throws Exception {
        devCredentials.saveAndFlush(new DeveloperAccessCredential(
                DEV_USER, passwordEncoder.encode(DEV_PIN), Instant.now()));

        // Create Platform Super Admin
        accounts.saveAndFlush(new AuthAccount(
                "platform.root", passwordEncoder.encode(PASSWORD), "Platform Root", "SUPER_ADMIN", null));
        String platformToken = loginPlatform("platform.root", PASSWORD);

        // Create Hospital + Hospital Super Admin
        Instant now = Instant.now();
        HospitalOrganization org = organizations.saveAndFlush(
                new HospitalOrganization(UUID.randomUUID(), "Apex Group", now, now));
        Hospital hospital = new Hospital(UUID.randomUUID(), org.getId(), "Apex City Hospital", "APEX1",
                "General Hospital", "10 Main Rd", "9876543210", "apex@test.local", null, now);
        hospital.approve(200_000_000_001L);
        hospital = hospitals.saveAndFlush(hospital);

        AuthAccount hsa = accounts.saveAndFlush(new AuthAccount(
                "apex.hsa", passwordEncoder.encode(PASSWORD), "Apex HSA", "HOSPITAL_SUPER_ADMIN", 200_000_000_001L));
        memberships.saveAndFlush(new HospitalMembership(
                UUID.randomUUID(), hsa, hospital, MembershipRole.HOSPITAL_SUPER_ADMIN, now));
        String hsaToken = loginHospital("200000000001", "apex.hsa", PASSWORD);

        // Role separation: unauthenticated=401, HOSPITAL_SUPER_ADMIN=403
        mvc.perform(get("/api/v1/platform/dashboard")).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/platform/dashboard").header("Authorization", "Bearer " + hsaToken))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/v1/platform/settings").header("Authorization", "Bearer " + hsaToken))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/v1/platform/audit-logs").header("Authorization", "Bearer " + hsaToken))
                .andExpect(status().isForbidden());

        // Platform SUPER_ADMIN cannot access hospital clinical/financial APIs
        mvc.perform(get("/api/v1/patients").header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/billing/invoices").header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isForbidden());

        // Dashboard returns real DB counts
        mvc.perform(get("/api/v1/platform/dashboard").header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalHospitals").value(1))
                .andExpect(jsonPath("$.activeHospitals").value(1));

        // Search & edit permitted profile (hospitalId remains immutable)
        mvc.perform(get("/api/v1/platform/hospitals/search")
                        .param("query", "Apex")
                        .header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(1));

        mvc.perform(patch("/api/v1/platform/hospitals/{uuid}", hospital.getId())
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("city", "Pune", "state", "Maharashtra"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.hospitalId").value("200000000001"))
                .andExpect(jsonPath("$.city").value("Pune"));

        // Status transition requires reason for SUSPENDED
        mvc.perform(post("/api/v1/platform/hospitals/{uuid}/status", hospital.getId())
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("status", "SUSPENDED"))))
                .andExpect(status().isBadRequest());

        mvc.perform(post("/api/v1/platform/hospitals/{uuid}/status", hospital.getId())
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("status", "SUSPENDED", "reason", "Compliance review"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("SUSPENDED"))
                .andExpect(jsonPath("$.statusReason").value("Compliance review"));
        assertEquals(HospitalStatus.SUSPENDED, hospitals.findById(hospital.getId()).orElseThrow().getStatus());

        // Platform settings update & monitoring
        mvc.perform(put("/api/v1/platform/settings")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "platformName", "CareSync Cloud",
                                "supportEmail", "support@caresync.test",
                                "maintenanceMode", false))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.platformName").value("CareSync Cloud"));

        mvc.perform(get("/api/v1/platform/monitoring").header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.databaseStatus").value("UP"))
                .andExpect(content().string(not(containsString("password"))));

        // Developer credential status never exposes PIN/hash; rotation requires current PIN
        mvc.perform(get("/api/v1/platform/developer-access/status")
                        .header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.configured").value(true))
                .andExpect(jsonPath("$.pin").doesNotExist())
                .andExpect(jsonPath("$.pinHash").doesNotExist());

        mvc.perform(put("/api/v1/platform/developer-access/credentials")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("currentPin", "999999", "newPin", "202702"))))
                .andExpect(status().isForbidden());

        mvc.perform(put("/api/v1/platform/developer-access/credentials")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("currentPin", DEV_PIN, "newUsername", "dev.rotated", "newPin", "202702"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.username").value("dev.rotated"));

        // Create & deactivate second platform admin
        MvcResult createdAdmin = mvc.perform(post("/api/v1/platform/admins")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", "platform.ops",
                                "password", PASSWORD,
                                "fullName", "Platform Ops"))))
                .andExpect(status().isCreated())
                .andReturn();
        long opsId = mapper.readTree(createdAdmin.getResponse().getContentAsString()).path("id").asLong();
        mvc.perform(post("/api/v1/platform/admins/{id}/deactivate", opsId)
                        .header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.active").value(false));
        assertFalse(accounts.findById(opsId).orElseThrow().isActive());

        // Audit logs recorded & cannot be deleted
        assertTrue(auditLogs.count() >= 5);
        mvc.perform(get("/api/v1/platform/audit-logs").header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").isNumber());
        mvc.perform(delete("/api/v1/platform/audit-logs").header("Authorization", "Bearer " + platformToken))
                .andExpect(status().is4xxClientError());

        // FIX 1 regression: ACTIVE status allows login & API access; SUSPENDED & DEACTIVATED block both
        mvc.perform(post("/api/v1/platform/hospitals/{uuid}/status", hospital.getId())
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("status", "ACTIVE", "reason", "Cleared review"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("ACTIVE"));
        String activeToken = loginHospital("200000000001", "apex.hsa", PASSWORD);
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + activeToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("ACTIVE"));

        // DEACTIVATED blocks both new logins and existing tokens
        mvc.perform(post("/api/v1/platform/hospitals/{uuid}/status", hospital.getId())
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("status", "DEACTIVATED", "reason", "Closed"))))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/hospitals/me").header("Authorization", "Bearer " + activeToken))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/auth/hospital-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "hospitalId", "200000000001",
                                "username", "apex.hsa",
                                "password", PASSWORD))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void developerAccessPerIpRateLimiterBlocksSameIpAndIgnoresSpoofedForwardedHeader() throws Exception {
        var interceptor = new com.caresync.backend.platform.controller.DeveloperAccessRateLimitInterceptor(
                2, java.time.Duration.ofMinutes(15));
        var req1 = new org.springframework.mock.web.MockHttpServletRequest("POST", "/api/v1/platform-access/verify");
        req1.setServletPath("/api/v1/platform-access/verify");
        req1.setRemoteAddr("10.0.0.1");
        var resp1 = new org.springframework.mock.web.MockHttpServletResponse();
        assertTrue(interceptor.preHandle(req1, resp1, new Object()));
        assertTrue(interceptor.preHandle(req1, resp1, new Object()));

        // Spoofed X-Forwarded-For must NOT bypass per-IP limit for 10.0.0.1
        var reqSpoofed = new org.springframework.mock.web.MockHttpServletRequest("POST", "/api/v1/platform-access/verify");
        reqSpoofed.setServletPath("/api/v1/platform-access/verify");
        reqSpoofed.setRemoteAddr("10.0.0.1");
        reqSpoofed.addHeader("X-Forwarded-For", "203.0.113.99");
        var respSpoofed = new org.springframework.mock.web.MockHttpServletResponse();
        assertFalse(interceptor.preHandle(reqSpoofed, respSpoofed, new Object()));
        assertEquals(429, respSpoofed.getStatus());

        // A different remote IP is NOT blocked
        var req2 = new org.springframework.mock.web.MockHttpServletRequest("POST", "/api/v1/platform-access/verify");
        req2.setServletPath("/api/v1/platform-access/verify");
        req2.setRemoteAddr("10.0.0.2");
        var resp2 = new org.springframework.mock.web.MockHttpServletResponse();
        assertTrue(interceptor.preHandle(req2, resp2, new Object()));
    }

    @Test
    void authAccountBootstrapProvisionsOnceEvenWhenHospitalAccountsExist() throws Exception {
        // Existing hospital account should NOT block initial Platform Super Admin provisioning
        accounts.saveAndFlush(new AuthAccount(
                "existing.hsa", passwordEncoder.encode(PASSWORD), "Existing HSA", "HOSPITAL_SUPER_ADMIN", 300_000_000_001L));

        var bootstrap = new com.caresync.backend.security.AuthAccountBootstrap(
                accounts, auditLogs, passwordEncoder,
                "platform.initial", PASSWORD, "Platform Super Admin", "", true);
        bootstrap.run();

        AuthAccount created = accounts.findByUsername("platform.initial").orElseThrow();
        assertEquals("SUPER_ADMIN", created.getRole());
        org.junit.jupiter.api.Assertions.assertNull(created.getHospitalId());
        assertTrue(passwordEncoder.matches(PASSWORD, created.getPasswordHash()));
        assertTrue(auditLogs.findAll().stream()
                .anyMatch(l -> "PLATFORM_SUPER_ADMIN_PROVISIONED".equals(l.getAction())));

        // Running again must skip duplicate provisioning
        var duplicateBootstrap = new com.caresync.backend.security.AuthAccountBootstrap(
                accounts, auditLogs, passwordEncoder,
                "platform.second", PASSWORD, "Second Platform Admin", "", true);
        duplicateBootstrap.run();
        assertTrue(accounts.findByUsername("platform.second").isEmpty());

        // Provisioned account authenticates cleanly without Hospital ID; wrong password rejected
        String token = loginPlatform("platform.initial", PASSWORD);
        assertFalse(token.isBlank());
        mvc.perform(post("/api/auth/hospital-id-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", "platform.initial",
                                "password", "WrongPassword9!",
                                "loginType", "SUPER_ADMIN"))))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error").value("Invalid username or password"));

        // Hospital Super Admin cannot log in through platform login
        mvc.perform(post("/api/auth/hospital-id-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", "existing.hsa",
                                "password", PASSWORD,
                                "loginType", "SUPER_ADMIN"))))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error").value("Invalid username or password"));
    }

    @Test
    void credentialPolicyEnforces6To72BytePasswordsAndExact6DigitNumericPin() throws Exception {
        devCredentials.saveAndFlush(new DeveloperAccessCredential(
                DEV_USER, passwordEncoder.encode(DEV_PIN), Instant.now()));

        // Invalid PIN formats must all be rejected with 400 Bad Request
        for (String badPin : new String[]{"abc123", "12345", "1234567", "12 345", "12-345"}) {
            mvc.perform(post("/api/v1/platform-access/verify")
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(mapper.writeValueAsString(Map.of("username", DEV_USER, "pin", badPin))))
                    .andExpect(status().isBadRequest());
        }

        // Valid 6-digit numeric PIN succeeds
        mvc.perform(post("/api/v1/platform-access/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("username", DEV_USER, "pin", DEV_PIN))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.verified").value(true));

        // 5-char and 73-byte passwords rejected for platform admin creation; 6-char accepted
        accounts.saveAndFlush(new AuthAccount(
                "policy.root", passwordEncoder.encode(PASSWORD), "Policy Root", "SUPER_ADMIN", null));
        String platformToken = loginPlatform("policy.root", PASSWORD);

        mvc.perform(post("/api/v1/platform/admins")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", "too.short", "password", "12345", "fullName", "Short"))))
                .andExpect(status().isBadRequest());
        mvc.perform(post("/api/v1/platform/admins")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", "too.long", "password", "a".repeat(73), "fullName", "Long"))))
                .andExpect(status().isBadRequest());
        mvc.perform(post("/api/v1/platform/admins")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", "exact.six", "password", "123456", "fullName", "Six Char"))))
                .andExpect(status().isCreated());
    }

    private String loginPlatform(String username, String password) throws Exception {
        MvcResult result = mvc.perform(post("/api/auth/hospital-id-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", username,
                                "password", password,
                                "loginType", "SUPER_ADMIN"))))
                .andExpect(status().isOk())
                .andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }

    private String loginHospital(String hospitalId, String username, String password) throws Exception {
        MvcResult result = mvc.perform(post("/api/auth/hospital-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "hospitalId", hospitalId,
                                "username", username,
                                "password", password))))
                .andExpect(status().isOk())
                .andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }
}
