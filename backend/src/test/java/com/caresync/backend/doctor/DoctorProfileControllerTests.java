package com.caresync.backend.doctor;

import com.caresync.backend.department.entity.Department;
import com.caresync.backend.department.repository.DepartmentRepository;
import com.caresync.backend.doctor.entity.DoctorProfile;
import com.caresync.backend.doctor.repository.DoctorStaffLinkAuditEventRepository;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.repository.HospitalRegistrationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.entity.MembershipStatus;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.security.SecurityAuditEventRepository;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.jdbc.core.JdbcTemplate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = "caresync.security.jwt-secret=doctor-test-secret-keep-this-only-for-tests-123456")
@AutoConfigureMockMvc
class DoctorProfileControllerTests {
    @Autowired MockMvc mvc;
    @Autowired JdbcTemplate jdbc;
    @Autowired ObjectMapper mapper;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalRegistrationRepository registrations;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired MembershipAuditEventRepository membershipAudits;
    @Autowired DoctorProfileRepository doctors;
    @Autowired DoctorStaffLinkAuditEventRepository staffLinkAudits;
    @Autowired StaffRepository staff;
    @Autowired DepartmentRepository departments;
    @Autowired PatientRepository patients;
    @Autowired RefreshTokenRepository refreshTokens;
    @Autowired SecurityAuditEventRepository securityAudits;

    @BeforeEach
    void clearOnlyTestSchemaRowsInForeignKeyOrder() {
        jdbc.update("delete from appointment_events");
        jdbc.update("delete from appointments");
        refreshTokens.deleteAll();
        membershipAudits.deleteAll();
        jdbc.update("delete from doctor_schedule_exceptions");
        jdbc.update("delete from doctor_schedules");
        jdbc.update("delete from doctor_profile_staff_link_audit_events");
        doctors.deleteAll();
        staff.deleteAll();
        memberships.deleteAll();
        patients.deleteAll();
        departments.deleteAll();
        registrations.deleteAll();
        securityAudits.deleteAll();
        hospitals.deleteAll();
        accounts.deleteAll();
    }

