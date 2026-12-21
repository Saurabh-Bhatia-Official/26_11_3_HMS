package com.caresync.backend.ipd;

import com.caresync.backend.facility.entity.*;
import com.caresync.backend.facility.repository.*;
import com.caresync.backend.doctor.entity.DoctorProfile;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.ipd.repository.*;
import com.caresync.backend.membership.entity.*;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.reference.*;
import com.caresync.backend.security.*;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import tools.jackson.databind.ObjectMapper;
import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=ipd-test-secret-only-for-tests-123456789",
        "spring.datasource.url=jdbc:h2:mem:caresync_ipd_test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE",
        "spring.datasource.driver-class-name=org.h2.Driver",
        "spring.datasource.username=sa",
        "spring.datasource.password=",
        "spring.jpa.database-platform=org.hibernate.dialect.H2Dialect",
        "spring.jpa.hibernate.ddl-auto=create-drop",
        "spring.flyway.enabled=false"
})
@AutoConfigureMockMvc
class IpdControllerTests {
    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired PasswordEncoder encoder;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired DoctorProfileRepository doctorProfiles;
    @Autowired PatientRepository patients;
    @Autowired VisitRepository visits;
    @Autowired StaffRepository staff;
    @Autowired WardRepository wards;
    @Autowired RoomRepository rooms;
    @Autowired BedRepository beds;
    @Autowired IpdAdmissionRepository admissions;
    @Autowired IpdBedTransferRepository transfers;
    @Autowired IpdNursingNoteRepository notes;
    @Autowired IpdTreatmentRecordRepository treatments;
    @Autowired IpdDischargeRepository discharges;
    @Autowired JdbcTemplate jdbc;
    @Autowired RefreshTokenRepository refreshTokens;

    @BeforeEach void clean() {
        discharges.deleteAll(); treatments.deleteAll(); notes.deleteAll(); transfers.deleteAll(); admissions.deleteAll();
        beds.deleteAll(); rooms.deleteAll(); wards.deleteAll(); visits.deleteAll(); staff.deleteAll(); patients.deleteAll();
        refreshTokens.deleteAll(); doctorProfiles.deleteAll(); memberships.deleteAll(); hospitals.deleteAll(); accounts.deleteAll();
    }

