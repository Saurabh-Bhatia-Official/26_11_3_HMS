package com.caresync.backend.staff;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalOrganization;
import com.caresync.backend.hospital.repository.HospitalOrganizationRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.staff.entity.Department;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffDepartmentRepository;
import com.caresync.backend.staff.repository.StaffRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.ObjectMapper;

import java.time.Instant;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicLong;

import static org.hamcrest.Matchers.hasSize;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * Runs against a real PostgreSQL instance configured via {@code CARESYNC_TEST_DB_URL}
 * (`postgres-test` profile) so Hibernate + PostgreSQL parameter type inference and
 * Flyway migrations are verified end-to-end without H2 tolerance masking SQL errors.
 */
@SpringBootTest
@ActiveProfiles("postgres-test")
@AutoConfigureMockMvc
@Transactional
@EnabledIfEnvironmentVariable(named = "CARESYNC_TEST_DB_URL", matches = ".+")
class StaffPostgresIntegrationTests {
    private static final AtomicLong TEST_HOSPITAL_IDS = new AtomicLong(950_000_000_000L);
    private static final String PASSWORD = "CorrectHorseBattery9!";

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalOrganizationRepository organizations;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired StaffRepository staff;
    @Autowired StaffDepartmentRepository departments;
    @Autowired PasswordEncoder passwordEncoder;

    private Hospital hospitalOne;
    private Hospital hospitalTwo;
    private Department cardiology;
    private Department nursing;
    private String adminOneToken;
    private String adminTwoToken;

    @BeforeEach
    void setUp() throws Exception {
        hospitalOne = newHospital("PG Staff Hospital One");
        hospitalTwo = newHospital("PG Staff Hospital Two");
        cardiology = departments.saveAndFlush(new Department(hospitalOne.getHospitalId(), "Cardiology", ""));
        nursing = departments.saveAndFlush(new Department(hospitalOne.getHospitalId(), "Nursing", ""));

        String adminOne = createMember(hospitalOne, MembershipRole.HOSPITAL_ADMIN);
        String adminTwo = createMember(hospitalTwo, MembershipRole.HOSPITAL_ADMIN);

        staff.saveAndFlush(new StaffMember(
                hospitalOne.getHospitalId(), "Dr. Vikram Rao", "Male", null, "9876500001",
                "vikram.rao@pgtest.org", "", "doctor", cardiology, "MD", "PG-MCI-101",
                null, "Cardiology", 75000, 35000, 7, 30, true));
        staff.saveAndFlush(new StaffMember(
                hospitalOne.getHospitalId(), "Sister Anjali Nair", "Female", null, "9876500002",
                "anjali.nair@pgtest.org", "", "nurse", nursing, "B.Sc Nursing", "PG-INC-202",
                null, "", 0, 0, 7, 30, true));
        staff.saveAndFlush(new StaffMember(
                hospitalOne.getHospitalId(), "RameshInactive", "Male", null, "9876500003",
                "ramesh@pgtest.org", "", "reception", nursing, "BA", "PG-REC-303",
                null, "", 0, 0, 7, 30, false));
        StaffMember deletedStaff = new StaffMember(
                hospitalOne.getHospitalId(), "Deleted Vikram", "Male", null, "9876500099",
                "deleted.vikram@pgtest.org", "", "doctor", cardiology, "MBBS", "PG-DEL-999",
                null, "Cardiology", 50000, 25000, 7, 30, true);
        deletedStaff.markDeleted();
        staff.saveAndFlush(deletedStaff);
        staff.saveAndFlush(new StaffMember(
                hospitalTwo.getHospitalId(), "Other Hospital Vikram", "Male", null, "9876500001",
                "other.vikram@pgtest.org", "", "doctor", null, "MD", "PG-MCI-101",
                null, "Cardiology", 75000, 35000, 7, 30, true));

        adminOneToken = login(adminOne, hospitalOne);
        adminTwoToken = login(adminTwo, hospitalTwo);
    }