    @Test
    void hospitalAdminCanProvisionAndListDoctorProfileFromActiveDoctorMembership() throws Exception {
        Hospital hospital = hospital("Doctor Profile Hospital", 246_789_012_001L);
        String adminToken = accountWithToken(hospital, MembershipRole.ADMIN, "doctor-profile-admin");
        HospitalMembership doctorMembership = membership(hospital, MembershipRole.DOCTOR, "doctor-member-one");

        String response = mvc.perform(post("/api/v1/doctors").header("Authorization", bearer(adminToken))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(doctorMembership.getId(), null)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.displayName").value("Doctor Profile User"))
                .andExpect(jsonPath("$.registrationReferenceVerified").value(false))
                .andExpect(jsonPath("$.active").value(true))
                .andReturn().getResponse().getContentAsString();
        String profileId = mapper.readTree(response).path("id").asText();

        mvc.perform(get("/api/v1/doctors").header("Authorization", bearer(adminToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.items.length()").value(1));
        mvc.perform(get("/api/v1/doctors/{id}", profileId).header("Authorization", bearer(adminToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.membershipId").value(doctorMembership.getId().toString()));
        mvc.perform(patch("/api/v1/doctors/{id}/status", profileId).header("Authorization", bearer(adminToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"active\":false}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.active").value(false));
    }

    @Test
    void cannotAssignWrongRoleOrAnotherHospitalsDoctorMembership() throws Exception {
        Hospital first = hospital("Doctor Tenant One", 246_789_012_002L);
        Hospital second = hospital("Doctor Tenant Two", 246_789_012_003L);
        String firstAdmin = accountWithToken(first, MembershipRole.HOSPITAL_SUPER_ADMIN, "doctor-tenant-admin-one");
        HospitalMembership secondDoctor = membership(second, MembershipRole.DOCTOR, "doctor-tenant-member-two");
        HospitalMembership firstReception = membership(first, MembershipRole.RECEPTIONIST, "doctor-tenant-reception");

        mvc.perform(post("/api/v1/doctors").header("Authorization", bearer(firstAdmin))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(secondDoctor.getId(), null)))
                .andExpect(status().isConflict());
        mvc.perform(post("/api/v1/doctors").header("Authorization", bearer(firstAdmin))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(firstReception.getId(), null)))
                .andExpect(status().isConflict());
    }

    @Test
    void receptionistCannotManageProfilesAndDoctorCanReadOnlyOwnProfile() throws Exception {
        Hospital hospital = hospital("Doctor Self Profile Hospital", 246_789_012_004L);
        String adminToken = accountWithToken(hospital, MembershipRole.ADMIN, "doctor-self-admin");
        HospitalMembership doctorMembership = membership(hospital, MembershipRole.DOCTOR, "doctor-self-member");
        HospitalMembership anotherDoctorMembership = membership(hospital, MembershipRole.DOCTOR, "doctor-self-member-two");
        HospitalMembership receptionistMembership = membership(hospital, MembershipRole.RECEPTIONIST, "doctor-self-reception");
        DoctorProfile own = profile(hospital, doctorMembership);
        DoctorProfile other = profile(hospital, anotherDoctorMembership);
        String doctorToken = login(hospital, "doctor-self-member");
        String receptionistToken = login(hospital, "doctor-self-reception");

        mvc.perform(get("/api/v1/doctors/{id}", own.getId()).header("Authorization", bearer(doctorToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/doctors/{id}", other.getId()).header("Authorization", bearer(doctorToken)))
                .andExpect(status().isNotFound());
        mvc.perform(patch("/api/v1/doctors/{id}/status", own.getId())
                        .header("Authorization", bearer(receptionistToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"active\":false}"))
                .andExpect(status().isForbidden());
    }

    @Test
    void departmentAssignmentMustBeActiveAndHospitalScoped() throws Exception {
        Hospital first = hospital("Doctor Department One", 246_789_012_005L);
        Hospital second = hospital("Doctor Department Two", 246_789_012_006L);
        String adminToken = accountWithToken(first, MembershipRole.ADMIN, "doctor-department-admin");
        HospitalMembership doctorMembership = membership(first, MembershipRole.DOCTOR, "doctor-department-member");
        Department otherDepartment = new Department(UUID.randomUUID(), second, "CARDIO", "Cardiology", null, Instant.now());
        departments.saveAndFlush(otherDepartment);

        mvc.perform(post("/api/v1/doctors").header("Authorization", bearer(adminToken))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(createJson(doctorMembership.getId(), otherDepartment.getId())))
                .andExpect(status().isConflict());
    }

    @Test
    void administratorCanCreateTenantScopedStaffMappingAndRetryWithoutDuplicateAudit() throws Exception {
        Hospital hospital = hospital("Doctor Staff Link Hospital", 246_789_012_007L);
        String adminToken = accountWithToken(hospital, MembershipRole.HOSPITAL_ADMIN, "doctor-staff-link-admin");
        HospitalMembership membership = membership(hospital, MembershipRole.DOCTOR, "doctor-staff-link-member");
        DoctorProfile profile = profile(hospital, membership);
        StaffMember staffDoctor = staffDoctor(hospital, "Verified Doctor");
        String body = "{\"staffId\":" + staffDoctor.getId()
                + ",\"reason\":\"Verified hospital staff assignment\"}";

        mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                        .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.membershipId").value(membership.getId().toString()))
                .andExpect(jsonPath("$.staffId").value(staffDoctor.getId()));
        mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                        .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk());

        org.junit.jupiter.api.Assertions.assertEquals(staffDoctor.getId(),
                doctors.findById(profile.getId()).orElseThrow().getStaffId());
        org.junit.jupiter.api.Assertions.assertEquals(1,
                staffLinkAudits.countByHospitalUuidAndDoctorUuid(hospital.getId(), profile.getId()));
    }

    @Test
    void mappingRejectsMissingReasonWrongTenantInactiveAndNonDoctorStaff() throws Exception {
        Hospital first = hospital("Doctor Staff Link Tenant One", 246_789_012_008L);
        Hospital second = hospital("Doctor Staff Link Tenant Two", 246_789_012_009L);
        String adminToken = accountWithToken(first, MembershipRole.ADMIN, "doctor-staff-link-tenant-admin");
        HospitalMembership membership = membership(first, MembershipRole.DOCTOR, "doctor-staff-link-tenant-member");
        DoctorProfile profile = profile(first, membership);
        StaffMember otherHospitalDoctor = staffDoctor(second, "Other Hospital Doctor");
        StaffMember inactive = staffDoctor(first, "Inactive Doctor");
        inactive.update(inactive.getName(), inactive.getGender(), inactive.getDob(), inactive.getPhone(),
                inactive.getEmail(), inactive.getAddress(), inactive.getRole(), inactive.getDepartment(),
                inactive.getQualification(), inactive.getRegistrationNumber(), inactive.getPhotoPath(),
                inactive.getSpecialisation(), inactive.getConsultationFeePaise(), inactive.getFollowupFeePaise(),
                inactive.getFollowupDays(), inactive.getMaxSlotsPerDay(), false);
        staff.saveAndFlush(inactive);
        StaffMember nonDoctor = staffMember(first, "Reception Staff", "RECEPTIONIST", true);

        mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                        .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"staffId\":" + inactive.getId() + "}"))
                .andExpect(status().isBadRequest());
        for (StaffMember rejected : List.of(otherHospitalDoctor, inactive, nonDoctor)) {
            mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                            .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON)
                            .content("{\"staffId\":" + rejected.getId()
                                    + ",\"reason\":\"Verified assignment\"}"))
                    .andExpect(status().isConflict());
        }
        org.junit.jupiter.api.Assertions.assertNull(doctors.findById(profile.getId()).orElseThrow().getStaffId());
        org.junit.jupiter.api.Assertions.assertEquals(0, staffLinkAudits.count());
    }

    @Test
    void mappingCannotBeReplacedOrClaimedByAnotherProfileAndRoleBoundaryIsEnforced() throws Exception {
        Hospital hospital = hospital("Doctor Staff Link Uniqueness Hospital", 246_789_012_010L);
        String adminToken = accountWithToken(hospital, MembershipRole.ADMIN, "doctor-staff-link-unique-admin");
        HospitalMembership firstMembership = membership(hospital, MembershipRole.DOCTOR, "doctor-staff-link-first");
        HospitalMembership secondMembership = membership(hospital, MembershipRole.DOCTOR, "doctor-staff-link-second");
        DoctorProfile first = profile(hospital, firstMembership);
        DoctorProfile second = profile(hospital, secondMembership);
        StaffMember firstStaff = staffDoctor(hospital, "First Doctor");
        StaffMember secondStaff = staffDoctor(hospital, "Second Doctor");
        mvc.perform(put("/api/v1/doctors/{id}/staff-link", first.getId())
                        .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"staffId\":" + firstStaff.getId() + ",\"reason\":\"Verified mapping\"}"))
                .andExpect(status().isOk());

        mvc.perform(put("/api/v1/doctors/{id}/staff-link", first.getId())
                        .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"staffId\":" + secondStaff.getId() + ",\"reason\":\"Replace mapping\"}"))
                .andExpect(status().isConflict());
        mvc.perform(put("/api/v1/doctors/{id}/staff-link", second.getId())
                        .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"staffId\":" + firstStaff.getId() + ",\"reason\":\"Duplicate staff mapping\"}"))
                .andExpect(status().isConflict());
        mvc.perform(post("/api/v1/doctors").header("Authorization", bearer(adminToken))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(firstMembership.getId(), null)))
                .andExpect(status().isConflict());

        for (MembershipRole role : List.of(MembershipRole.DOCTOR, MembershipRole.NURSE,
                MembershipRole.RECEPTIONIST, MembershipRole.ACCOUNTS)) {
            String token = accountWithToken(hospital, role, "doctor-staff-link-denied-" + role.name().toLowerCase());
            mvc.perform(put("/api/v1/doctors/{id}/staff-link", second.getId())
                            .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                            .content("{\"staffId\":" + secondStaff.getId() + ",\"reason\":\"Denied role\"}"))
                    .andExpect(status().isForbidden());
        }
        mvc.perform(put("/api/v1/doctors/{id}/staff-link", second.getId())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"staffId\":" + secondStaff.getId() + ",\"reason\":\"Unauthenticated\"}"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void everyHospitalAdministratorRoleCanCreateAStaffMapping() throws Exception {
        Hospital hospital = hospital("Doctor Staff Link Roles Hospital", 246_789_012_012L);
        for (MembershipRole role : List.of(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN)) {
            String suffix = role.name().toLowerCase();
            String token = accountWithToken(hospital, role, "doctor-staff-link-allowed-" + suffix);
            HospitalMembership member = membership(hospital, MembershipRole.DOCTOR,
                    "doctor-staff-link-doctor-" + suffix);
            DoctorProfile profile = profile(hospital, member);
            StaffMember staffDoctor = staffDoctor(hospital, "Mapped " + suffix);
            mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                            .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                            .content("{\"staffId\":" + staffDoctor.getId()
                                    + ",\"reason\":\"Verified by hospital administrator\"}"))
                    .andExpect(status().isOk());
        }
    }

    @Test
    void tenantCompositeStaffForeignKeyRejectsCrossHospitalProfileLink() throws Exception {
        Hospital first = hospital("Doctor Staff FK Tenant One", 246_789_012_013L);
        Hospital second = hospital("Doctor Staff FK Tenant Two", 246_789_012_014L);
        HospitalMembership firstMember = membership(first, MembershipRole.DOCTOR, "doctor-staff-fk-one");
        DoctorProfile profile = profile(first, firstMember);
        StaffMember otherStaff = staffDoctor(second, "Foreign Staff Doctor");

        jdbc.execute("alter table staff add column hospital_uuid uuid");
        jdbc.update("update staff s set hospital_uuid = (select h.hospital_uuid from hospitals h where h.hospital_id = s.hospital_id)");
        jdbc.execute("alter table staff add constraint uk_test_staff_id_hospital unique (id, hospital_uuid)");
        jdbc.execute("alter table doctor_profiles add constraint fk_test_profile_staff_hospital "
                + "foreign key (staff_id, hospital_uuid) references staff (id, hospital_uuid)");
        try {
            org.junit.jupiter.api.Assertions.assertThrows(org.springframework.dao.DataIntegrityViolationException.class,
                    () -> jdbc.update("update doctor_profiles set staff_id=? where doctor_uuid=?",
                            otherStaff.getId(), profile.getId()));
        } finally {
            jdbc.execute("alter table doctor_profiles drop constraint if exists fk_test_profile_staff_hospital");
            jdbc.execute("alter table staff drop constraint if exists uk_test_staff_id_hospital");
            jdbc.execute("alter table staff drop column if exists hospital_uuid");
        }
    }

    @Test
    void platformSuperAdminCannotLinkAndAuditFailureRollsBackMapping() throws Exception {
        Hospital hospital = hospital("Doctor Staff Link Audit Hospital", 246_789_012_011L);
        String adminToken = accountWithToken(hospital, MembershipRole.ADMIN, "doctor-staff-link-audit-admin");
        HospitalMembership membership = membership(hospital, MembershipRole.DOCTOR, "doctor-staff-link-audit-member");
        DoctorProfile profile = profile(hospital, membership);
        StaffMember staffDoctor = staffDoctor(hospital, "Audit Doctor");
        AuthAccount platform = accounts.saveAndFlush(new AuthAccount("doctor-staff-link-platform",
                passwordEncoder.encode("StrongPassword9!"), "Platform Admin", "SUPER_ADMIN", null));
        String platformToken = loginPlatform(platform.getUsername());

        mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                        .header("Authorization", bearer(platformToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"staffId\":" + staffDoctor.getId() + ",\"reason\":\"Platform attempt\"}"))
                .andExpect(status().isForbidden());

        jdbc.execute("alter table doctor_profile_staff_link_audit_events add constraint ck_test_audit_failure check (reason <> 'force audit failure')");
        try {
            var response = mvc.perform(put("/api/v1/doctors/{id}/staff-link", profile.getId())
                            .header("Authorization", bearer(adminToken)).contentType(MediaType.APPLICATION_JSON)
                            .content("{\"staffId\":" + staffDoctor.getId() + ",\"reason\":\"force audit failure\"}"))
                    .andReturn();
            org.junit.jupiter.api.Assertions.assertTrue(response.getResponse().getStatus() >= 400,
                    "An audit persistence failure must fail the request");
            // Check the database after the HTTP response: status alone does not prove rollback.
            org.junit.jupiter.api.Assertions.assertNull(doctors.findById(profile.getId()).orElseThrow().getStaffId());
            org.junit.jupiter.api.Assertions.assertEquals(0, staffLinkAudits.count());
        } finally {
            jdbc.execute("alter table doctor_profile_staff_link_audit_events drop constraint if exists ck_test_audit_failure");
        }
    }

    private Hospital hospital(String name, long publicId) {
        Hospital hospital = new Hospital(UUID.randomUUID(), name, name.substring(0, 3), "Clinic",
                null, null, null, null, Instant.now());
        hospital.approve(publicId);
        return hospitals.saveAndFlush(hospital);
    }

    private String accountWithToken(Hospital hospital, MembershipRole role, String username) throws Exception {
        membership(hospital, role, username);
        return login(hospital, username);
    }

    private HospitalMembership membership(Hospital hospital, MembershipRole role, String username) {
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username, passwordEncoder.encode("StrongPassword9!"),
                "Doctor Profile User", role.name(), hospital.getHospitalId()));
        return memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, role, Instant.now()));
    }

    private DoctorProfile profile(Hospital hospital, HospitalMembership membership) {
        return doctors.saveAndFlush(new DoctorProfile(UUID.randomUUID(), hospital, membership, null,
                "Internal Medicine", "MBBS", null, Instant.now()));
    }

    private StaffMember staffDoctor(Hospital hospital, String name) {
        return staffMember(hospital, name, "DOCTOR", true);
    }

    private StaffMember staffMember(Hospital hospital, String name, String role, boolean active) {
        return staff.saveAndFlush(new StaffMember(hospital.getHospitalId(), name, "Other", null,
                "555-0100", null, "", role, null, "MBBS", null, null,
                "General", 0, 0, 7, 30, active));
    }

    private String loginPlatform(String username) throws Exception {
        String response = mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"" + username + "\",\"password\":\"StrongPassword9!\",\"loginType\":\"SUPER_ADMIN\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return mapper.readTree(response).path("accessToken").asText();
    }

    private String login(Hospital hospital, String username) throws Exception {
        String request = "{\"username\":\"" + username + "\",\"password\":\"StrongPassword9!\",\"hospitalId\":\""
                + hospital.getHospitalId() + "\"}";
        String response = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content(request))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return mapper.readTree(response).path("accessToken").asText();
    }

    private static String createJson(UUID membershipId, UUID departmentId) {
        return "{\"membershipId\":\"" + membershipId + "\",\"departmentId\":"
                + (departmentId == null ? "null" : "\"" + departmentId + "\"")
                + ",\"specialization\":\"Cardiology\",\"qualification\":\"MBBS, MD\","
                + "\"registrationReference\":\"REG-UNVERIFIED-1\"}";
    }

    private static String bearer(String token) { return "Bearer " + token; }
}