    @Test void admissionCareTransferDischargeAndTenantIsolation() throws Exception {
        Fixture f = fixture("ipd-a", 123456789042L);
        String request = admissionRequest(f, UUID.randomUUID(), f.bed());
        String admission = mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.status").value("ADMITTED"))
                .andExpect(jsonPath("$.admissionNumber").isNotEmpty()).andReturn().getResponse().getContentAsString();
        String uuid = mapper.readTree(admission).path("uuid").asText();
        mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(f.token())))
                .andExpect(status().isOk()).andExpect(jsonPath("$[0].uuid").value(uuid));
        mvc.perform(get("/api/ipd/admissions/{uuid}", uuid).header("Authorization", bearer(f.token())))
                .andExpect(status().isOk()).andExpect(jsonPath("$.bed.bedNo").value("A-1"));
        String noteUuid = UUID.randomUUID().toString();
        String noteBody = "{\"uuid\":\"" + noteUuid + "\",\"note\":\"Vitals stable\",\"observations\":\"BP 120/80\"}";
        for (int i = 0; i < 2; i++) {
            mvc.perform(post("/api/ipd/admissions/{uuid}/nursing-notes", uuid).header("Authorization", bearer(f.token()))
                            .contentType(MediaType.APPLICATION_JSON).content(noteBody))
                    .andExpect(status().isCreated());
        }
        org.junit.jupiter.api.Assertions.assertEquals(1, notes.count());
        String treatmentUuid = UUID.randomUUID().toString();
        String treatmentBody = "{\"uuid\":\"" + treatmentUuid + "\",\"recordType\":\"PROGRESS\",\"details\":\"Improving\"}";
        for (int i = 0; i < 2; i++) {
            mvc.perform(post("/api/ipd/admissions/{uuid}/treatments", uuid).header("Authorization", bearer(f.token()))
                            .contentType(MediaType.APPLICATION_JSON).content(treatmentBody))
                    .andExpect(status().isCreated());
        }
        org.junit.jupiter.api.Assertions.assertEquals(1, treatments.count());
        mvc.perform(post("/api/ipd/admissions/{uuid}/transfers", uuid).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"bedUuid\":\"" + f.secondBed().getUuid() + "\",\"reason\":\"Higher observation\"}"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.bed.bedNo").value("A-2"))
                .andExpect(jsonPath("$.transfers.length()").value(1));
        String dischargeBody = "{\"uuid\":\"" + UUID.randomUUID() + "\",\"disposition\":\"HOME\",\"summary\":\"Stable on discharge\",\"followUp\":\"Review in 7 days\"}";
        for (int i = 0; i < 2; i++) {
            mvc.perform(post("/api/ipd/admissions/{uuid}/discharge", uuid).header("Authorization", bearer(f.token()))
                            .contentType(MediaType.APPLICATION_JSON).content(dischargeBody))
                    .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("DISCHARGED"))
                    .andExpect(jsonPath("$.discharge.summary").value("Stable on discharge"));
        }
        org.junit.jupiter.api.Assertions.assertEquals(1, discharges.count());
        org.junit.jupiter.api.Assertions.assertEquals(BedStatus.CLEANING,
                beds.findById(f.secondBed().getId()).orElseThrow().getStatus());
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", uuid).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"Entered in error\"}"))
                .andExpect(status().isConflict());

        Fixture other = fixture("ipd-b", 123456789099L);
        mvc.perform(get("/api/ipd/admissions/{uuid}", uuid).header("Authorization", bearer(other.token())))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(other.token())))
                .andExpect(status().isOk()).andExpect(jsonPath("$").isEmpty());
        mvc.perform(post("/api/ipd/admissions/{uuid}/nursing-notes", uuid).header("Authorization", bearer(other.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"note\":\"probe\"}"))
                .andExpect(status().isNotFound());
        mvc.perform(post("/api/ipd/admissions/{uuid}/treatments", uuid).header("Authorization", bearer(other.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"recordType\":\"PROGRESS\",\"details\":\"probe\"}"))
                .andExpect(status().isNotFound());
        mvc.perform(post("/api/ipd/admissions/{uuid}/transfers", uuid).header("Authorization", bearer(other.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"bedUuid\":\"" + other.bed().getUuid() + "\"}"))
                .andExpect(status().isNotFound());
        mvc.perform(post("/api/ipd/admissions/{uuid}/discharge", uuid).header("Authorization", bearer(other.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"disposition\":\"HOME\",\"summary\":\"probe\"}"))
                .andExpect(status().isNotFound());
    }

    @Test void ipdPermissionMatrixAllowsOnlyAssignedRolesForEveryOperation() throws Exception {
        Fixture f = fixture("ipd-matrix", 123456789042L);
        List<MembershipRole> allClinical = List.of(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.DOCTOR);
        List<MembershipRole> readAndCare = List.of(MembershipRole.NURSE);
        for (MembershipRole role : allClinical) {
            assertAllowedOperations(f, role, true);
        }
        for (MembershipRole role : readAndCare) {
            assertAllowedOperations(f, role, false);
        }
    }

    @Test void receptionistAccountsPlatformAndUnauthenticatedAreDeniedAcrossIpdOperations() throws Exception {
        Fixture f = fixture("ipd-deny-matrix", 123456789042L);
        for (MembershipRole role : List.of(MembershipRole.RECEPTIONIST, MembershipRole.ACCOUNTS,
                MembershipRole.PHARMACIST, MembershipRole.LAB_TECHNICIAN, MembershipRole.STAFF)) {
            String token = login(f.hospital(), "ipd-denied-" + role.name().toLowerCase(), role);
            assertDeniedOperations(token);
        }

        AuthAccount platform = accounts.saveAndFlush(new AuthAccount("ipd-platform-matrix",
                encoder.encode("CentralPassword9!"), "Platform Administrator", "SUPER_ADMIN", null));
        String platformJson = mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"" + platform.getUsername() + "\",\"password\":\"CentralPassword9!\",\"loginType\":\"SUPER_ADMIN\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        assertDeniedOperations(mapper.readTree(platformJson).path("accessToken").asText());

        for (MockHttpServletRequestBuilder operation : ipdOperations()) {
            mvc.perform(operation).andExpect(status().isUnauthorized());
        }
    }

    @Test void doctorCanCompleteAdmissionCareTransferAndDischargeWorkflow() throws Exception {
        Fixture f = fixture("ipd-doctor", 123456789042L);
        String doctorToken = f.doctorToken();
        String uuid = UUID.randomUUID().toString();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(admissionRequest(f, UUID.fromString(uuid), f.bed())))
                .andExpect(status().isCreated());
        mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(doctorToken)))
                .andExpect(status().isOk());
        mvc.perform(get("/api/ipd/admissions/{uuid}", uuid).header("Authorization", bearer(doctorToken)))
                .andExpect(status().isOk());
        mvc.perform(post("/api/ipd/admissions/{uuid}/transfers", uuid).header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"bedUuid\":\"" + f.secondBed().getUuid() + "\"}"))
                .andExpect(status().isOk());
        mvc.perform(post("/api/ipd/admissions/{uuid}/nursing-notes", uuid).header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"note\":\"Doctor review\"}"))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/treatments", uuid).header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"recordType\":\"PROGRESS\",\"details\":\"Continue observation\"}"))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/discharge", uuid).header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"disposition\":\"HOME\",\"summary\":\"Stable\"}"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.discharge.summary").value("Stable"));
    }

    @Test void dischargeSummaryIsFilteredForNursesOnDetailAndListButCompleteForDoctorsAndAdmins() throws Exception {
        Fixture f = fixture("ipd-discharge-views", 123456789042L);
        String admissionUuid = UUID.randomUUID().toString();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(f, UUID.fromString(admissionUuid), f.bed())))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/treatments", admissionUuid)
                        .header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"recordType\":\"MEDICATION\",\"details\":\"Give medication after meals\"}"))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/treatments", admissionUuid)
                        .header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"recordType\":\"PROGRESS\",\"details\":\"RESTRICTED physician progress note\"}"))
                .andExpect(status().isCreated());
        String dischargeBody = "{\"uuid\":\"" + UUID.randomUUID()
                + "\",\"disposition\":\"HOME\",\"summary\":\"RESTRICTED physician assessment\","
                + "\"followUp\":\"Return for review in seven days\"}";
        mvc.perform(post("/api/ipd/admissions/{uuid}/discharge", admissionUuid)
                        .header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(dischargeBody))
                .andExpect(status().isOk());

        String nurseToken = login(f.hospital(), "ipd-discharge-nurse", MembershipRole.NURSE);
        String nurseDetail = mvc.perform(get("/api/ipd/admissions/{uuid}", admissionUuid)
                        .header("Authorization", bearer(nurseToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.discharge.disposition").value("HOME"))
                .andExpect(jsonPath("$.discharge.followUp").value("Return for review in seven days"))
                .andExpect(jsonPath("$.treatments.length()").value(1))
                .andExpect(jsonPath("$.treatments[0].recordType").value("MEDICATION"))
                .andReturn().getResponse().getContentAsString();
        org.junit.jupiter.api.Assertions.assertFalse(nurseDetail.contains("RESTRICTED physician assessment"));
        org.junit.jupiter.api.Assertions.assertFalse(nurseDetail.contains("RESTRICTED physician progress note"));
        org.junit.jupiter.api.Assertions.assertFalse(mapper.readTree(nurseDetail).path("discharge").has("summary"));
        String nurseList = mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(nurseToken)))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        org.junit.jupiter.api.Assertions.assertFalse(nurseList.contains("RESTRICTED physician assessment"));
        org.junit.jupiter.api.Assertions.assertFalse(mapper.readTree(nurseList).get(0).path("discharge").has("summary"));

        for (MembershipRole role : List.of(MembershipRole.DOCTOR, MembershipRole.HOSPITAL_ADMIN,
                MembershipRole.HOSPITAL_SUPER_ADMIN)) {
            String token = login(f.hospital(), "ipd-discharge-reader-" + role.name().toLowerCase(), role);
            mvc.perform(get("/api/ipd/admissions/{uuid}", admissionUuid).header("Authorization", bearer(token)))
                    .andExpect(status().isOk())
                    .andExpect(jsonPath("$.discharge.summary").value("RESTRICTED physician assessment"))
                    .andExpect(jsonPath("$.treatments.length()").value(2));
            mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(token)))
                    .andExpect(status().isOk())
                    .andExpect(jsonPath("$[0].discharge.summary").value("RESTRICTED physician assessment"));
        }
    }

    @Test void admissionDetailWithoutDischargeReturnsNullForNurseAndDoctor() throws Exception {
        Fixture f = fixture("ipd-no-discharge", 123456789042L);
        String admissionUuid = UUID.randomUUID().toString();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(f, UUID.fromString(admissionUuid), f.bed())))
                .andExpect(status().isCreated());
        for (MembershipRole role : List.of(MembershipRole.NURSE, MembershipRole.DOCTOR)) {
            String token = login(f.hospital(), "ipd-no-discharge-" + role.name().toLowerCase(), role);
            String body = mvc.perform(get("/api/ipd/admissions/{uuid}", admissionUuid)
                            .header("Authorization", bearer(token)))
                    .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
            org.junit.jupiter.api.Assertions.assertTrue(mapper.readTree(body).path("discharge").isNull());
        }
    }

    @Test void admissionRejectsPatientVisitAndBedFromAnotherHospital() throws Exception {
        Fixture owner = fixture("ipd-related-owner", 123456789042L);
        Fixture other = fixture("ipd-related-other", 123456789099L);
        String body = "{\"uuid\":\"" + UUID.randomUUID() + "\",\"patientUuid\":\"" + other.patient().getUuid()
                + "\",\"visitUuid\":\"" + owner.visit().getUuid() + "\",\"bedUuid\":\"" + owner.bed().getUuid()
                + "\",\"admitDate\":\"" + Instant.now() + "\",\"reason\":\"scope test\"}";
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(owner.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isNotFound());

        body = "{\"uuid\":\"" + UUID.randomUUID() + "\",\"patientUuid\":\"" + owner.patient().getUuid()
                + "\",\"visitUuid\":\"" + other.visit().getUuid() + "\",\"bedUuid\":\"" + owner.bed().getUuid()
                + "\",\"admitDate\":\"" + Instant.now() + "\",\"reason\":\"scope test\"}";
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(owner.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isNotFound());

        body = "{\"uuid\":\"" + UUID.randomUUID() + "\",\"patientUuid\":\"" + owner.patient().getUuid()
                + "\",\"visitUuid\":\"" + owner.visit().getUuid() + "\",\"bedUuid\":\"" + other.bed().getUuid()
                + "\",\"admitDate\":\"" + Instant.now() + "\",\"reason\":\"scope test\"}";
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(owner.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isNotFound());
    }

    private void assertAllowedOperations(Fixture f, MembershipRole role, boolean canAdmitAndDischarge) throws Exception {
        String token = login(f.hospital(), "ipd-matrix-" + role.name().toLowerCase(), role);
        List<MockHttpServletRequestBuilder> operations = ipdOperations();
        for (int i = 0; i < operations.size(); i++) {
            if (!canAdmitAndDischarge && (i == 0 || i == 6 || i == operations.size() - 1 || i == 7)) {
                mvc.perform(operations.get(i).header("Authorization", bearer(token)))
                        .andExpect(status().isForbidden());
                continue;
            }
            int response = mvc.perform(operations.get(i).header("Authorization", bearer(token)))
                    .andReturn().getResponse().getStatus();
            org.junit.jupiter.api.Assertions.assertTrue(response != 401 && response != 403,
                    role + " should be authorized for IPD operation index " + i + ", got " + response);
        }
    }

    private void assertDeniedOperations(String token) throws Exception {
        for (MockHttpServletRequestBuilder operation : ipdOperations()) {
            mvc.perform(operation.header("Authorization", bearer(token))).andExpect(status().isForbidden());
        }
    }

    private List<MockHttpServletRequestBuilder> ipdOperations() {
        String unknown = UUID.randomUUID().toString();
        return List.of(
                post("/api/ipd/admissions").contentType(MediaType.APPLICATION_JSON).content("{}"),
                get("/api/ipd/admissions"),
                get("/api/ipd/admissions/{uuid}", unknown), // Includes discharge-summary reads.
                post("/api/ipd/admissions/{uuid}/transfers", unknown).contentType(MediaType.APPLICATION_JSON).content("{}"),
                post("/api/ipd/admissions/{uuid}/nursing-notes", unknown).contentType(MediaType.APPLICATION_JSON).content("{}"),
                post("/api/ipd/admissions/{uuid}/treatments", unknown).contentType(MediaType.APPLICATION_JSON).content("{}"),
                post("/api/ipd/admissions/{uuid}/discharge", unknown).contentType(MediaType.APPLICATION_JSON).content("{}"),
                post("/api/ipd/admissions/{uuid}/cancel", unknown).contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"probe\"}"));
    }

    @Test void admissionRetryIsIdempotentAndBedCannotBeDoubleAllocated() throws Exception {
        Fixture f = fixture("ipd-race", 123456789042L);
        UUID uuid = UUID.randomUUID(); String body = admissionRequest(f, uuid, f.bed());
        String first = mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.uuid").value(uuid.toString()));
        org.junit.jupiter.api.Assertions.assertEquals(1, admissions.count());
        Fixture secondPatient = fixturePatient(f);
        Fixture thirdPatient = fixturePatient(f);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        var pool = Executors.newFixedThreadPool(2);
        try {
            var a = pool.submit(() -> concurrentAdmission(secondPatient, UUID.randomUUID(), f.secondBed(), ready, start));
            var b = pool.submit(() -> concurrentAdmission(thirdPatient, UUID.randomUUID(), f.secondBed(), ready, start));
            org.junit.jupiter.api.Assertions.assertTrue(ready.await(5, TimeUnit.SECONDS));
            start.countDown();
            int aStatus = a.get(10, TimeUnit.SECONDS), bStatus = b.get(10, TimeUnit.SECONDS);
            org.junit.jupiter.api.Assertions.assertTrue(
                    (aStatus == 201 && bStatus == 409) || (aStatus == 409 && bStatus == 201),
                    "Concurrent bed allocations must yield one success and one conflict: " + aStatus + ", " + bStatus);
        } finally {
            pool.shutdownNow();
        }
        org.junit.jupiter.api.Assertions.assertEquals(2, admissions.count());
    }

    @Test void platformAndUnapprovedRolesCannotAccessClinicalAdmissionApi() throws Exception {
        Fixture f = fixture("ipd-auth", 123456789042L);
        mvc.perform(get("/api/ipd/admissions")).andExpect(status().isUnauthorized());
        // A valid hospital membership with a pharmacy role is intentionally excluded by the route policy.
        String pharmacist = login(f.hospital(), "ipd-pharmacist", MembershipRole.PHARMACIST);
        mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(pharmacist)))
                .andExpect(status().isForbidden());
        AuthAccount platform = accounts.saveAndFlush(new AuthAccount("ipd-platform", encoder.encode("CentralPassword9!"),
                "Platform Administrator", "SUPER_ADMIN", null));
        String platformResponse = mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"" + platform.getUsername() + "\",\"password\":\"CentralPassword9!\",\"loginType\":\"SUPER_ADMIN\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        String platformToken = mapper.readTree(platformResponse).path("accessToken").asText();
        mvc.perform(get("/api/ipd/admissions").header("Authorization", bearer(platformToken)))
                .andExpect(status().isForbidden());
    }

    @Test void cancellationIsTenantScopedIdempotentAndReleasesOnlyTheAdmissionBed() throws Exception {
        Fixture f = fixture("ipd-cancel", 123456789042L);
        UUID id = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(admissionRequest(f, id, f.bed())))
                .andExpect(status().isCreated());
        String body = "{\"reason\":\"Entered in error\"}";
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{}"))
                .andExpect(status().isBadRequest());
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("CANCELLED"))
                .andExpect(jsonPath("$.doctorMembershipId").value(f.doctorMembership().getId().toString()))
                .andExpect(jsonPath("$.doctorId").value(f.doctorStaff().getId()))
                .andExpect(jsonPath("$.cancelledAt").isNotEmpty()).andExpect(jsonPath("$.cancellationReason").value("Entered in error"));
        org.junit.jupiter.api.Assertions.assertEquals(BedStatus.AVAILABLE, beds.findById(f.bed().getId()).orElseThrow().getStatus());
        long auditCount = jdbc.queryForObject("select count(*) from security_audit_events where event_type='IPD_ADMISSION_CANCELLED'", Long.class);
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isOk());
        org.junit.jupiter.api.Assertions.assertEquals(auditCount, jdbc.queryForObject("select count(*) from security_audit_events where event_type='IPD_ADMISSION_CANCELLED'", Long.class));
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"Changed reason\"}")).andExpect(status().isConflict());
        String otherDoctorToken = login(f.hospital(), "ipd-cancel-other-doctor", MembershipRole.DOCTOR);
        AuthAccount otherDoctorAccount = accounts.findByUsername("ipd-cancel-other-doctor").orElseThrow();
        HospitalMembership otherDoctorMembership = memberships.findByAccount_Id(otherDoctorAccount.getId()).orElseThrow();
        StaffMember otherDoctorStaff = staff.saveAndFlush(new StaffMember(f.hospital().getHospitalId(),
                "Different IPD Doctor", "Other", null, "555-0201", null, "", "DOCTOR", null,
                "MBBS", null, null, "General", 0, 0, 7, 30, true));
        DoctorProfile otherDoctorProfile = new DoctorProfile(UUID.randomUUID(), f.hospital(), otherDoctorMembership,
                null, "General", "MBBS", null, Instant.now());
        otherDoctorProfile.linkStaff(otherDoctorStaff.getId(), Instant.now());
        doctorProfiles.saveAndFlush(otherDoctorProfile);
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(otherDoctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isForbidden());
        Fixture other = fixture("ipd-cancel-other", 123456789099L);
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(other.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isNotFound());
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(other.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isNotFound());
        String crossTenantAssignment = admissionRequest(f, UUID.randomUUID(), f.secondBed()).replace(
                f.doctorMembership().getId().toString(), other.doctorMembership().getId().toString());
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(crossTenantAssignment))
                .andExpect(status().isBadRequest());

        StaffMember mismatchedStaff = staff.saveAndFlush(new StaffMember(f.hospital().getHospitalId(),
                "Mismatched IPD Doctor", "Other", null, "555-0202", null, "", "DOCTOR", null,
                "MBBS", null, null, "General", 0, 0, 7, 30, true));
        String mismatchedIdentity = admissionRequest(f, UUID.randomUUID(), f.secondBed()).replace(
                ",\"doctorMembershipId\"", ",\"doctorId\":" + mismatchedStaff.getId() + ",\"doctorMembershipId\"");
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(mismatchedIdentity))
                .andExpect(status().isBadRequest());
        String nameOnlyIdentity = admissionRequest(f, UUID.randomUUID(), f.secondBed()).replace(
                ",\"doctorMembershipId\":\"" + f.doctorMembership().getId() + "\"",
                ",\"doctorName\":\"IPD Doctor Staff\"");
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(nameOnlyIdentity))
                .andExpect(status().isBadRequest());

        AuthAccount unmappedAccount = accounts.saveAndFlush(new AuthAccount("ipd-doctor-unmapped-" + UUID.randomUUID(),
                encoder.encode("StrongPassword9!"), "Unmapped Doctor", "DOCTOR", f.hospital().getHospitalId()));
        HospitalMembership unmappedMembership = memberships.saveAndFlush(new HospitalMembership(
                UUID.randomUUID(), unmappedAccount, f.hospital(), MembershipRole.DOCTOR, Instant.now()));
        doctorProfiles.saveAndFlush(new DoctorProfile(UUID.randomUUID(), f.hospital(), unmappedMembership, null,
                "General", "MBBS", null, Instant.now()));
        String unmapped = admissionRequest(f, UUID.randomUUID(), f.secondBed()).replace(
                f.doctorMembership().getId().toString(), unmappedMembership.getId().toString());
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(unmapped))
                .andExpect(status().isBadRequest());

        UUID blocked = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(f, blocked, f.secondBed()))).andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/nursing-notes", blocked).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"note\":\"Care exists\"}"))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", blocked).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isConflict());

        Bed thirdBed = beds.saveAndFlush(new Bed(f.hospital().getHospitalId(), f.bed().getRoom(),
                "A-3", "GENERAL", 10000, BedStatus.AVAILABLE));
        UUID withTreatment = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(f, withTreatment, thirdBed))).andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/treatments", withTreatment).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID()
                                + "\",\"recordType\":\"MEDICATION\",\"details\":\"Existing treatment\"}"))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", withTreatment).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isConflict());

        AuthAccount adminAccount = accounts.findByUsername("ipd-admin-ipd-cancel").orElseThrow();
        UUID adminMembershipId = memberships.findByAccount_Id(adminAccount.getId()).orElseThrow().getId();
        String nonDoctorAssignment = admissionRequest(f, UUID.randomUUID(), f.secondBed()).replace(
                f.doctorMembership().getId().toString(), adminMembershipId.toString());
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(nonDoctorAssignment)).andExpect(status().isBadRequest());

        UUID legacy = UUID.randomUUID();
        String legacyBody = admissionRequest(f, legacy, f.bed()).replace(
                ",\"doctorMembershipId\":\"" + f.doctorMembership().getId() + "\"",
                ",\"doctorId\":" + f.doctorStaff().getId());
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(legacyBody)).andExpect(status().isCreated())
                .andExpect(jsonPath("$.doctorId").value(f.doctorStaff().getId()))
                .andExpect(jsonPath("$.doctorMembershipId").isEmpty());
        int unassignedMembershipStatus = mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", legacy)
                        .header("Authorization", bearer(f.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andReturn().getResponse().getStatus();
        org.junit.jupiter.api.Assertions.assertEquals(403, unassignedMembershipStatus,
                "An active but unassigned doctor must be denied");

        for (MembershipRole role : List.of(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN)) {
            String administrator = login(other.hospital(), "ipd-cancel-allowed-" + role.name().toLowerCase(), role);
            UUID admission = UUID.randomUUID();
            mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(other.token())).contentType(MediaType.APPLICATION_JSON)
                            .content(admissionRequest(other, admission, other.bed()))).andExpect(status().isCreated());
            mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", admission).header("Authorization", bearer(administrator))
                            .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isOk())
                    .andExpect(jsonPath("$.status").value("CANCELLED"));
        }

        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", legacy).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("CANCELLED"));
        HospitalMembership nowInactive = memberships.findById(f.doctorMembership().getId()).orElseThrow();
        nowInactive.deactivate(Instant.now());
        memberships.saveAndFlush(nowInactive);
        int inactiveMembershipStatus = mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", legacy)
                        .header("Authorization", bearer(f.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andReturn().getResponse().getStatus();
        org.junit.jupiter.api.Assertions.assertTrue(inactiveMembershipStatus == 401 || inactiveMembershipStatus == 403,
                "Inactive membership must be rejected, got " + inactiveMembershipStatus);
    }

    @Test void cancellationAndCareWriteSerializeOnAdmissionLock() throws Exception {
        Fixture f = fixture("ipd-cancel-race", 123456789042L);
        UUID id = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(f, id, f.bed()))).andExpect(status().isCreated());
        CountDownLatch ready = new CountDownLatch(2), start = new CountDownLatch(1);
        var pool = Executors.newFixedThreadPool(2);
        try {
            var cancellation = pool.submit(() -> {
                ready.countDown(); start.await();
                return mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.token()))
                                .contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"Race cancellation\"}"))
                        .andReturn().getResponse().getStatus();
            });
            var care = pool.submit(() -> {
                ready.countDown(); start.await();
                return mvc.perform(post("/api/ipd/admissions/{uuid}/nursing-notes", id).header("Authorization", bearer(f.token()))
                                .contentType(MediaType.APPLICATION_JSON).content("{\"uuid\":\"" + UUID.randomUUID() + "\",\"note\":\"Race note\"}"))
                        .andReturn().getResponse().getStatus();
            });
            org.junit.jupiter.api.Assertions.assertTrue(ready.await(5, TimeUnit.SECONDS)); start.countDown();
            int cancelStatus = cancellation.get(15, TimeUnit.SECONDS), careStatus = care.get(15, TimeUnit.SECONDS);
            org.junit.jupiter.api.Assertions.assertTrue((cancelStatus == 200 && careStatus == 409)
                    || (cancelStatus == 409 && careStatus == 201),
                    "Cancellation and care write must serialize: cancel=" + cancelStatus + ", care=" + careStatus);
        } finally { pool.shutdownNow(); }
    }

    @Test void cancellationSerializesAgainstTreatmentTransferAndDischarge() throws Exception {
        assertCancellationRaceAgainst("treatment", 123456789041L);
        assertCancellationRaceAgainst("transfer", 123456789043L);
        assertCancellationRaceAgainst("discharge", 123456789044L);
    }

    @Test void assignedDoctorCannotCancelWhenMappedStaffDoctorIsInactive() throws Exception {
        Fixture f = fixture("ipd-cancel-inactive-staff", 123456789045L);
        UUID id = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(admissionRequest(f, id, f.bed())))
                .andExpect(status().isCreated());
        StaffMember inactive = staff.findById(f.doctorStaff().getId()).orElseThrow();
        inactive.update(inactive.getName(), inactive.getGender(), inactive.getDob(), inactive.getPhone(),
                inactive.getEmail(), inactive.getAddress(), inactive.getRole(), inactive.getDepartment(),
                inactive.getQualification(), inactive.getRegistrationNumber(), inactive.getPhotoPath(),
                inactive.getSpecialisation(), inactive.getConsultationFeePaise(), inactive.getFollowupFeePaise(),
                inactive.getFollowupDays(), inactive.getMaxSlotsPerDay(), false);
        staff.saveAndFlush(inactive);

        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.doctorToken()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"Staff inactive\"}"))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/ipd/admissions/{uuid}", id).header("Authorization", bearer(f.token())))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("ADMITTED"));
    }

    @Test void compositeDoctorAssignmentForeignKeyRejectsCrossHospitalMembership() throws Exception {
        Fixture owner = fixture("ipd-fk-owner", 123456789042L);
        Fixture other = fixture("ipd-fk-other", 123456789099L);
        UUID admissionUuid = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(owner.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(admissionRequest(owner, admissionUuid, owner.bed())))
                .andExpect(status().isCreated());
        // H2 uses the migration's composite constraint shape for an isolated test;
        // production V16 itself remains unexecuted.
        jdbc.execute("ALTER TABLE ipd_admissions ADD CONSTRAINT test_ipd_assignment_tenant_fk " +
                "FOREIGN KEY (assigned_doctor_membership_id, hospital_uuid) " +
                "REFERENCES hospital_memberships (membership_id, hospital_uuid)");
        org.junit.jupiter.api.Assertions.assertThrows(org.springframework.dao.DataIntegrityViolationException.class,
                () -> jdbc.update("UPDATE ipd_admissions SET assigned_doctor_membership_id=? WHERE uuid=?",
                        other.doctorMembership().getId(), admissionUuid));
    }

    @Test void cancellationDoesNotReleaseBedReferencedByAnotherActiveAdmission() throws Exception {
        Fixture f = fixture("ipd-cancel-bed-owner", 123456789042L);
        UUID id = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(f, id, f.bed()))).andExpect(status().isCreated());
        admissions.saveAndFlush(new com.caresync.backend.ipd.entity.IpdAdmission(
                UUID.randomUUID(), f.hospital().getId(), "IPD-OTHER-ACTIVE", f.patient().getId(), f.visit().getId(),
                null, f.bed().getId(), Instant.now(), "other active admission", 0));
        mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", id).header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"Entered in error\"}"))
                .andExpect(status().isConflict());
        org.junit.jupiter.api.Assertions.assertEquals(BedStatus.OCCUPIED,
                beds.findById(f.bed().getId()).orElseThrow().getStatus());
    }

    private Fixture fixture(String suffix, long hospitalId) throws Exception {
        Hospital hospital = new Hospital(UUID.randomUUID(), "IPD " + suffix, "IPD" + suffix, "Hospital",
                null, null, null, null, Instant.now());
        hospital.approve(hospitalId); hospitals.saveAndFlush(hospital);
        AuthAccount account = accounts.saveAndFlush(new AuthAccount("ipd-admin-" + suffix,
                encoder.encode("StrongPassword9!"), "IPD Admin", "HOSPITAL_ADMIN", hospitalId));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, MembershipRole.HOSPITAL_ADMIN, Instant.now()));
        AuthAccount doctorAccount = accounts.saveAndFlush(new AuthAccount("ipd-doctor-" + suffix,
                encoder.encode("StrongPassword9!"), "IPD Doctor", "DOCTOR", hospitalId));
        HospitalMembership doctorMembership = memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), doctorAccount,
                hospital, MembershipRole.DOCTOR, Instant.now()));
        StaffMember doctorStaff = staff.saveAndFlush(new StaffMember(hospitalId, "IPD Doctor Staff", "Other", null,
                "555-0200", null, "", "DOCTOR", null, "MBBS", null, null,
                "General", 0, 0, 7, 30, true));
        DoctorProfile doctorProfile = new DoctorProfile(UUID.randomUUID(), hospital, doctorMembership, null,
                "General", "MBBS", null, Instant.now());
        doctorProfile.linkStaff(doctorStaff.getId(), Instant.now());
        doctorProfiles.saveAndFlush(doctorProfile);
        Patient patient = patients.saveAndFlush(new Patient(UUID.randomUUID(), hospital, "U" + suffix,
                "IPD Patient", "Other", null, null, null, null, null, null, null, null, null, null,
                null, null, account.getId(), Instant.now()));
        Ward ward = wards.saveAndFlush(new Ward(hospitalId, "Ward " + suffix, "W" + suffix, null));
        Room room = rooms.saveAndFlush(new Room(hospitalId, ward, "R1", "GENERAL", "1", null));
        Bed bed1 = beds.saveAndFlush(new Bed(hospitalId, room, "A-1", "GENERAL", 10000, BedStatus.AVAILABLE));
        Bed bed2 = beds.saveAndFlush(new Bed(hospitalId, room, "A-2", "GENERAL", 10000, BedStatus.AVAILABLE));
        String token = login(hospital, "ipd-admin-" + suffix, MembershipRole.HOSPITAL_ADMIN);
        String visitBody = "{\"uuid\":\"" + UUID.randomUUID() + "\",\"patientUuid\":\"" + patient.getUuid()
                + "\",\"visitType\":\"ipd\",\"visitDate\":\"" + LocalDate.now() + "\",\"status\":\"open\"}";
        String visitJson = mvc.perform(post("/api/visits").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(visitBody))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        VisitRecord visit = visits.findByUuidAndHospitalIdAndDeletedFalse(mapper.readTree(visitJson).path("uuid").asText(), hospitalId).orElseThrow();
        String doctorToken = login(hospital, doctorAccount.getUsername(), MembershipRole.DOCTOR);
        return new Fixture(hospital, patient, visit, bed1, bed2, token, doctorMembership, doctorStaff, doctorToken);
    }

    private Fixture fixturePatient(Fixture f) {
        Patient patient = patients.saveAndFlush(new Patient(UUID.randomUUID(), f.hospital(), "U" + UUID.randomUUID().toString().substring(0, 20),
                "Second IPD Patient", "Other", null, null, null, null, null, null, null, null, null, null,
                null, null, f.patient().getCreatedByAccountId(), Instant.now()));
        VisitRecord visit = visits.saveAndFlush(new VisitRecord(f.hospital().getHospitalId(), UUID.randomUUID().toString(),
                patient, null, "ipd", LocalDate.now(), "open"));
        return new Fixture(f.hospital(), patient, visit, f.bed(), f.secondBed(), f.token(),
                f.doctorMembership(), f.doctorStaff(), f.doctorToken());
    }

    private String admissionRequest(Fixture f, UUID uuid, Bed bed) {
        return "{\"uuid\":\"" + uuid + "\",\"patientUuid\":\"" + f.patient().getUuid()
                + "\",\"visitUuid\":\"" + f.visit().getUuid() + "\",\"bedUuid\":\"" + bed.getUuid()
                + "\",\"admitDate\":\"" + Instant.now() + "\",\"reason\":\"Clinical observation\",\"depositPaise\":5000,\"doctorMembershipId\":\"" + f.doctorMembership().getId() + "\"}";
    }

    private int concurrentAdmission(Fixture fixture, UUID uuid, Bed bed,
                                    CountDownLatch ready, CountDownLatch start) throws Exception {
        ready.countDown();
        start.await();
        return mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(fixture.token()))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(admissionRequest(fixture, uuid, bed)))
                .andReturn().getResponse().getStatus();
    }

    private void assertCancellationRaceAgainst(String operation, long hospitalId) throws Exception {
        Fixture f = fixture("ipd-race-" + operation, hospitalId);
        UUID admissionId = UUID.randomUUID();
        mvc.perform(post("/api/ipd/admissions").header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON).content(admissionRequest(f, admissionId, f.bed())))
                .andExpect(status().isCreated());
        UUID operationUuid = UUID.randomUUID();
        String path;
        String content;
        if ("treatment".equals(operation)) {
            path = "/api/ipd/admissions/" + admissionId + "/treatments";
            content = "{\"uuid\":\"" + operationUuid + "\",\"recordType\":\"TREATMENT\",\"details\":\"Race treatment\"}";
        } else if ("transfer".equals(operation)) {
            path = "/api/ipd/admissions/" + admissionId + "/transfers";
            content = "{\"uuid\":\"" + operationUuid + "\",\"bedUuid\":\"" + f.secondBed().getUuid() + "\",\"reason\":\"Race transfer\"}";
        } else {
            path = "/api/ipd/admissions/" + admissionId + "/discharge";
            content = "{\"uuid\":\"" + operationUuid + "\",\"disposition\":\"HOME\",\"summary\":\"Race discharge\"}";
        }
        CountDownLatch ready = new CountDownLatch(2), start = new CountDownLatch(1);
        var pool = Executors.newFixedThreadPool(2);
        try {
            var cancellation = pool.submit(() -> {
                ready.countDown(); start.await();
                return mvc.perform(post("/api/ipd/admissions/{uuid}/cancel", admissionId)
                                .header("Authorization", bearer(f.token())).contentType(MediaType.APPLICATION_JSON)
                                .content("{\"reason\":\"Race cancellation\"}"))
                        .andReturn().getResponse().getStatus();
            });
            var care = pool.submit(() -> {
                ready.countDown(); start.await();
                return mvc.perform(post(path).header("Authorization", bearer(f.token()))
                                .contentType(MediaType.APPLICATION_JSON).content(content))
                        .andReturn().getResponse().getStatus();
            });
            org.junit.jupiter.api.Assertions.assertTrue(ready.await(5, TimeUnit.SECONDS));
            start.countDown();
            int cancelStatus = cancellation.get(15, TimeUnit.SECONDS);
            int operationStatus = care.get(15, TimeUnit.SECONDS);
            boolean careSucceeded = "treatment".equals(operation) ? operationStatus == 201 : operationStatus == 200;
            org.junit.jupiter.api.Assertions.assertTrue((cancelStatus == 200 && operationStatus == 409)
                            || (cancelStatus == 409 && careSucceeded),
                    operation + " and cancellation must serialize: cancel=" + cancelStatus + ", operation=" + operationStatus);

            var saved = admissions.findByUuidAndHospitalUuid(admissionId, f.hospital().getId()).orElseThrow();
            if (cancelStatus == 200) {
                org.junit.jupiter.api.Assertions.assertEquals("CANCELLED", saved.getStatus());
                org.junit.jupiter.api.Assertions.assertEquals(BedStatus.AVAILABLE,
                        beds.findByIdAndHospitalId(saved.getBedId(), hospitalId).orElseThrow().getStatus());
            } else if ("treatment".equals(operation)) {
                org.junit.jupiter.api.Assertions.assertEquals("ADMITTED", saved.getStatus());
                org.junit.jupiter.api.Assertions.assertTrue(treatments.existsByHospitalUuidAndAdmissionId(
                        f.hospital().getId(), saved.getId()));
            } else if ("transfer".equals(operation)) {
                org.junit.jupiter.api.Assertions.assertEquals("ADMITTED", saved.getStatus());
                org.junit.jupiter.api.Assertions.assertTrue(transfers.existsByHospitalUuidAndAdmissionId(
                        f.hospital().getId(), saved.getId()));
                org.junit.jupiter.api.Assertions.assertEquals(BedStatus.CLEANING,
                        beds.findByIdAndHospitalId(f.bed().getId(), hospitalId).orElseThrow().getStatus());
                org.junit.jupiter.api.Assertions.assertEquals(BedStatus.OCCUPIED,
                        beds.findByIdAndHospitalId(f.secondBed().getId(), hospitalId).orElseThrow().getStatus());
            } else {
                org.junit.jupiter.api.Assertions.assertEquals("DISCHARGED", saved.getStatus());
                org.junit.jupiter.api.Assertions.assertTrue(discharges.findByHospitalUuidAndAdmissionId(
                        f.hospital().getId(), saved.getId()).isPresent());
                org.junit.jupiter.api.Assertions.assertEquals(BedStatus.CLEANING,
                        beds.findByIdAndHospitalId(f.bed().getId(), hospitalId).orElseThrow().getStatus());
            }
        } finally {
            pool.shutdownNow();
        }
    }

    @Test void admissionEnforcesMinimumTwentyFivePercentAdvance() throws Exception {
        Fixture f = fixture("ipd-advance-rule", 123456789055L);
        String basePrefix = "{\"patientUuid\":\"" + f.patient().getUuid()
                + "\",\"visitUuid\":\"" + f.visit().getUuid()
                + "\",\"bedUuid\":\"" + f.bed().getUuid()
                + "\",\"admitDate\":\"" + Instant.now()
                + "\",\"reason\":\"Advance validation test\",\"doctorMembershipId\":\"" + f.doctorMembership().getId()
                + "\",\"payableAmountPaise\":800000";

        // Reject < 25%, zero, negative, and > total payable
        for (long invalidDeposit : List.of(0L, 100000L, 199900L, -100L, 800100L)) {
            String body = basePrefix + ",\"uuid\":\"" + UUID.randomUUID() + "\",\"depositPaise\":" + invalidDeposit + "}";
            mvc.perform(post("/api/ipd/admissions")
                            .header("Authorization", bearer(f.token()))
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(body))
                    .andExpect(status().isBadRequest());
        }

        // Accept exact 25% (₹2,000 against ₹8,000) and verify payable/remaining balance
        UUID exactUuid = UUID.randomUUID();
        String validBody = basePrefix + ",\"uuid\":\"" + exactUuid + "\",\"depositPaise\":200000}";
        mvc.perform(post("/api/ipd/admissions")
                        .header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(validBody))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.depositPaise").value(200000))
                .andExpect(jsonPath("$.payableAmountPaise").value(800000))
                .andExpect(jsonPath("$.remainingBalancePaise").value(600000));

        // Idempotent retry with exact same payload returns 201 without duplicate
        mvc.perform(post("/api/ipd/admissions")
                        .header("Authorization", bearer(f.token()))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(validBody))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.uuid").value(exactUuid.toString()));

        // Accept > 25% / full payment on a second patient & bed
        Fixture f2 = fixturePatient(f);
        String fullBody = "{\"uuid\":\"" + UUID.randomUUID()
                + "\",\"patientUuid\":\"" + f2.patient().getUuid()
                + "\",\"visitUuid\":\"" + f2.visit().getUuid()
                + "\",\"bedUuid\":\"" + f2.secondBed().getUuid()
                + "\",\"admitDate\":\"" + Instant.now()
                + "\",\"reason\":\"Full payment test\",\"doctorMembershipId\":\"" + f2.doctorMembership().getId()
                + "\",\"payableAmountPaise\":800000,\"depositPaise\":800000}";
        mvc.perform(post("/api/ipd/admissions")
                        .header("Authorization", bearer(f2.token()))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(fullBody))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.depositPaise").value(800000))
                .andExpect(jsonPath("$.remainingBalancePaise").value(0));
    }

    private String login(Hospital hospital, String username, MembershipRole role) throws Exception {
        AuthAccount account = accounts.findByUsername(username).orElse(null);
        if (account == null) {
            account = accounts.saveAndFlush(new AuthAccount(username, encoder.encode("StrongPassword9!"), "IPD User", role.name(), hospital.getHospitalId()));
        }
        if (memberships.findByAccount_Id(account.getId()).isEmpty()) {
            memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, role, Instant.now()));
        }
        String json = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"" + username + "\",\"password\":\"StrongPassword9!\",\"hospitalId\":\"" + hospital.getHospitalId() + "\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return mapper.readTree(json).path("accessToken").asText();
    }
    private static String bearer(String token) { return "Bearer " + token; }
    private record Fixture(Hospital hospital, Patient patient, VisitRecord visit, Bed bed,
                           Bed secondBed, String token, HospitalMembership doctorMembership,
                           StaffMember doctorStaff, String doctorToken) {}
}