    @Test
    void staffEndpointsSupportAllFiltersSearchNullsAndIsolationOnPostgres() throws Exception {
        // 1. GET /api/staff without optional filters (all nullable parameters null)
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(3)));

        // 2. GET /api/staff/page without optional filters
        mvc.perform(get("/api/staff/page").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(3))
                .andExpect(jsonPath("$.items[0].name").value("Dr. Vikram Rao"));

        // 3. Search by staff name
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("query", "vikram"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Dr. Vikram Rao"));

        // 4. Search by email
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("query", "anjali.nair@pgtest"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Sister Anjali Nair"));

        // 5. Search by phone
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("query", "9876500003"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("RameshInactive"));

        // 6. Search by registration number
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("query", "pg-inc-202"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Sister Anjali Nair"));

        // 7. Role filter
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("role", "DOCTOR"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Dr. Vikram Rao"));

        // 8. Department filter
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken))
                        .param("departmentId", nursing.getId().toString()))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(2)));

        // 9. Active / inactive filters
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("active", "true"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(2)));
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("active", "false"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("RameshInactive"));

        // 10. Combined filters
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken))
                        .param("query", "anjali")
                        .param("role", "nurse")
                        .param("departmentId", nursing.getId().toString())
                        .param("active", "true"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Sister Anjali Nair"));

        // 11. Empty search string
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)).param("query", ""))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(3)));

        // 12. Hospital-wise isolation (hospitalTwo sees only its 1 staff member)
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminTwoToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].name").value("Other Hospital Vikram"));
    }

    @Test
    void syncPulledCollectionEndpointsReturn200WithoutOptionalFiltersOnPostgres() throws Exception {
        mvc.perform(get("/api/staff").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/facilities/beds").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/appointments").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/lab/orders").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/lab/orders/page").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/lab/orders/page").header("Authorization", bearer(adminOneToken))
                        .param("status", "pending"))
                .andExpect(status().isOk());
        mvc.perform(get("/api/pharmacy/medicines").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/pharmacy/medicines/page").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/pharmacy/medicines/page").header("Authorization", bearer(adminOneToken))
                        .param("query", "para")
                        .param("category", "analgesic"))
                .andExpect(status().isOk());
        mvc.perform(get("/api/billing/invoices").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/billing/invoices/page").header("Authorization", bearer(adminOneToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/billing/invoices/page").header("Authorization", bearer(adminOneToken))
                        .param("query", "INV")
                        .param("status", "paid")
                        .param("invoiceType", "opd"))
                .andExpect(status().isOk());
    }

    private Hospital newHospital(String name) {
        long publicId = TEST_HOSPITAL_IDS.getAndIncrement();
        Instant now = Instant.now();
        HospitalOrganization org = organizations.saveAndFlush(
                new HospitalOrganization(UUID.randomUUID(), name + " Group", now, now));
        Hospital hospital = new Hospital(UUID.randomUUID(), org.getId(), name,
                UUID.randomUUID().toString().substring(0, 8).toUpperCase(), "Clinic",
                null, null, null, null, now);
        hospital.approve(publicId);
        return hospitals.saveAndFlush(hospital);
    }

    private String createMember(Hospital hospital, MembershipRole role) {
        String username = "pg-" + role.name().toLowerCase() + "-" + UUID.randomUUID();
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username,
                passwordEncoder.encode(PASSWORD), role.name(), role.name(), hospital.getHospitalId()));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, role, Instant.now()));
        return username;
    }

    private String login(String username, Hospital hospital) throws Exception {
        MvcResult result = mvc.perform(post("/api/auth/hospital-login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of(
                                "username", username,
                                "password", PASSWORD,
                                "hospitalId", hospital.getHospitalId().toString()))))
                .andExpect(status().isOk())
                .andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }

    private static String bearer(String token) {
        return "Bearer " + token;
    }
}
