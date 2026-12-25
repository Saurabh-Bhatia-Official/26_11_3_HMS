package com.caresync.backend.hospital;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalOrganization;
import com.caresync.backend.hospital.repository.HospitalOrganizationRepository;
import com.caresync.backend.hospital.repository.HospitalRegistrationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.security.SecurityAuditEventRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-test-secret-change-before-deployment-123456789",
        "caresync.hospital.registration.rate-limit.max-attempts=1000",
        "spring.datasource.url=jdbc:h2:mem:caresync-hospital-org-test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE"
})
@AutoConfigureMockMvc
class HospitalOrganizationTests {
    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired HospitalOrganizationRepository organizations;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalRegistrationRepository registrations;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired MembershipAuditEventRepository membershipAuditEvents;
    @Autowired AuthAccountRepository accounts;
    @Autowired RefreshTokenRepository refreshTokens;
    @Autowired SecurityAuditEventRepository auditEvents;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired JdbcTemplate jdbc;

    @BeforeEach
    void reset() {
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
    }

    @Test
    void completeRegistrationIsAtomicAndCreatesNoOrphansOnValidationOrDuplicateFailure() throws Exception {
        // 1. Missing required role accounts -> 400, zero records created
        String missingRolesPayload = mapper.writeValueAsString(Map.ofEntries(
                Map.entry("organizationName", "Atomic Health Group"),
                Map.entry("name", "Atomic Main"),
                Map.entry("code", "ATM01"),
                Map.entry("type", "General Hospital"),
                Map.entry("email", "admin@atomic.test"),
                Map.entry("phone", "9111111111"),
                Map.entry("timeZone", "Asia/Kolkata"),
                Map.entry("adminUsername", "atomic.hsa"),
                Map.entry("adminPassword", "StrongPassphrase9!"),
                Map.entry("adminFullName", "Atomic Admin"),
                Map.entry("roleAccounts", List.of())));
        mvc.perform(post("/api/v1/hospital-registrations/complete")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(missingRolesPayload))
                .andExpect(status().isBadRequest());
        assertEquals(0, organizations.count());
        assertEquals(0, hospitals.count());
        assertEquals(0, accounts.count());
        assertEquals(0, memberships.count());

        // 2. Weak password -> 400, zero records created
        String weakPasswordPayload = mapper.writeValueAsString(Map.ofEntries(
                Map.entry("organizationName", "Atomic Health Group"),
                Map.entry("name", "Atomic Main"),
                Map.entry("code", "ATM01"),
                Map.entry("type", "General Hospital"),
                Map.entry("email", "admin@atomic.test"),
                Map.entry("phone", "9111111111"),
                Map.entry("timeZone", "Asia/Kolkata"),
                Map.entry("adminUsername", "atomic.hsa"),
                Map.entry("adminPassword", "short"),
                Map.entry("adminFullName", "Atomic Admin"),
                Map.entry("roleAccounts", List.of(
                        Map.of("role", "HOSPITAL_ADMIN", "username", "atomic.admin", "password", "StrongPassphrase9!"),
                        Map.of("role", "DOCTOR", "username", "atomic.doc", "password", "StrongPassphrase9!"),
                        Map.of("role", "NURSE", "username", "atomic.nurse", "password", "StrongPassphrase9!"),
                        Map.of("role", "STAFF", "username", "atomic.staff", "password", "StrongPassphrase9!")))));
        mvc.perform(post("/api/v1/hospital-registrations/complete")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(weakPasswordPayload))
                .andExpect(status().isBadRequest());
        assertEquals(0, organizations.count());
        assertEquals(0, hospitals.count());
        assertEquals(0, accounts.count());
        assertEquals(0, memberships.count());

        // 3. Duplicate username within request -> 409, zero records created
        String dupUsernamePayload = mapper.writeValueAsString(Map.ofEntries(
                Map.entry("organizationName", "Atomic Health Group"),
                Map.entry("name", "Atomic Main"),
                Map.entry("code", "ATM01"),
                Map.entry("type", "General Hospital"),
                Map.entry("email", "admin@atomic.test"),
                Map.entry("phone", "9111111111"),
                Map.entry("timeZone", "Asia/Kolkata"),
                Map.entry("adminUsername", "atomic.hsa"),
                Map.entry("adminPassword", "StrongPassphrase9!"),
                Map.entry("adminFullName", "Atomic Admin"),
                Map.entry("roleAccounts", List.of(
                        Map.of("role", "HOSPITAL_ADMIN", "username", "atomic.hsa", "password", "StrongPassphrase9!"),
                        Map.of("role", "DOCTOR", "username", "atomic.doc", "password", "StrongPassphrase9!"),
                        Map.of("role", "NURSE", "username", "atomic.nurse", "password", "StrongPassphrase9!"),
                        Map.of("role", "STAFF", "username", "atomic.staff", "password", "StrongPassphrase9!")))));
        mvc.perform(post("/api/v1/hospital-registrations/complete")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(dupUsernamePayload))
                .andExpect(status().isConflict());
        assertEquals(0, organizations.count());
        assertEquals(0, hospitals.count());
        assertEquals(0, accounts.count());
        assertEquals(0, memberships.count());

        // 4. Valid atomic registration -> 201, creates 1 org, 1 hospital, 5 accounts, 5 memberships
        String validPayload = mapper.writeValueAsString(Map.ofEntries(
                Map.entry("organizationName", "Atomic Health Group"),
                Map.entry("name", "Atomic Main"),
                Map.entry("code", "atm01"),
                Map.entry("type", "General Hospital"),
                Map.entry("email", "admin@atomic.test"),
                Map.entry("phone", "9111111111"),
                Map.entry("timeZone", "Asia/Kolkata"),
                Map.entry("adminUsername", "atomic.hsa"),
                Map.entry("adminPassword", "StrongPassphrase9!"),
                Map.entry("adminFullName", "Atomic Admin"),
                Map.entry("roleAccounts", List.of(
                        Map.of("role", "HOSPITAL_ADMIN", "username", "atomic.admin", "password", "StrongPassphrase9!"),
                        Map.of("role", "DOCTOR", "username", "atomic.doc", "password", "StrongPassphrase9!"),
                        Map.of("role", "NURSE", "username", "atomic.nurse", "password", "StrongPassphrase9!"),
                        Map.of("role", "STAFF", "username", "atomic.staff", "password", "StrongPassphrase9!")))));
        MvcResult ok = mvc.perform(post("/api/v1/hospital-registrations/complete")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(validPayload))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.status").value("PENDING"))
                .andExpect(jsonPath("$.organizationName").value("Atomic Health Group"))
                .andExpect(jsonPath("$.hospitalName").value("Atomic Main"))
                .andExpect(jsonPath("$.adminUsername").value("atomic.hsa"))
                .andReturn();
        JsonNode created = mapper.readTree(ok.getResponse().getContentAsString());
        String hospitalId = created.path("hospitalId").asText();
        String registrationId = created.path("registrationId").asText();
        assertTrue(hospitalId.matches("[0-9]{12}"));
        assertEquals(1, organizations.count());
        assertEquals(1, hospitals.count());
        // Deferred provisioning: NO accounts or memberships until Platform Super Admin approves.
        assertEquals(0, accounts.count());
        assertEquals(0, memberships.count());

        // Pending hospital MUST NOT appear in login selector (/api/v1/hospitals)
        mvc.perform(get("/api/v1/hospitals"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$").isEmpty());

        // Platform Super Admin approves the registration -> provisions all 5 accounts & memberships
        AuthAccount platformAdmin = accounts.saveAndFlush(new AuthAccount(
                "atomic.platform.root",
                passwordEncoder.encode("PlatformPass9!"),
                "Platform Root",
                "SUPER_ADMIN",
                null));
        String platformToken = loginPlatform("atomic.platform.root", "PlatformPass9!");
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", registrationId)
                        .header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("APPROVED"));

        // Duplicate approval returns 409 without creating extra accounts
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", registrationId)
                        .header("Authorization", "Bearer " + platformToken))
                .andExpect(status().isConflict());

        assertEquals(6, accounts.count()); // 1 platform admin + 5 hospital accounts
        assertEquals(5, memberships.count());

        // Approved hospital now appears in login selector (/api/v1/hospitals)
        mvc.perform(get("/api/v1/hospitals"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].hospitalId").value(hospitalId));

        // Created HOSPITAL_SUPER_ADMIN can log in and has exact role
        AuthAccount hsa = accounts.findByUsername("atomic.hsa").orElseThrow();
        assertEquals("HOSPITAL_SUPER_ADMIN", hsa.getRole());
        String hsaToken = login(hospitalId, "atomic.hsa", "StrongPassphrase9!");
        assertNotNull(hsaToken);

        // Hospital Super Admin CANNOT approve registrations (403)
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", registrationId)
                        .header("Authorization", "Bearer " + hsaToken))
                .andExpect(status().isForbidden());

        // 5. Duplicate organization name on complete endpoint -> 409, no new records
        String dupOrgPayload = mapper.writeValueAsString(Map.ofEntries(
                Map.entry("organizationName", "  atomic health group  "),
                Map.entry("name", "Atomic Branch Two"),
                Map.entry("code", "ATM02"),
                Map.entry("type", "General Hospital"),
                Map.entry("email", "branch2@atomic.test"),
                Map.entry("phone", "9222222222"),
                Map.entry("timeZone", "Asia/Kolkata"),
                Map.entry("adminUsername", "atomic2.hsa"),
                Map.entry("adminPassword", "StrongPassphrase9!"),
                Map.entry("adminFullName", "Atomic Admin 2"),
                Map.entry("roleAccounts", List.of(
                        Map.of("role", "HOSPITAL_ADMIN", "username", "atomic2.admin", "password", "StrongPassphrase9!"),
                        Map.of("role", "DOCTOR", "username", "atomic2.doc", "password", "StrongPassphrase9!"),
                        Map.of("role", "NURSE", "username", "atomic2.nurse", "password", "StrongPassphrase9!"),
                        Map.of("role", "STAFF", "username", "atomic2.staff", "password", "StrongPassphrase9!")))));
        mvc.perform(post("/api/v1/hospital-registrations/complete")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(dupOrgPayload))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.errorCode").value("ORGANIZATION_ALREADY_EXISTS"));
        assertEquals(1, organizations.count());
        assertEquals(1, hospitals.count());
        assertEquals(6, accounts.count());
        assertEquals(5, memberships.count());
    }

