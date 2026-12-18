package com.caresync.backend.appointment;

import com.caresync.backend.appointment.entity.Appointment;
import com.caresync.backend.appointment.entity.AppointmentEvent;
import com.caresync.backend.appointment.repository.AppointmentEventRepository;
import com.caresync.backend.appointment.repository.AppointmentRepository;
import com.caresync.backend.department.repository.DepartmentRepository;
import com.caresync.backend.doctor.entity.DoctorProfile;
import com.caresync.backend.doctor.entity.DoctorSchedule;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.doctor.repository.DoctorScheduleExceptionRepository;
import com.caresync.backend.doctor.repository.DoctorScheduleRepository;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.repository.HospitalRegistrationRepository;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.membership.repository.MembershipAuditEventRepository;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.opd.repository.OpdVisitRepository;
import com.caresync.backend.opd.repository.VitalsRepository;
import com.caresync.backend.opd.repository.OpdConsultationRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.security.SecurityAuditEventRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.jdbc.core.JdbcTemplate;
import tools.jackson.databind.ObjectMapper;

import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = "caresync.security.jwt-secret=appointment-test-secret-only-for-tests-123456789")
@AutoConfigureMockMvc
class AppointmentControllerTests {
    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired AuthAccountRepository accounts;
    @Autowired HospitalRepository hospitals;
    @Autowired HospitalRegistrationRepository registrations;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired MembershipAuditEventRepository membershipAudits;
    @Autowired DoctorProfileRepository doctors;
    @Autowired DoctorScheduleRepository schedules;
    @Autowired DoctorScheduleExceptionRepository exceptions;
    @Autowired PatientRepository patients;
    @Autowired DepartmentRepository departments;
    @Autowired AppointmentRepository appointments;
    @Autowired AppointmentEventRepository appointmentEvents;
    @Autowired RefreshTokenRepository refreshTokens;
    @Autowired SecurityAuditEventRepository securityAudits;
    @Autowired OpdVisitRepository opdVisits;
    @Autowired VitalsRepository opdVitals;
    @Autowired OpdConsultationRepository opdConsultations;
    @Autowired JdbcTemplate jdbc;

    @BeforeEach
    void clearOnlyTestSchemaRowsInForeignKeyOrder() {
        jdbc.execute("CREATE TABLE IF NOT EXISTS opd_token_counters (hospital_uuid UUID NOT NULL, doctor_uuid UUID NOT NULL, visit_date DATE NOT NULL, last_token INTEGER NOT NULL, updated_at TIMESTAMP WITH TIME ZONE NOT NULL, PRIMARY KEY(hospital_uuid,doctor_uuid,visit_date))");
        opdConsultations.deleteAll();
        opdVitals.deleteAll();
        opdVisits.deleteAll();
        appointmentEvents.deleteAll();
        appointments.deleteAll();
        refreshTokens.deleteAll();
        membershipAudits.deleteAll();
        exceptions.deleteAll();
        schedules.deleteAll();
        doctors.deleteAll();
        memberships.deleteAll();
        patients.deleteAll();
        departments.deleteAll();
        registrations.deleteAll();
        securityAudits.deleteAll();
        hospitals.deleteAll();
        accounts.deleteAll();
    }

