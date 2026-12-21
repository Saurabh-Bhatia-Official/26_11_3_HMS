package com.caresync.backend.staff;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.staff.entity.Department;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffDepartmentRepository;
import com.caresync.backend.staff.repository.StaffRepository;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.time.Instant;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicLong;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.hamcrest.Matchers.hasSize;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-staff-test-secret-change-before-deployment",
        "spring.datasource.url=jdbc:h2:mem:caresync-staff-controller-test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE",
        "spring.datasource.driver-class-name=org.h2.Driver",
        "spring.jpa.database-platform=org.hibernate.dialect.H2Dialect"
})
@AutoConfigureMockMvc
class StaffControllerTests {
    private static final AtomicLong HOSPITAL_IDS = new AtomicLong(910_000_000_000L);
    private static final String PASSWORD = "CorrectHorseBattery9!";

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired StaffRepository staff;
    @Autowired StaffDepartmentRepository departments;
    @Autowired PasswordEncoder passwordEncoder;

    private Hospital hospitalOne;
    private Hospital hospitalTwo;
    private String adminOne;
    private String adminTwo;
    private String accountsUser;

    @BeforeEach
    void setUp() {
        hospitalOne = newHospital("Staff Test Hospital One");
        hospitalTwo = newHospital("Staff Test Hospital Two");
        adminOne = createMember(hospitalOne, MembershipRole.HOSPITAL_ADMIN);
        adminTwo = createMember(hospitalTwo, MembershipRole.HOSPITAL_ADMIN);
        accountsUser = createMember(hospitalOne, MembershipRole.ACCOUNTS);
    }

