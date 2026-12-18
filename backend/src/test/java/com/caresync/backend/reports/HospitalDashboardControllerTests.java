package com.caresync.backend.reports;

import com.caresync.backend.appointment.entity.Appointment;
import com.caresync.backend.appointment.entity.AppointmentStatus;
import com.caresync.backend.appointment.repository.AppointmentRepository;
import com.caresync.backend.doctor.entity.DoctorProfile;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.facility.entity.Bed;
import com.caresync.backend.facility.entity.BedStatus;
import com.caresync.backend.facility.entity.Room;
import com.caresync.backend.facility.entity.Ward;
import com.caresync.backend.facility.repository.BedRepository;
import com.caresync.backend.facility.repository.RoomRepository;
import com.caresync.backend.facility.repository.WardRepository;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.ipd.entity.IpdAdmission;
import com.caresync.backend.ipd.repository.IpdAdmissionRepository;
import com.caresync.backend.opd.entity.OpdVisit;
import com.caresync.backend.opd.repository.OpdVisitRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffRepository;
import com.caresync.backend.security.SecurityRole;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.time.Instant;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicLong;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=dashboard-test-secret-only-for-tests-123456789",
        "spring.datasource.url=jdbc:h2:mem:caresync-dashboard-test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE",
        "spring.datasource.driver-class-name=org.h2.Driver",
        "spring.jpa.database-platform=org.hibernate.dialect.H2Dialect",
        "spring.jpa.hibernate.ddl-auto=create-drop",
        "spring.flyway.enabled=false"
})
@AutoConfigureMockMvc
class HospitalDashboardControllerTests {
    private static final String PASSWORD = "DashboardTestPassword123!";
    private static final AtomicLong HOSPITAL_IDS = new AtomicLong(345_000_000_000L);

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired PatientRepository patients;
    @Autowired DoctorProfileRepository doctors;
    @Autowired StaffRepository staff;
    @Autowired AppointmentRepository appointments;
    @Autowired BedRepository beds;
    @Autowired RoomRepository rooms;
    @Autowired WardRepository wards;
    @Autowired IpdAdmissionRepository admissions;
    @Autowired OpdVisitRepository opdVisits;