    @Test
    void flutterAppointmentCheckInContractAndUuidRetryCreateOneVisit() throws Exception {
        Fixture f=fixture("opd-flutter-contract");
        String token=login(f.hospital(),MembershipRole.RECEPTIONIST,"opd-contract-reception");
        String appointment=mvc.perform(post("/api/v1/appointments").header("Authorization",bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(f,"09:00")))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String appointmentUuid=mapper.readTree(appointment).path("appointmentUuid").asText();
        UUID localUuid=UUID.randomUUID();
        String request="{\"uuid\":\""+localUuid+"\",\"appointmentUuid\":\""+appointmentUuid
                +"\",\"visitDate\":\""+f.day()+"\",\"localVisitId\":42}";
        String first=mvc.perform(post("/api/v1/opd/visits").header("Authorization",bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        long firstId=mapper.readTree(first).path("id").asLong();
        mvc.perform(post("/api/v1/opd/visits").header("Authorization",bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.uuid").value(localUuid.toString()))
                .andExpect(jsonPath("$.id").value(firstId));
        org.junit.jupiter.api.Assertions.assertEquals(1,opdVisits.count());
    }

    @Test
    void consultationCrudIsTenantScopedAndRoleProtected() throws Exception {
        Fixture f=fixture("opd-consultation");
        String admin=login(f.hospital(),MembershipRole.ADMIN,"opd-consult-admin");
        String create="{\"patientUuid\":\""+f.patient().getUuid()+"\",\"doctorUuid\":\""+f.doctor().getId()+"\",\"visitDate\":\""+f.day()+"\"}";
        String visit=mvc.perform(post("/api/v1/opd/visits").header("Authorization",bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(create))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String uuid=mapper.readTree(visit).path("uuid").asText();
        String body="{\"complaint\":\"Headache\",\"history\":\"Two days\",\"examination\":\"Normal\",\"diagnosis\":\"Tension headache\",\"advice\":\"Rest\",\"medications\":[{\"name\":\"Drug\",\"dosage\":\"1 tablet\"}],\"followUpDate\":\""+f.day().plusDays(7)+"\"}";
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isForbidden());
        String doctor=loginExisting(f.hospital(),f.doctorUsername());
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(doctor))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk()).andExpect(jsonPath("$.complaint").value("Headache"));
        mvc.perform(get("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(admin)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.medications[0].name").value("Drug"));
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(doctor))
                        .contentType(MediaType.APPLICATION_JSON).content(body.replace("Headache","Migraine")))
                .andExpect(status().isOk()).andExpect(jsonPath("$.complaint").value("Migraine"));
        String unassignedUsername="opd-consult-unassigned-doctor";
        HospitalMembership unassignedMembership=membership(f.hospital(),MembershipRole.DOCTOR,unassignedUsername);
        doctors.saveAndFlush(new DoctorProfile(UUID.randomUUID(),f.hospital(),unassignedMembership,
                null,"General Medicine","MBBS",null,Instant.now()));
        String unassignedDoctor=loginExisting(f.hospital(),unassignedUsername);
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid)
                        .header("Authorization",bearer(unassignedDoctor))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isForbidden());
        String nurse=login(f.hospital(),MembershipRole.NURSE,"opd-consult-nurse");
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(nurse))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isForbidden());
        String receptionist=login(f.hospital(),MembershipRole.RECEPTIONIST,"opd-consult-reception");
        mvc.perform(get("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(receptionist)))
                .andExpect(status().isForbidden());
        Hospital other=hospital("OPD Other Hospital",247_890_123_890L);
        String otherAdmin=login(other,MembershipRole.ADMIN,"opd-consult-other");
        String otherDoctorUsername="opd-consult-other-doctor";
        HospitalMembership otherDoctorMembership=membership(other,MembershipRole.DOCTOR,otherDoctorUsername);
        doctors.saveAndFlush(new DoctorProfile(UUID.randomUUID(),other,otherDoctorMembership,
                null,"General Medicine","MBBS",null,Instant.now()));
        String otherDoctor=loginExisting(other,otherDoctorUsername);
        mvc.perform(get("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(otherAdmin)))
                .andExpect(status().isNotFound());
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(otherAdmin))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isForbidden());
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/consultation",uuid).header("Authorization",bearer(otherDoctor))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isNotFound());
    }

    @Test
    void nonClinicalMembershipsCannotCreateOpdVisits() throws Exception {
        Fixture f=fixture("opd-create-roles");
        String body="{\"patientUuid\":\""+f.patient().getUuid()+"\",\"doctorUuid\":\""+f.doctor().getId()+"\",\"visitDate\":\""+f.day()+"\"}";
        for (MembershipRole role : new MembershipRole[]{MembershipRole.ACCOUNTS, MembershipRole.PHARMACIST,
                MembershipRole.LAB_TECHNICIAN, MembershipRole.STAFF}) {
            String token=login(f.hospital(),role,"opd-create-"+role.name().toLowerCase());
            mvc.perform(post("/api/v1/opd/visits").header("Authorization",bearer(token))
                            .contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isForbidden());
        }
        org.junit.jupiter.api.Assertions.assertEquals(0,opdVisits.count());
    }

    @Test
    void uuidVitalsUpsertReadAndVisitStatusRetryAreIdempotent() throws Exception {
        Fixture f=fixture("opd-vitals-status");
        String admin=login(f.hospital(),MembershipRole.ADMIN,"opd-vitals-admin");
        String body="{\"patientUuid\":\""+f.patient().getUuid()+"\",\"doctorUuid\":\""+f.doctor().getId()+"\",\"visitDate\":\""+f.day()+"\"}";
        String visit=mvc.perform(post("/api/v1/opd/visits").header("Authorization",bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String uuid=mapper.readTree(visit).path("uuid").asText();
        String vitals="{\"bpSystolic\":120,\"bpDiastolic\":80,\"pulse\":72,\"temperatureC\":37.0}";
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/vitals",uuid).header("Authorization",bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(vitals))
                .andExpect(status().isOk()).andExpect(jsonPath("$.temperatureC").value(37.0));
        mvc.perform(get("/api/v1/opd/visits/by-uuid/{uuid}/vitals",uuid).header("Authorization",bearer(admin)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.pulse").value(72));
        mvc.perform(put("/api/v1/opd/visits/by-uuid/{uuid}/vitals",uuid).header("Authorization",bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(vitals.replace("72","74")))
                .andExpect(status().isOk()).andExpect(jsonPath("$.pulse").value(74));
        mvc.perform(patch("/api/v1/opd/visits/by-uuid/{uuid}/status",uuid).param("status","IN_CONSULTATION").header("Authorization",bearer(admin)))
                .andExpect(status().isOk());
        mvc.perform(patch("/api/v1/opd/visits/by-uuid/{uuid}/status",uuid).param("status","COMPLETED").header("Authorization",bearer(admin)))
                .andExpect(status().isOk());
        mvc.perform(patch("/api/v1/opd/visits/by-uuid/{uuid}/status",uuid).param("status","COMPLETED").header("Authorization",bearer(admin)))
                .andExpect(status().isOk());
    }

    @Test
    void createsScheduledAppointmentUsingConfiguredDoctorSlotAndStoresEvent() throws Exception {
        Fixture fixture = fixture("appointment-create");
        String token = login(fixture.hospital(), MembershipRole.RECEPTIONIST, "appointment-reception-create");
        String response = mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.status").value("SCHEDULED"))
                .andExpect(jsonPath("$.patientUuid").value(fixture.patient().getUuid().toString()))
                .andExpect(jsonPath("$.endsAt").value(org.hamcrest.Matchers.containsString("09:30")))
                .andReturn().getResponse().getContentAsString();
        String appointmentId = mapper.readTree(response).path("appointmentUuid").asText();

        mvc.perform(get("/api/v1/appointments/{id}/events", appointmentId)
                        .header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$[0].eventType").value("CREATED"));
        mvc.perform(get("/api/v1/appointments").header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.items.length()").value(1));
    }

    @Test
    void reschedulesCancelsAndFiltersAppointmentsWithinHospital() throws Exception {
        Fixture fixture = fixture("resched-filter");
        String token = login(fixture.hospital(), MembershipRole.ADMIN, "appointment-admin-reschedule");
        String created = mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String id = mapper.readTree(created).path("appointmentUuid").asText();
        OffsetDateTime rescheduledStart = fixture.day().atTime(10, 0)
                .atZone(ZoneId.of("Asia/Kolkata")).toOffsetDateTime();

        mvc.perform(post("/api/v1/appointments/{id}/reschedule", id)
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"startsAt\":\"" + rescheduledStart + "\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.startsAt").value(org.hamcrest.Matchers.containsString("10:00")));

        OffsetDateTime dayStart = fixture.day().atStartOfDay(ZoneId.of("Asia/Kolkata")).toOffsetDateTime();
        OffsetDateTime nextDay = fixture.day().plusDays(1).atStartOfDay(ZoneId.of("Asia/Kolkata")).toOffsetDateTime();
        mvc.perform(get("/api/v1/appointments").header("Authorization", bearer(token))
                        .param("doctorUuid", fixture.doctor().getId().toString())
                        .param("patientUuid", fixture.patient().getUuid().toString())
                        .param("status", "SCHEDULED")
                        .param("from", dayStart.toString()).param("until", nextDay.toString()))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.totalElements").value(1))
                .andExpect(jsonPath("$.items[0].appointmentUuid").value(id));

        mvc.perform(post("/api/v1/appointments/{id}/cancel", id).header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("CANCELLED"));
        mvc.perform(get("/api/v1/appointments").header("Authorization", bearer(token))
                        .param("status", "CANCELLED"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.totalElements").value(1));
    }

    @Test
    void rejectsInvalidReferencesUnauthorizedRolesAndCrossHospitalAppointmentReads() throws Exception {
        Fixture fixture = fixture("appointment-authorization");
        String receptionist = login(fixture.hospital(), MembershipRole.RECEPTIONIST, "appointment-reception-auth");
        String doctor = loginExisting(fixture.hospital(), fixture.doctorUsername());

        mvc.perform(get("/api/v1/appointments")).andExpect(status().isUnauthorized());
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(doctor))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isForbidden());
        String invalidPatient = "{\"patientUuid\":\"" + UUID.randomUUID() + "\",\"doctorUuid\":\""
                + fixture.doctor().getId() + "\",\"startsAt\":\"" + startAt(fixture, "09:00")
                + "\",\"appointmentType\":\"CONSULTATION\"}";
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(receptionist))
                        .contentType(MediaType.APPLICATION_JSON).content(invalidPatient))
                .andExpect(status().isNotFound());
        String invalidDoctor = "{\"patientUuid\":\"" + fixture.patient().getUuid() + "\",\"doctorUuid\":\""
                + UUID.randomUUID() + "\",\"startsAt\":\"" + startAt(fixture, "09:00")
                + "\",\"appointmentType\":\"CONSULTATION\"}";
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(receptionist))
                        .contentType(MediaType.APPLICATION_JSON).content(invalidDoctor))
                .andExpect(status().isNotFound());

        String created = mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(receptionist))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String id = mapper.readTree(created).path("appointmentUuid").asText();
        Hospital otherHospital = hospital("Appointment Isolated Hospital", 247_890_123_999L);
        String otherToken = login(otherHospital, MembershipRole.ADMIN, "appointment-admin-isolated");
        mvc.perform(get("/api/v1/appointments/{id}", id).header("Authorization", bearer(otherToken)))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/v1/appointments").header("Authorization", bearer(otherToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.totalElements").value(0));
    }

    @Test
    void rejectsOverlappingAndCrossHospitalPatientAppointments() throws Exception {
        Fixture fixture = fixture("appointment-conflict");
        String token = login(fixture.hospital(), MembershipRole.ADMIN, "appointment-admin-conflict");
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isConflict());

        Hospital otherHospital = hospital("Appointment Other Hospital", 247_890_123_012L);
        String otherToken = login(otherHospital, MembershipRole.RECEPTIONIST, "appointment-reception-other");
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(otherToken))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "10:00")))
                .andExpect(status().isNotFound());
    }

    @Test
    void concurrentBookingRequestsCannotDoubleBookDoctorSlot() throws Exception {
        Fixture fixture = fixture("appointment-concurrent");
        String token = login(fixture.hospital(), MembershipRole.RECEPTIONIST, "appointment-reception-concurrent");
        String body = createJson(fixture, "09:00");
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService executor = Executors.newFixedThreadPool(2);
        try {
            var booking = (java.util.concurrent.Callable<Integer>) () -> {
                ready.countDown();
                if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Concurrent test start timed out");
                return mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(token))
                                .contentType(MediaType.APPLICATION_JSON).content(body))
                        .andReturn().getResponse().getStatus();
            };
            Future<Integer> first = executor.submit(booking);
            Future<Integer> second = executor.submit(booking);
            org.junit.jupiter.api.Assertions.assertTrue(ready.await(10, TimeUnit.SECONDS));
            start.countDown();
            int firstStatus = first.get(30, TimeUnit.SECONDS);
            int secondStatus = second.get(30, TimeUnit.SECONDS);
            org.junit.jupiter.api.Assertions.assertTrue(
                    (firstStatus == 201 && secondStatus == 409) || (firstStatus == 409 && secondStatus == 201),
                    "Expected exactly one booking and one conflict, got " + firstStatus + " and " + secondStatus);
        } finally {
            executor.shutdownNow();
        }
    }

    @Test
    void enforcesStatusTransitionsAndPersistsAuditHistory() throws Exception {
        Fixture fixture = fixture("appointment-status");
        String receptionist = login(fixture.hospital(), MembershipRole.RECEPTIONIST, "appointment-reception-status");
        String doctorToken = loginExisting(fixture.hospital(), fixture.doctorUsername());
        String response = mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(receptionist))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(fixture, "09:00")))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String id = mapper.readTree(response).path("appointmentUuid").asText();

        mvc.perform(patch("/api/v1/appointments/{id}/status", id).header("Authorization", bearer(receptionist))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"status\":\"CONFIRMED\"}"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("CONFIRMED"));
        mvc.perform(patch("/api/v1/appointments/{id}/status", id).header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"status\":\"IN_PROGRESS\"}"))
                .andExpect(status().isConflict());
        mvc.perform(patch("/api/v1/appointments/{id}/status", id).header("Authorization", bearer(receptionist))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"status\":\"CHECKED_IN\"}"))
                .andExpect(status().isOk());
        mvc.perform(patch("/api/v1/appointments/{id}/status", id).header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content("{\"status\":\"IN_PROGRESS\"}"))
                .andExpect(status().isOk());
        mvc.perform(post("/api/v1/appointments/{id}/cancel", id).header("Authorization", bearer(receptionist)))
                .andExpect(status().isConflict());
        mvc.perform(get("/api/v1/appointments/{id}/events", id).header("Authorization", bearer(receptionist)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.length()").value(4));
    }

    @Test
    void unscheduledSlotReturnsConflictAndUtcBoundaryInstantResolvesHospitalTimezoneDate() throws Exception {
        Fixture f = fixture("timezone-boundary");
        String admin = login(f.hospital(), MembershipRole.ADMIN, "tz-admin");

        // 14:00 is outside the fixture's 09:00-11:00 schedule -> HTTP 409 conflict
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(createJson(f, "14:00")))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.error").value("Requested start time is not an available Doctor Schedule slot"));

        // Create an early-morning Asia/Kolkata schedule (00:00-01:00) where 00:20+05:30 equals previous UTC day 18:50Z
        LocalDate kolkataDay = f.day().plusDays(1);
        schedules.saveAndFlush(new DoctorSchedule(UUID.randomUUID(), f.hospital(), f.doctor(),
                kolkataDay.getDayOfWeek().getValue(), LocalTime.of(0, 0), LocalTime.of(1, 0),
                20, kolkataDay, null, Instant.now()));
        OffsetDateTime utcEquivalent = kolkataDay.atTime(0, 20)
                .atZone(ZoneId.of("Asia/Kolkata")).withZoneSameInstant(java.time.ZoneOffset.UTC).toOffsetDateTime();
        String body = "{\"patientUuid\":\"" + f.patient().getUuid() + "\",\"doctorUuid\":\"" + f.doctor().getId()
                + "\",\"startsAt\":\"" + utcEquivalent + "\",\"appointmentType\":\"CONSULTATION\",\"reason\":\"TZ check\"}";
        mvc.perform(post("/api/v1/appointments").header("Authorization", bearer(admin))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.doctorUuid").value(f.doctor().getId().toString()));
    }

    private Fixture fixture(String key) {
        Hospital hospital = hospital("Appointment " + key, 247_890_123_010L + Math.abs(key.hashCode() % 1000));
        String doctorUsername = key + "-doctor";
        HospitalMembership doctorMembership = membership(hospital, MembershipRole.DOCTOR, doctorUsername);
        DoctorProfile doctor = doctors.saveAndFlush(new DoctorProfile(UUID.randomUUID(), hospital, doctorMembership,
                null, "General Medicine", "MBBS", null, Instant.now()));
        Patient patient = patients.saveAndFlush(new Patient(UUID.randomUUID(), hospital, "UHID-" + key, "Patient " + key,
                null, null, null, null, null, null, null, null, null, null, null, null, null,
                doctorMembership.getAccount().getId(), Instant.now()));
        LocalDate day = LocalDate.now(ZoneId.of("Asia/Kolkata")).plusDays(7);
        schedules.saveAndFlush(new DoctorSchedule(UUID.randomUUID(), hospital, doctor, day.getDayOfWeek().getValue(),
                LocalTime.of(9, 0), LocalTime.of(11, 0), 30, day, null, Instant.now()));
        return new Fixture(hospital, doctor, patient, day, doctorUsername);
    }

    private Hospital hospital(String name, long publicId) {
        Hospital hospital = new Hospital(UUID.randomUUID(), name, "AP" + (publicId % 1000), "Clinic",
                null, null, null, null, Instant.now());
        hospital.approve(publicId);
        hospital.configureTimeZone("Asia/Kolkata");
        return hospitals.saveAndFlush(hospital);
    }

    private HospitalMembership membership(Hospital hospital, MembershipRole role, String username) {
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username,
                passwordEncoder.encode("StrongPassword9!"), "Appointment Test User", role.name(), hospital.getHospitalId()));
        return memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, role, Instant.now()));
    }

    private String login(Hospital hospital, MembershipRole role, String username) throws Exception {
        membership(hospital, role, username);
        return loginExisting(hospital, username);
    }

    private String loginExisting(Hospital hospital, String username) throws Exception {
        String response = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"" + username + "\",\"password\":\"StrongPassword9!\",\"hospitalId\":\""
                                + hospital.getHospitalId() + "\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return mapper.readTree(response).path("accessToken").asText();
    }

    private static String createJson(Fixture fixture, String time) {
        OffsetDateTime start = startAt(fixture, time);
        return "{\"patientUuid\":\"" + fixture.patient().getUuid() + "\",\"doctorUuid\":\"" + fixture.doctor().getId()
                + "\",\"startsAt\":\"" + start + "\",\"appointmentType\":\"CONSULTATION\",\"reason\":\"Review\"}";
    }

    private static OffsetDateTime startAt(Fixture fixture, String time) {
        return fixture.day().atTime(LocalTime.parse(time)).atZone(ZoneId.of("Asia/Kolkata")).toOffsetDateTime();
    }

    private static String bearer(String token) { return "Bearer " + token; }
    private record Fixture(Hospital hospital, DoctorProfile doctor, Patient patient, LocalDate day,
                           String doctorUsername) {}
}