    @Test
    void createRetryCrudAndSoftDeletePreserveHistoricalRecord() throws Exception {
        String token = login(adminOne, hospitalOne);
        String uuid = UUID.randomUUID().toString();
        Map<String, Object> request = staffRequest("Rina Das", "nurse", uuid);
        request.put("hospitalId", hospitalTwo.getHospitalId());

        MvcResult created = mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(request)))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.uuid").value(uuid)).andReturn();
        long id = mapper.readTree(created.getResponse().getContentAsString()).path("id").asLong();
        assertEquals(hospitalOne.getHospitalId(), staff.findById(id).orElseThrow().getHospitalId());

        mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(request)))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.id").value(id));

        Map<String, Object> conflictingRetry = new HashMap<>(request);
        conflictingRetry.put("name", "Different person");
        mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(conflictingRetry)))
                .andExpect(status().isConflict());

        mvc.perform(get("/api/staff/{id}", id).header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.name").value("Rina Das"));

        Map<String, Object> update = new HashMap<>(request);
        update.put("name", "Rina Das Updated");
        update.put("active", false);
        mvc.perform(put("/api/staff/{id}", id).header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(update)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.active").value(false));

        mvc.perform(delete("/api/staff/{id}", id).header("Authorization", bearer(token)))
                .andExpect(status().isNoContent());
        mvc.perform(get("/api/staff/{id}", id).header("Authorization", bearer(token)))
                .andExpect(status().isNotFound());
        assertTrue(staff.findByUuid(uuid).orElseThrow().isDeleted());
        mvc.perform(get("/api/staff/page").header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.totalElements").value(0));
    }

    @Test
    void listAndPageAreTenantScopedSearchableFilterableAndBounded() throws Exception {
        String token = login(adminOne, hospitalOne);
        String otherToken = login(adminTwo, hospitalTwo);
        Department department = departments.saveAndFlush(new Department(hospitalOne.getHospitalId(), "Nursing", ""));
        staff.saveAndFlush(newStaff(hospitalOne.getHospitalId(), "Ada Nurse", "nurse", true, department));
        staff.saveAndFlush(newStaff(hospitalOne.getHospitalId(), "Bea Nurse", "nurse", false));
        staff.saveAndFlush(newStaff(hospitalOne.getHospitalId(), "Eve Nurse", "nurse", true, department));
        staff.saveAndFlush(newStaff(hospitalOne.getHospitalId(), "Cal Doctor", "doctor", true));
        staff.saveAndFlush(newStaff(hospitalTwo.getHospitalId(), "Other Tenant Nurse", "nurse", true));

        mvc.perform(get("/api/staff/page").header("Authorization", bearer(token))
                        .param("query", "nurse").param("role", "nurse").param("departmentId", department.getId().toString())
                        .param("active", "true").param("page", "0")
                        .param("size", "1").param("sortBy", "name").param("sortDirection", "DESC"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.items", hasSize(1)))
                .andExpect(jsonPath("$.items[0].name").value("Eve Nurse"))
                .andExpect(jsonPath("$.page").value(0)).andExpect(jsonPath("$.size").value(1))
                .andExpect(jsonPath("$.totalElements").value(2)).andExpect(jsonPath("$.totalPages").value(2));

        MvcResult legacyList = mvc.perform(get("/api/staff").header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andReturn();
        JsonNode list = mapper.readTree(legacyList.getResponse().getContentAsString());
        assertEquals(4, list.size());
        assertTrue(list.toString().contains("Ada Nurse"));
        assertTrue(!list.toString().contains("Other Tenant Nurse"));

        mvc.perform(get("/api/staff/page").header("Authorization", bearer(otherToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.totalElements").value(1));
    }

    @Test
    void searchSupportsNameEmailPhoneRegNoEmptyStringsAndDeletedExclusion() throws Exception {
        String token = login(adminOne, hospitalOne);
        Department cardiology = departments.saveAndFlush(new Department(hospitalOne.getHospitalId(), "Cardiology", ""));
        Department pharmacyDept = departments.saveAndFlush(new Department(hospitalOne.getHospitalId(), "Pharmacy", ""));

        staff.saveAndFlush(new StaffMember(
                hospitalOne.getHospitalId(), "Dr. Aarav Mehta", "Male", null, "9811122233",
                "aarav.mehta@caresync.org", "", "doctor", cardiology, "MD", "MCI-CARD-77",
                null, "Cardiology", 80000, 40000, 7, 30, true));
        staff.saveAndFlush(new StaffMember(
                hospitalOne.getHospitalId(), "Neha Kapoor", "Female", null, "9900088877",
                "neha.kapoor@caresync.org", "", "pharmacist", pharmacyDept, "B.Pharm", "PHARM-42",
                null, "", 0, 0, 7, 30, false));
        StaffMember deletedMember = new StaffMember(
                hospitalOne.getHospitalId(), "Deleted Aarav", "Male", null, "9811100000",
                "deleted.aarav@caresync.org", "", "doctor", cardiology, "MBBS", "MCI-DEL-99",
                null, "Cardiology", 50000, 25000, 7, 30, true);
        deletedMember.markDeleted();
        staff.saveAndFlush(deletedMember);
        staff.saveAndFlush(new StaffMember(
                hospitalTwo.getHospitalId(), "Hospital Two Aarav", "Male", null, "9811122233",
                "aarav.two@caresync.org", "", "doctor", null, "MD", "MCI-CARD-77",
                null, "Cardiology", 80000, 40000, 7, 30, true));

        // Search by name (case-insensitive, excludes deleted and cross-hospital)
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("query", "AARAV"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Dr. Aarav Mehta"));

        // Search by email
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("query", "neha.kapoor@caresync"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Neha Kapoor"));

        // Search by phone
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("query", "98111222"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Dr. Aarav Mehta"));

        // Search by registration number
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("query", "pharm-42"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Neha Kapoor"));

        // Empty / whitespace search strings return all non-deleted active+inactive hospital staff
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("query", ""))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(2)));
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("query", "   "))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(2)));

        // Role, department, active/inactive, and combined filters
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("role", "DOCTOR"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Dr. Aarav Mehta"));
        mvc.perform(get("/api/staff").header("Authorization", bearer(token))
                        .param("departmentId", pharmacyDept.getId().toString()))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Neha Kapoor"));
        mvc.perform(get("/api/staff").header("Authorization", bearer(token)).param("active", "false"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Neha Kapoor"));
        mvc.perform(get("/api/staff").header("Authorization", bearer(token))
                        .param("query", "mehta")
                        .param("role", "doctor")
                        .param("departmentId", cardiology.getId().toString())
                        .param("active", "true"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Dr. Aarav Mehta"));
    }

    @Test
    void crossHospitalReadUpdateAndDeleteAreNotFound() throws Exception {
        StaffMember target = staff.saveAndFlush(newStaff(hospitalOne.getHospitalId(), "Tenant One Staff", "staff", true));
        String otherToken = login(adminTwo, hospitalTwo);
        Map<String, Object> update = staffRequest("Attempted edit", "staff", null);

        mvc.perform(get("/api/staff/{id}", target.getId()).header("Authorization", bearer(otherToken)))
                .andExpect(status().isNotFound());
        mvc.perform(put("/api/staff/{id}", target.getId()).header("Authorization", bearer(otherToken))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(update)))
                .andExpect(status().isNotFound());
        mvc.perform(delete("/api/staff/{id}", target.getId()).header("Authorization", bearer(otherToken)))
                .andExpect(status().isNotFound());
        assertTrue(staff.findByIdAndHospitalIdAndDeletedFalse(target.getId(), hospitalOne.getHospitalId()).isPresent());
    }

    @Test
    void unauthorizedRoleAndInvalidPaginationAreRejected() throws Exception {
        mvc.perform(get("/api/staff")).andExpect(status().isUnauthorized());
        String token = login(accountsUser, hospitalOne);
        mvc.perform(get("/api/staff").header("Authorization", bearer(token))).andExpect(status().isForbidden());
        mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(staffRequest("No Access", "staff", null))))
                .andExpect(status().isForbidden());
        String adminToken = login(adminOne, hospitalOne);
        mvc.perform(get("/api/staff/page").header("Authorization", bearer(adminToken)).param("size", "101"))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/staff/page").header("Authorization", bearer(adminToken)).param("page", "-1"))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/staff/page").header("Authorization", bearer(adminToken)).param("sortBy", "email"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void departmentReferenceMustBelongToCurrentHospitalAndValidationIsConsistent() throws Exception {
        Department foreignDepartment = departments.saveAndFlush(new Department(hospitalTwo.getHospitalId(), "Foreign", ""));
        String token = login(adminOne, hospitalOne);
        Map<String, Object> invalidDepartment = staffRequest("Wrong Department", "staff", null);
        invalidDepartment.put("departmentId", foreignDepartment.getId());

        mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(invalidDepartment)))
                .andExpect(status().isNotFound());

        Map<String, Object> invalidPhone = staffRequest("Invalid Phone", "staff", null);
        invalidPhone.put("phone", "123");
        mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(invalidPhone)))
                .andExpect(status().isBadRequest());
    }

    private Hospital newHospital(String name) {
        long publicId = HOSPITAL_IDS.getAndIncrement();
        Hospital hospital = new Hospital(UUID.randomUUID(), name, UUID.randomUUID().toString().substring(0, 8), "Clinic",
                null, null, null, null, Instant.now());
        hospital.approve(publicId);
        return hospitals.saveAndFlush(hospital);
    }

    private String createMember(Hospital hospital, MembershipRole role) {
        String username = role.name().toLowerCase() + "-" + UUID.randomUUID();
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username,
                passwordEncoder.encode(PASSWORD), role.name(), role.name(), hospital.getHospitalId()));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, role, Instant.now()));
        return username;
    }

    private String login(String username, Hospital hospital) throws Exception {
        MvcResult result = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("username", username, "password", PASSWORD,
                                "hospitalId", hospital.getHospitalId().toString()))))
                .andExpect(status().isOk()).andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }

    private Map<String, Object> staffRequest(String name, String role, String uuid) {
        Map<String, Object> request = new HashMap<>();
        request.put("name", name);
        request.put("gender", "Other");
        request.put("phone", "9876543210");
        request.put("role", role);
        request.put("consultationFeePaise", 0);
        request.put("followupFeePaise", 0);
        if (uuid != null) request.put("uuid", uuid);
        return request;
    }

    private static StaffMember newStaff(long hospitalId, String name, String role, boolean active) {
        return new StaffMember(hospitalId, name, "Other", null, "9876543210", null, "", role, null,
                "", null, null, "", 0, 0, 7, 30, active);
    }

    private static StaffMember newStaff(long hospitalId, String name, String role, boolean active, Department department) {
        return new StaffMember(hospitalId, name, "Other", null, "9876543210", null, "", role, department,
                "", null, null, "", 0, 0, 7, 30, active);
    }

    private static String bearer(String token) { return "Bearer " + token; }
}