    @Test
    void multiBranchOrganizationLifecycleAndDuplicateCodeValidation() throws Exception {
        // 1. Create new organization and its first branch (MAIN)
        MvcResult firstResult = mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("CarePlus Main Hospital", "main", null, "CarePlus Healthcare Group")))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.organizationName").value("CarePlus Healthcare Group"))
                .andExpect(jsonPath("$.organizationId").isString())
                .andReturn();
        JsonNode first = mapper.readTree(firstResult.getResponse().getContentAsString());
        String orgId = first.path("organizationId").asText();
        String mainHospitalId = first.path("hospitalId").asText();
        assertTrue(mainHospitalId.matches("[0-9]{12}"));

        // 2. Register second branch (CITY) under the same organization
        MvcResult secondResult = mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("CarePlus City Branch", "CITY", orgId, null)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.organizationId").value(orgId))
                .andExpect(jsonPath("$.organizationName").value("CarePlus Healthcare Group"))
                .andReturn();
        JsonNode second = mapper.readTree(secondResult.getResponse().getContentAsString());
        String cityHospitalId = second.path("hospitalId").asText();
        assertNotEquals(mainHospitalId, cityHospitalId);

        Hospital mainEntity = hospitals.findByHospitalIdAndStatus(Long.parseLong(mainHospitalId),
                com.caresync.backend.hospital.entity.HospitalStatus.PENDING).orElseThrow();
        Hospital cityEntity = hospitals.findByHospitalIdAndStatus(Long.parseLong(cityHospitalId),
                com.caresync.backend.hospital.entity.HospitalStatus.PENDING).orElseThrow();
        assertNotEquals(mainEntity.getId(), cityEntity.getId());
        assertEquals(UUID.fromString(orgId), mainEntity.getOrganizationId());
        assertEquals(UUID.fromString(orgId), cityEntity.getOrganizationId());

        // 3. Reject duplicate branch code (case-insensitive) within the same organization
        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("CarePlus Duplicate Main", "Main", orgId, null)))
                .andExpect(status().isConflict());

        // 4. Allow the same branch code (MAIN) in a different organization
        MvcResult otherOrgResult = mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("Sunrise Main Hospital", "MAIN", null, "Sunrise Health Network")))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.organizationName").value("Sunrise Health Network"))
                .andReturn();
        JsonNode otherOrg = mapper.readTree(otherOrgResult.getResponse().getContentAsString());
        assertNotEquals(orgId, otherOrg.path("organizationId").asText());
        assertNotEquals(mainHospitalId, otherOrg.path("hospitalId").asText());

        // 5. Reject invalid organization ID and supplying both organizationId and organizationName
        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("Ghost Branch", "GHOST", UUID.randomUUID().toString(), null)))
                .andExpect(status().isNotFound());

        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("Ambiguous Branch", "AMB", orgId, "Conflicting Org")))
                .andExpect(status().isBadRequest());

        // 6. Verify organization read APIs
        mvc.perform(get("/api/v1/organizations"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.length()").value(2));

        mvc.perform(get("/api/v1/organizations/{id}", orgId))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.organizationId").value(orgId))
                .andExpect(jsonPath("$.organizationName").value("CarePlus Healthcare Group"));

        // 7. Only 2 organizations exist (registering CITY did not create a new org)
        assertEquals(2, organizations.count());

        // 8. Duplicate organization name (exact, case, and whitespace variants) must be rejected with 409
        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("CarePlus Clone", "CLONE", null, "  careplus healthcare group  ")))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.errorCode").value("ORGANIZATION_ALREADY_EXISTS"))
                .andExpect(jsonPath("$.error").value(
                        "An organization with this name is already registered. Please select the existing organization."));
        assertEquals(2, organizations.count());

        // 9. Duplicate hospital identity (same name + email + phone / same email + phone) must be rejected with 409
        String dupEmailPayload = mapper.writeValueAsString(Map.of(
                "name", "CarePlus Main Hospital",
                "code", "MAIN-2",
                "type", "General Hospital",
                "email", "admin@careplus.example",
                "phone", "9876543210",
                "timeZone", "Asia/Kolkata",
                "organizationId", orgId));
        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(dupEmailPayload))
                .andExpect(status().isCreated());
        // Repeating with identical email + phone (even with a different branch code!) must be rejected
        String dupContactPayload = mapper.writeValueAsString(Map.of(
                "name", "CarePlus Main Hospital",
                "code", "MAIN-3",
                "type", "General Hospital",
                "email", "ADMIN@careplus.example",
                "phone", "9876543210",
                "timeZone", "Asia/Kolkata",
                "organizationId", orgId));
        mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(dupContactPayload))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.errorCode").value("HOSPITAL_ALREADY_EXISTS"))
                .andExpect(jsonPath("$.error").value(
                        "This hospital is already registered with CareSync. Please verify the existing hospital details or contact your organization administrator."));
        assertEquals(4, hospitals.count());
    }

    @Test
    void concurrentDuplicateOrganizationRegistrationAllowsOnlyOne() throws Exception {
        String body = hospitalOnlyJson("Unity Main", "MAIN", null, "Unity Healthcare Group");
        String bodyCaseVariant = hospitalOnlyJson("Unity Main Two", "MAIN2", null, "  unity healthcare group  ");
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch go = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(2);
        try {
            List<Future<Integer>> futures = new ArrayList<>();
            futures.add(pool.submit(() -> {
                ready.countDown();
                go.await(5, TimeUnit.SECONDS);
                return mvc.perform(post("/api/v1/hospital-registrations/hospital")
                                .contentType(MediaType.APPLICATION_JSON)
                                .content(body))
                        .andReturn().getResponse().getStatus();
            }));
            futures.add(pool.submit(() -> {
                ready.countDown();
                go.await(5, TimeUnit.SECONDS);
                return mvc.perform(post("/api/v1/hospital-registrations/hospital")
                                .contentType(MediaType.APPLICATION_JSON)
                                .content(bodyCaseVariant))
                        .andReturn().getResponse().getStatus();
            }));
            assertTrue(ready.await(5, TimeUnit.SECONDS));
            go.countDown();
            List<Integer> statuses = List.of(
                    futures.get(0).get(10, TimeUnit.SECONDS),
                    futures.get(1).get(10, TimeUnit.SECONDS));
            assertEquals(1, statuses.stream().filter(s -> s == 201).count(),
                    "Expected exactly one 201, got " + statuses);
            assertEquals(1, statuses.stream().filter(s -> s == 409).count(),
                    "Expected exactly one 409, got " + statuses);
            assertEquals(1, organizations.count());
            assertEquals(1, hospitals.count());
        } finally {
            pool.shutdownNow();
        }
    }

    @Test
    void concurrentDuplicateBranchRegistrationAllowsOnlyOne() throws Exception {
        MvcResult firstResult = mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hospitalOnlyJson("Apex Main", "MAIN", null, "Apex Healthcare Group")))
                .andExpect(status().isCreated())
                .andReturn();
        String orgId = mapper.readTree(firstResult.getResponse().getContentAsString())
                .path("organizationId").asText();

        String body = hospitalOnlyJson("Apex Emergency", "EMERGENCY", orgId, null);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch go = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(2);
        try {
            List<Future<Integer>> futures = new ArrayList<>();
            for (int i = 0; i < 2; i++) {
                futures.add(pool.submit(() -> {
                    ready.countDown();
                    go.await(5, TimeUnit.SECONDS);
                    return mvc.perform(post("/api/v1/hospital-registrations/hospital")
                                    .contentType(MediaType.APPLICATION_JSON)
                                    .content(body))
                            .andReturn()
                            .getResponse()
                            .getStatus();
                }));
            }
            assertTrue(ready.await(5, TimeUnit.SECONDS));
            go.countDown();
            List<Integer> statuses = List.of(
                    futures.get(0).get(10, TimeUnit.SECONDS),
                    futures.get(1).get(10, TimeUnit.SECONDS));
            assertEquals(1, statuses.stream().filter(s -> s == 201).count(),
                    "Expected exactly one 201, got " + statuses);
            assertEquals(1, statuses.stream().filter(s -> s == 409).count(),
                    "Expected exactly one 409, got " + statuses);
        } finally {
            pool.shutdownNow();
        }
    }

    @Test
    void organizationCreateRequiresAuthorizedRoleAndPreservesHospitalTenantIsolation() throws Exception {
        // Unauthenticated POST /api/v1/organizations must be rejected
        mvc.perform(post("/api/v1/organizations")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("organizationName", "Unauthorized Org"))))
                .andExpect(status().isUnauthorized());

        // Provision branch 1 + role accounts
        String branch1Payload = mapper.writeValueAsString(Map.of(
                "name", "Metro Main",
                "code", "MAIN",
                "type", "General Hospital",
                "timeZone", "Asia/Kolkata",
                "organizationName", "Metro Group"));
        JsonNode branch1 = mapper.readTree(mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(branch1Payload))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString());
        String orgId = branch1.path("organizationId").asText();
        String hospitalId1 = branch1.path("hospitalId").asText();
        String token1 = branch1.path("setupToken").asText();

        JsonNode step2b1 = mapper.readTree(mvc.perform(post("/api/v1/hospital-registrations/{hospitalId}/super-admin", hospitalId1)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(superAdminSetupJson(token1, "metro.super1", "metro1")))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString());

        // Provision branch 2 under SAME organization + role accounts
        String branch2Payload = mapper.writeValueAsString(Map.of(
                "name", "Metro City",
                "code", "CITY",
                "type", "General Hospital",
                "timeZone", "Asia/Kolkata",
                "organizationId", orgId));
        JsonNode branch2 = mapper.readTree(mvc.perform(post("/api/v1/hospital-registrations/hospital")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(branch2Payload))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString());
        String hospitalId2 = branch2.path("hospitalId").asText();
        String token2 = branch2.path("setupToken").asText();

        JsonNode step2b2 = mapper.readTree(mvc.perform(post("/api/v1/hospital-registrations/{hospitalId}/super-admin", hospitalId2)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(superAdminSetupJson(token2, "metro.super2", "metro2")))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString());

        // Platform Super Admin approves both branches before hospital accounts can authenticate
        accounts.saveAndFlush(new AuthAccount(
                "metro.platform.approver",
                passwordEncoder.encode("StrongPassphrase9!"),
                "Metro Platform Approver",
                "SUPER_ADMIN",
                null));
        String approverToken = loginPlatform("metro.platform.approver", "StrongPassphrase9!");
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", step2b1.path("registrationId").asText())
                        .header("Authorization", "Bearer " + approverToken))
                .andExpect(status().isOk());
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", step2b2.path("registrationId").asText())
                        .header("Authorization", "Bearer " + approverToken))
                .andExpect(status().isOk());

        // Login as branch 1 Hospital Super Admin & doctor
        String adminToken1 = login(hospitalId1, "metro.super1", "StrongPassphrase9!");
        String doctorToken1 = login(hospitalId1, "metro1.doctor", "StrongPassphrase9!");
        String adminToken2 = login(hospitalId2, "metro.super2", "StrongPassphrase9!");

        // Authorized POST /api/v1/organizations works for HOSPITAL_SUPER_ADMIN
        mvc.perform(post("/api/v1/organizations")
                        .header("Authorization", "Bearer " + adminToken1)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("organizationName", "Metro Diagnostics Group"))))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.organizationName").value("Metro Diagnostics Group"));

        // Doctor cannot create organizations (RBAC unchanged)
        mvc.perform(post("/api/v1/organizations")
                        .header("Authorization", "Bearer " + doctorToken1)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("organizationName", "Doctor Should Not Create"))))
                .andExpect(status().isForbidden());

        // Tenant isolation remains strictly by hospital_uuid even within the SAME organization
        UUID patientUuid = UUID.randomUUID();
        MvcResult createdPatient = mvc.perform(post("/api/v1/patients")
                        .header("Authorization", "Bearer " + adminToken1)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "uuid", patientUuid.toString(),
                                "name", "Branch One Patient",
                                "gender", "Male",
                                "phone", "9876543210"))))
                .andExpect(status().isCreated())
                .andReturn();
        String returnedUuid = mapper.readTree(createdPatient.getResponse().getContentAsString()).path("uuid").asText();
        assertEquals(patientUuid.toString(), returnedUuid);

        // Branch 1 sees its own patient
        mvc.perform(get("/api/v1/patients")
                        .header("Authorization", "Bearer " + adminToken1))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(1));

        // Branch 2 (same organization!) must NOT see branch 1's patient
        mvc.perform(get("/api/v1/patients")
                        .header("Authorization", "Bearer " + adminToken2))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(0));

        // Verify /api/v1/hospitals/me exposes organizationId
        mvc.perform(get("/api/v1/hospitals/me")
                        .header("Authorization", "Bearer " + adminToken1))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.organizationId").value(orgId))
                .andExpect(jsonPath("$.hospitalId").value(hospitalId1));

        // BUG-008: HOSPITAL_SUPER_ADMIN must NOT access platform admin endpoints
        mvc.perform(get("/api/v1/platform/hospital-registrations")
                        .header("Authorization", "Bearer " + adminToken1))
                .andExpect(status().isForbidden());
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/approve", UUID.randomUUID())
                        .header("Authorization", "Bearer " + adminToken1))
                .andExpect(status().isForbidden());
        mvc.perform(post("/api/v1/platform/hospital-registrations/{id}/reject", UUID.randomUUID())
                        .header("Authorization", "Bearer " + adminToken1))
                .andExpect(status().isForbidden());

        // SUPER_ADMIN can also create organizations directly
        AuthAccount platformAdmin = accounts.saveAndFlush(new AuthAccount(
                "platform.org.admin",
                passwordEncoder.encode("StrongPassphrase9!"),
                "Platform Admin",
                "SUPER_ADMIN",
                null));
        assertNotNull(platformAdmin.getId());
        String platformToken = loginPlatform("platform.org.admin", "StrongPassphrase9!");
        mvc.perform(post("/api/v1/organizations")
                        .header("Authorization", "Bearer " + platformToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("organizationName", "Platform Created Group"))))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.organizationName").value("Platform Created Group"));
    }

    private String login(String hospitalId, String username, String password) throws Exception {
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

    private String hospitalOnlyJson(String name, String code, String organizationId, String organizationName) {
        Map<String, Object> body = new java.util.LinkedHashMap<>();
        body.put("name", name);
        body.put("code", code);
        body.put("type", "General Hospital");
        body.put("timeZone", "Asia/Kolkata");
        if (organizationId != null) body.put("organizationId", organizationId);
        if (organizationName != null) body.put("organizationName", organizationName);
        return mapper.writeValueAsString(body);
    }

    private String superAdminSetupJson(String setupToken, String adminUsername, String prefix) {
        return mapper.writeValueAsString(Map.of(
                "setupToken", setupToken,
                "adminUsername", adminUsername,
                "adminPassword", "StrongPassphrase9!",
                "adminFullName", "Super Admin " + prefix,
                "roleAccounts", List.of(
                        Map.of("role", "HOSPITAL_ADMIN", "username", prefix + ".admin", "password", "StrongPassphrase9!"),
                        Map.of("role", "DOCTOR", "username", prefix + ".doctor", "password", "StrongPassphrase9!"),
                        Map.of("role", "NURSE", "username", prefix + ".nurse", "password", "StrongPassphrase9!"),
                        Map.of("role", "STAFF", "username", prefix + ".staff", "password", "StrongPassphrase9!"))));
    }
}