    @Test
    void returnsTenantScopedCountsRecentAppointmentsAndStatusSummary() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);
        List<Patient> patients = List.of(patient(tenant, "Patient One"), patient(tenant, "Patient Two"));
        List<DoctorProfile> doctors = List.of(doctor(tenant, "Doctor One"), doctor(tenant, "Doctor Two"));
        staff(tenant, 3);
        List<AppointmentStatus> statuses = List.of(AppointmentStatus.SCHEDULED,
                AppointmentStatus.CONFIRMED, AppointmentStatus.COMPLETED, AppointmentStatus.CANCELLED,
                AppointmentStatus.CHECKED_IN, AppointmentStatus.NO_SHOW);
        List<Appointment> rows = new ArrayList<>();
        for (int i = 0; i < statuses.size(); i++) {
            LocalDate day = i < 5 ? LocalDate.now(ZoneOffset.UTC) : LocalDate.now(ZoneOffset.UTC).minusDays(1);
            OffsetDateTime start = day.atTime(9 + i, 0).atOffset(ZoneOffset.UTC);
            rows.add(appointment(tenant, patients.get(i % patients.size()), doctors.get(i % doctors.size()),
                    statuses.get(i), start, Instant.now().minusSeconds(60L - i)));
        }

        JsonNode body = dashboard(tenant.token(), LocalDate.now(ZoneOffset.UTC).toString());

        assertEquals(2, body.path("totalPatients").asInt());
        assertEquals(2, body.path("totalDoctors").asInt());
        assertEquals(3, body.path("totalStaff").asInt());
        assertEquals(6, body.path("totalAppointments").asInt());
        assertEquals(5, body.path("todayAppointments").asInt());
        assertEquals(2, body.path("pendingAppointments").asInt());
        assertEquals(5, body.path("recentAppointments").size());
        assertEquals(rows.get(5).getId().toString(), body.path("recentAppointments").get(0)
                .path("appointmentUuid").asText());
        assertEquals("Patient Two", body.path("recentAppointments").get(0).path("patientName").asText());
        assertEquals(1, body.path("appointmentStatusSummary").path("SCHEDULED").asInt());
        assertEquals(1, body.path("appointmentStatusSummary").path("CONFIRMED").asInt());
        assertEquals(1, body.path("appointmentStatusSummary").path("COMPLETED").asInt());
        assertEquals(1, body.path("appointmentStatusSummary").path("CANCELLED").asInt());
        assertEquals(1, body.path("appointmentStatusSummary").path("CHECKED_IN").asInt());
        assertEquals(1, body.path("appointmentStatusSummary").path("NO_SHOW").asInt());
        assertEquals(0, body.path("appointmentStatusSummary").path("IN_PROGRESS").asInt());
    }

    @Test
    void returnsZerosAndAnEmptyRecentListWhenTenantHasNoDashboardData() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);

        mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(tenant.token())))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalPatients").value(0))
                .andExpect(jsonPath("$.totalDoctors").value(0))
                .andExpect(jsonPath("$.totalStaff").value(0))
                .andExpect(jsonPath("$.totalAppointments").value(0))
                .andExpect(jsonPath("$.todayAppointments").value(0))
                .andExpect(jsonPath("$.pendingAppointments").value(0))
                .andExpect(jsonPath("$.recentAppointments").isEmpty())
                .andExpect(jsonPath("$.appointmentStatusSummary.SCHEDULED").value(0));
    }

    @Test
    void hospitalAdminsSeeOnlyTheirOwnHospitalsDashboardEvenIfUuidIsSupplied() throws Exception {
        TenantFixture first = tenant(MembershipRole.HOSPITAL_ADMIN);
        TenantFixture second = tenant(MembershipRole.HOSPITAL_ADMIN);
        Patient firstPatient = patient(first, "First Hospital Patient");
        DoctorProfile firstDoctor = doctor(first, "First Hospital Doctor");
        staff(first, 1);
        appointment(first, firstPatient, firstDoctor, AppointmentStatus.SCHEDULED,
                OffsetDateTime.now(ZoneOffset.UTC).plusHours(2), Instant.now());

        Patient secondPatient = patient(second, "Second Hospital Patient");
        DoctorProfile secondDoctor = doctor(second, "Second Hospital Doctor");
        staff(second, 2);
        appointment(second, secondPatient, secondDoctor, AppointmentStatus.CONFIRMED,
                OffsetDateTime.now(ZoneOffset.UTC).plusHours(3), Instant.now());

        JsonNode firstBody = dashboard(first.token(), null);
        MvcResult secondResult = mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(second.token()))
                        .param("hospitalUuid", first.hospital().getId().toString()))
                .andExpect(status().isOk()).andReturn();
        JsonNode secondBody = mapper.readTree(secondResult.getResponse().getContentAsString());

        assertEquals(1, firstBody.path("totalPatients").asInt());
        assertEquals(1, firstBody.path("totalDoctors").asInt());
        assertEquals(1, firstBody.path("totalStaff").asInt());
        assertEquals("First Hospital Patient", firstBody.path("recentAppointments").get(0)
                .path("patientName").asText());
        assertEquals(1, secondBody.path("totalPatients").asInt());
        assertEquals(1, secondBody.path("totalDoctors").asInt());
        assertEquals(2, secondBody.path("totalStaff").asInt());
        assertEquals("Second Hospital Patient", secondBody.path("recentAppointments").get(0)
                .path("patientName").asText());
        assertEquals(0, secondBody.path("appointmentStatusSummary").path("SCHEDULED").asInt());
        assertEquals(1, secondBody.path("appointmentStatusSummary").path("CONFIRMED").asInt());
    }

    @Test
    void requiresAuthenticationAndHospitalAdminRole() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);
        TenantFixture doctorTenant = tenant(MembershipRole.DOCTOR);
        TenantFixture billingTenant = tenant(MembershipRole.ACCOUNTS);
        AuthAccount platformAdmin = accounts.saveAndFlush(new AuthAccount(unique("platform"),
                passwordEncoder.encode(PASSWORD), "Platform Admin", SecurityRole.SUPER_ADMIN.name(), null));
        String platformToken = loginPlatform(platformAdmin.getUsername());

        mvc.perform(get("/api/reports/dashboard/stats"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(doctorTenant.token())))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/reports/summary")
                        .header("Authorization", bearer(doctorTenant.token())))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/reports/revenue")
                        .header("Authorization", bearer(doctorTenant.token())))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/reports/stock-alerts")
                        .header("Authorization", bearer(doctorTenant.token())))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(billingTenant.token())))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(platformToken)))
                .andExpect(status().isForbidden());
        mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(tenant.token())))
                .andExpect(status().isOk());
    }

    @Test
    void todayAppointmentsUseTheConfiguredHospitalLocalDay() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);
        tenant.hospital().configureTimeZone("Asia/Kolkata");
        hospitals.saveAndFlush(tenant.hospital());
        Patient patient = patient(tenant, "Timezone Patient");
        DoctorProfile doctor = doctor(tenant, "Timezone Doctor");
        appointment(tenant, patient, doctor, AppointmentStatus.SCHEDULED,
                OffsetDateTime.parse("2026-06-14T18:29:59Z"), Instant.parse("2026-06-14T17:00:00Z"));
        appointment(tenant, patient, doctor, AppointmentStatus.CONFIRMED,
                OffsetDateTime.parse("2026-06-14T18:30:00Z"), Instant.parse("2026-06-14T17:01:00Z"));

        JsonNode body = dashboard(tenant.token(), "2026-06-15");

        assertEquals(1, body.path("todayAppointments").asInt());
        assertEquals(2, body.path("totalAppointments").asInt());
    }

    @Test
    void hospitalLocalDayUsesCorrectBoundariesAcrossDaylightSavingTransition() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);
        tenant.hospital().configureTimeZone("America/New_York");
        hospitals.saveAndFlush(tenant.hospital());
        Patient patient = patient(tenant, "DST Patient");
        DoctorProfile doctor = doctor(tenant, "DST Doctor");
        appointment(tenant, patient, doctor, AppointmentStatus.SCHEDULED,
                OffsetDateTime.parse("2026-03-08T04:59:59Z"), Instant.parse("2026-03-07T20:00:00Z"));
        appointment(tenant, patient, doctor, AppointmentStatus.CONFIRMED,
                OffsetDateTime.parse("2026-03-08T05:00:00Z"), Instant.parse("2026-03-07T20:01:00Z"));
        appointment(tenant, patient, doctor, AppointmentStatus.COMPLETED,
                OffsetDateTime.parse("2026-03-09T03:59:59Z"), Instant.parse("2026-03-07T20:02:00Z"));
        appointment(tenant, patient, doctor, AppointmentStatus.CANCELLED,
                OffsetDateTime.parse("2026-03-09T04:00:00Z"), Instant.parse("2026-03-07T20:03:00Z"));

        JsonNode body = dashboard(tenant.token(), "2026-03-08");

        assertEquals(2, body.path("todayAppointments").asInt());
        assertEquals(4, body.path("totalAppointments").asInt());
    }

    @Test
    void dateBasedDashboardFailsClearlyWhenHospitalTimeZoneIsNotConfigured() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);
        tenant.hospital().configureTimeZone(null);
        hospitals.saveAndFlush(tenant.hospital());

        mvc.perform(get("/api/reports/dashboard/stats")
                        .header("Authorization", bearer(tenant.token())))
                .andExpect(status().isConflict());
    }

    @Test
    void legacyDashboardMetricsUseTenantScopedOpdIpdAndAuthoritativeBedStatuses() throws Exception {
        TenantFixture tenant = tenant(MembershipRole.HOSPITAL_ADMIN);
        Patient patient = patient(tenant, "Dashboard Patient");
        DoctorProfile doctor = doctor(tenant, "Dashboard Doctor");
        LocalDate date = LocalDate.of(2026, 6, 15);
        OpdVisit visit = opdVisits.saveAndFlush(new OpdVisit(tenant.hospital().getHospitalId(), tenant.hospital().getId(),
                patient.getId(), doctor.getId(), null, null, "opd", 1, date));
        opdVisits.saveAndFlush(new OpdVisit(tenant.hospital().getHospitalId(), tenant.hospital().getId(),
                patient.getId(), doctor.getId(), null, null, "opd", 2, date));

        Ward ward = wards.saveAndFlush(new Ward(tenant.hospital().getHospitalId(), "Ward", "WARD-1", null));
        Room room = rooms.saveAndFlush(new Room(tenant.hospital().getHospitalId(), ward, "101", "General",
                "1", null));
        Bed occupied = beds.saveAndFlush(new Bed(tenant.hospital().getHospitalId(), room, "1", "General", 0,
                BedStatus.OCCUPIED));
        beds.saveAndFlush(new Bed(tenant.hospital().getHospitalId(), room, "2", "General", 0,
                BedStatus.AVAILABLE));
        admissions.saveAndFlush(new IpdAdmission(UUID.randomUUID(), tenant.hospital().getId(), "IPD-DASH-1",
                patient.getId(), visit.getId(), null, occupied.getId(),
                Instant.parse("2026-06-15T01:00:00Z"), "Test", 0));

        JsonNode body = dashboard(tenant.token(), date.toString());

        assertEquals(1, body.path("todayOpdPatients").asInt());
        assertEquals(2, body.path("todayOpdVisits").asInt());
        assertEquals(1, body.path("currentAdmissions").asInt());
        assertEquals(2, body.path("bedOccupancy").path("totalBeds").asInt());
        assertEquals(1, body.path("bedOccupancy").path("occupiedBeds").asInt());
        assertEquals(1, body.path("bedOccupancy").path("availableBeds").asInt());
        assertEquals(50.0, body.path("bedOccupancy").path("occupancyPercentage").asDouble());
        assertEquals(0, body.path("todayRevenuePaise").asInt());
    }

    private TenantFixture tenant(MembershipRole role) throws Exception {
        long publicId = HOSPITAL_IDS.getAndIncrement();
        Instant now = Instant.now();
        Hospital hospital = new Hospital(UUID.randomUUID(), "Dashboard Hospital", "DASH-" + publicId,
                "Clinic", null, null, null, null, now);
        hospital.approve(publicId);
        hospital.configureTimeZone("UTC");
        hospital = hospitals.saveAndFlush(hospital);
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(unique(role.name()),
                passwordEncoder.encode(PASSWORD), role + " User", role.name(), publicId));
        HospitalMembership membership = memberships.saveAndFlush(new HospitalMembership(
                UUID.randomUUID(), account, hospital, role, now));
        return new TenantFixture(hospital, account, membership, loginHospital(account.getUsername(), publicId));
    }

    private Patient patient(TenantFixture tenant, String name) {
        UUID uuid = UUID.randomUUID();
        return patients.saveAndFlush(new Patient(uuid, tenant.hospital(), "DASH-" + uuid.toString().substring(0, 12),
                name, null, null, null, null, null, null, null, null, null, null, null, null, null,
                tenant.account().getId(), Instant.now()));
    }

    private DoctorProfile doctor(TenantFixture tenant, String fullName) {
        Instant now = Instant.now();
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(unique("doctor"),
                passwordEncoder.encode(PASSWORD), fullName, MembershipRole.DOCTOR.name(), tenant.hospital().getHospitalId()));
        HospitalMembership membership = memberships.saveAndFlush(new HospitalMembership(
                UUID.randomUUID(), account, tenant.hospital(), MembershipRole.DOCTOR, now));
        return doctors.saveAndFlush(new DoctorProfile(UUID.randomUUID(), tenant.hospital(), membership, null,
                "General Medicine", "MBBS", null, now));
    }

    private void staff(TenantFixture tenant, int count) {
        for (int i = 0; i < count; i++) {
            staff.saveAndFlush(new StaffMember(tenant.hospital().getHospitalId(), "Staff " + i, "Other", null,
                    "555" + String.format("%07d", i), null, "", "staff", null, "", null, null, "",
                    0, 0, 7, 30, true));
        }
    }

    private Appointment appointment(TenantFixture tenant, Patient patient, DoctorProfile doctor,
                                    AppointmentStatus status, OffsetDateTime startsAt, Instant createdAt) {
        Appointment appointment = new Appointment(UUID.randomUUID(), tenant.hospital(), patient, doctor, null,
                tenant.membership(), startsAt, startsAt.plusMinutes(30), "consultation", null, null, createdAt);
        if (status != AppointmentStatus.SCHEDULED) appointment.transition(status, createdAt.plusSeconds(1));
        return appointments.saveAndFlush(appointment);
    }

    private JsonNode dashboard(String token, String date) throws Exception {
        var request = get("/api/reports/dashboard/stats").header("Authorization", bearer(token));
        if (date != null) request.param("date", date);
        MvcResult result = mvc.perform(request).andExpect(status().isOk()).andReturn();
        return mapper.readTree(result.getResponse().getContentAsString());
    }

    private String loginHospital(String username, long hospitalId) throws Exception {
        MvcResult result = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("username", username,
                                "password", PASSWORD, "hospitalId", Long.toString(hospitalId)))))
                .andExpect(status().isOk()).andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }

    private String loginPlatform(String username) throws Exception {
        MvcResult result = mvc.perform(post("/api/auth/hospital-id-login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(java.util.Map.of("username", username,
                                "password", PASSWORD, "loginType", "SUPER_ADMIN"))))
                .andExpect(status().isOk()).andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }

    private static String unique(String prefix) {
        return prefix + UUID.randomUUID().toString().replace("-", "");
    }

    private static String bearer(String token) { return "Bearer " + token; }

    private record TenantFixture(Hospital hospital, AuthAccount account,
                                 HospitalMembership membership, String token) {}
}
