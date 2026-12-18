package com.caresync.backend;

import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import com.caresync.backend.security.RefreshTokenRepository;
import com.caresync.backend.security.SecurityAuditEventRepository;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.billing.repository.InvoiceRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.reference.AdmissionRepository;
import com.caresync.backend.reference.PrescriptionRepository;
import com.caresync.backend.reference.VisitRepository;
import com.caresync.backend.pharmacy.entity.MedicineBatch;
import com.caresync.backend.pharmacy.repository.MedicineBatchRepository;
import com.caresync.backend.pharmacy.repository.MedicineRepository;
import com.caresync.backend.pharmacy.repository.DispensingRepository;
import com.caresync.backend.staff.entity.StaffMember;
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

import java.time.LocalDate;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.hamcrest.Matchers.hasSize;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-business-test-secret-change-before-deployment",
        "spring.datasource.url=jdbc:h2:mem:caresync-business-test;DB_CLOSE_DELAY=-1;DB_CLOSE_ON_EXIT=FALSE",
        "spring.datasource.driver-class-name=org.h2.Driver",
        "spring.jpa.database-platform=org.hibernate.dialect.H2Dialect"
})
@AutoConfigureMockMvc
class BusinessApiTests {
    private static final long HOSPITAL_ONE_ID = 234_567_890_042L;
    private static final long HOSPITAL_TWO_ID = 234_567_890_043L;
    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired AuthAccountRepository accounts;
    @Autowired RefreshTokenRepository refreshTokens;
    @Autowired SecurityAuditEventRepository auditEvents;
    @Autowired PasswordEncoder passwordEncoder;
    @Autowired PatientRepository patients;
    @Autowired HospitalRepository hospitals;
    @Autowired InvoiceRepository invoices;
    @Autowired HospitalMembershipRepository memberships;
    @Autowired VisitRepository visits;
    @Autowired AdmissionRepository admissions;
    @Autowired PrescriptionRepository prescriptions;
    @Autowired StaffRepository staff;
    @Autowired MedicineBatchRepository batches;
    @Autowired MedicineRepository medicines;
    @Autowired DispensingRepository dispensings;

    private Patient patient;
    private Patient otherHospitalPatient;
    private Hospital hospitalOne;
    private Hospital hospitalTwo;
    private StaffMember doctor;
    private StaffMember otherHospitalDoctor;

    @BeforeEach
    void resetAccounts() {
        refreshTokens.deleteAll();
        auditEvents.deleteAll();
        invoices.deleteAll();
        prescriptions.deleteAll();
        admissions.deleteAll();
        visits.deleteAll();
        patients.deleteAll();
        memberships.deleteAll();
        accounts.deleteAll();

        hospitalOne = ensureHospital(HOSPITAL_ONE_ID, "Business Test Hospital One");
        hospitalTwo = ensureHospital(HOSPITAL_TWO_ID, "Business Test Hospital Two");

        saveMember("accounts1", "Billing Officer", MembershipRole.ACCOUNTS, hospitalOne);
        saveMember("admin1", "Hospital Admin", MembershipRole.ADMIN, hospitalOne);
        AuthAccount otherAccountsUser = saveMember("accounts2", "Other Billing Officer", MembershipRole.ACCOUNTS, hospitalTwo);
        saveMember("receptionist1", "Receptionist", MembershipRole.RECEPTIONIST, hospitalOne);
        saveMember("pharmacy1", "Pharmacist", MembershipRole.PHARMACIST, hospitalOne);
        AuthAccount doctorUser = saveMember("doctor1", "Doctor", MembershipRole.DOCTOR, hospitalOne);
        saveMember("doctor2", "Other Doctor", MembershipRole.DOCTOR, hospitalTwo);
        saveMember("lab1", "Lab Technician", MembershipRole.LAB_TECHNICIAN, hospitalOne);

        patient = patients.save(newPatient(hospitalOne, doctorUser.getId(), "Test Patient"));
        otherHospitalPatient = patients.save(newPatient(hospitalTwo, otherAccountsUser.getId(), "Other Hospital Patient"));
        doctor = saveDoctor(HOSPITAL_ONE_ID, "Test Doctor", "5550001");
        otherHospitalDoctor = saveDoctor(HOSPITAL_TWO_ID, "Other Hospital Doctor", "5550002");
    }

    private AuthAccount saveMember(String username, String fullName, MembershipRole role, Hospital hospital) {
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username,
                passwordEncoder.encode("CorrectHorseBattery9!"), fullName, role.name(), hospital.getHospitalId()));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital, role, Instant.now()));
        return account;
    }

    private Hospital ensureHospital(long publicId, String name) {
        Hospital hospital = hospitals.findByHospitalIdAndStatus(publicId, HospitalStatus.APPROVED).orElseGet(() -> {
            Hospital created = new Hospital(UUID.randomUUID(), name, name.substring(0, 3), "Clinic",
                    null, null, null, null, Instant.now());
            created.approve(publicId);
            created.configureTimeZone("UTC");
            return hospitals.saveAndFlush(created);
        });
        if (hospital.getTimeZone() == null) {
            hospital.configureTimeZone("UTC");
            hospital = hospitals.saveAndFlush(hospital);
        }
        return hospital;
    }

    private static Patient newPatient(Hospital hospital, long actorAccountId, String name) {
        UUID uuid = UUID.randomUUID();
        return new Patient(uuid, hospital, "UHID-" + uuid.toString().substring(0, 8), name,
                null, null, null, null, null, null, null, null, null, null, null, null, null,
                actorAccountId, Instant.now());
    }

    @Test
    void invoiceTotalsAndPaymentsAreCalculatedAndHospitalScoped() throws Exception {
        String billingToken = login("accounts1");
        String invoiceUuid = UUID.randomUUID().toString();
        String invoiceJson = """
                {
                  "uuid": "%s",
                  "patientId": %d,
                  "patientName": "Test Patient",
                  "uhid": "%s",
                  "invoiceType": "opd",
                  "discountPaise": 100,
                  "items": [
                    {"itemType":"service","description":"Consultation","qty":2,"unitPricePaise":1000,"discountPaise":0,"taxRatePct":10}
                  ]
                }
                """.formatted(invoiceUuid, patient.getId(), patient.getUhid());
        MvcResult created = mvc.perform(post("/api/billing/invoices")
                        .header("Authorization", bearer(billingToken))
                        .contentType(MediaType.APPLICATION_JSON).content(invoiceJson))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.subtotalPaise").value(2000))
                .andExpect(jsonPath("$.taxPaise").value(200))
                .andExpect(jsonPath("$.totalPaise").value(2100))
                .andExpect(jsonPath("$.duePaise").value(2100))
                .andReturn();
        long invoiceId = mapper.readTree(created.getResponse().getContentAsString()).path("id").asLong();

        // Offline retry with same client UUID returns the existing invoice without duplicating it.
        mvc.perform(post("/api/billing/invoices")
                        .header("Authorization", bearer(billingToken))
                        .contentType(MediaType.APPLICATION_JSON).content(invoiceJson))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.id").value(invoiceId));
        assertEquals(1L, invoices.count());

        String idempotencyKey = UUID.randomUUID().toString();
        String paymentRequest = mapper.writeValueAsString(Map.of("paymentMode", "cash", "amountPaise", 2000,
                "idempotencyKey", idempotencyKey));
        MvcResult firstPayment = mvc.perform(post("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(billingToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(paymentRequest))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("partial"))
                .andExpect(jsonPath("$.duePaise").value(100))
                .andReturn();
        long paymentId = mapper.readTree(firstPayment.getResponse().getContentAsString())
                .path("payments").get(0).path("id").asLong();
        mvc.perform(post("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(billingToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(paymentRequest))
                .andExpect(status().isOk()).andExpect(jsonPath("$.paidPaise").value(2000))
                .andExpect(jsonPath("$.payments", hasSize(1)))
                .andExpect(jsonPath("$.payments[0].id").value(paymentId));
        mvc.perform(post("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(billingToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("paymentMode", "cash", "amountPaise", 1999,
                                "idempotencyKey", idempotencyKey))))
                .andExpect(status().isConflict());

        // Legacy callers without a key retain the existing request contract.
        mvc.perform(post("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(billingToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("paymentMode", "cash", "amountPaise", 100))))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("paid"));

        mvc.perform(post("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(billingToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("paymentMode", "cash", "amountPaise", 1))))
                .andExpect(status().isBadRequest());

        mvc.perform(get("/api/billing/invoices/page?page=0&size=10&status=paid&invoiceType=opd&query=Test")
                        .header("Authorization", bearer(billingToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.items", hasSize(1)))
                .andExpect(jsonPath("$.totalElements").value(1));
        mvc.perform(get("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(billingToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$", hasSize(2)));
        mvc.perform(get("/api/billing/payments/{id}", paymentId)
                        .header("Authorization", bearer(billingToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.id").value(paymentId));
        mvc.perform(get("/api/billing/payments/{id}", paymentId)
                        .header("Authorization", bearer(login("doctor1"))))
                .andExpect(status().isForbidden());

        String otherHospitalToken = login("accounts2");
        mvc.perform(get("/api/billing/invoices/{id}", invoiceId)
                        .header("Authorization", bearer(otherHospitalToken)))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/billing/payments/{id}", paymentId)
                        .header("Authorization", bearer(otherHospitalToken)))
                .andExpect(status().isNotFound());

        String reportDate = LocalDate.now(ZoneOffset.UTC).toString();
        mvc.perform(get("/api/reports/revenue")
                        .param("from", reportDate).param("to", reportDate)
                        .header("Authorization", bearer(billingToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].revenuePaise").value(2100));
        mvc.perform(get("/api/reports/revenue")
                        .param("from", reportDate).param("to", reportDate)
                        .header("Authorization", bearer(otherHospitalToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].revenuePaise").value(0));

        mvc.perform(get("/api/staff").header("Authorization", bearer(billingToken)))
                .andExpect(status().isForbidden());
    }

    @Test
    void patientIdentityIsHospitalScopedAndCreateIsSafeToReplay() throws Exception {
        String uuid = UUID.randomUUID().toString();
        String request = mapper.writeValueAsString(Map.of(
                "uuid", uuid,
                "uhid", "UHID-SYNC-" + uuid.substring(0, 8),
                "name", "Sync Patient"));
        String receptionistToken = login("receptionist1");

        MvcResult created = mvc.perform(post("/api/patients")
                        .header("Authorization", bearer(receptionistToken))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.uuid").value(uuid))
                .andReturn();
        long id = mapper.readTree(created.getResponse().getContentAsString()).path("id").asLong();

        mvc.perform(post("/api/patients")
                        .header("Authorization", bearer(receptionistToken))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.id").value(id));

        mvc.perform(get("/api/patients/by-uuid/{uuid}", uuid)
                        .header("Authorization", bearer(login("doctor2"))))
                .andExpect(status().isNotFound());
    }

    @Test
    void staffPhoneMustContainExactlyTenDigits() throws Exception {
        String token = login("admin1");
        Map<String, Object> request = new java.util.HashMap<>(Map.of(
                "name", "Phone Validation Staff",
                "gender", "Other",
                "phone", "9876543210",
                "role", "staff",
                "consultationFeePaise", 0L,
                "followupFeePaise", 0L));

        mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(request)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.phone").value("9876543210"));

        for (String invalidPhone : java.util.List.of("12345abc90", "123456789", "12345678901")) {
            request.put("phone", invalidPhone);
            mvc.perform(post("/api/staff").header("Authorization", bearer(token))
                            .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(request)))
                    .andExpect(status().isBadRequest());
        }
    }

    @Test
    void invoiceDiscountUsesPostItemDiscountTotalAndCannotMakeInvoiceNegative() throws Exception {
        String token = login("accounts1");
        Map<String, Object> common = Map.of(
                "patientId", patient.getId(),
                "patientName", patient.getName(),
                "invoiceType", "opd",
                "discountPaise", 0,
                "items", java.util.List.of(Map.of("itemType", "service", "description", "Consultation",
                        "qty", 1, "unitPricePaise", 1000, "discountPaise", 600, "taxRatePct", 0)));

        Map<String, Object> nullItem = new java.util.HashMap<>(common);
        nullItem.put("items", java.util.Collections.singletonList(null));
        mvc.perform(post("/api/billing/invoices").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(nullItem)))
                .andExpect(status().isBadRequest());

        Map<String, Object> invalid = new java.util.HashMap<>(common);
        invalid.put("discountPaise", 401);
        mvc.perform(post("/api/billing/invoices").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(invalid)))
                .andExpect(status().isBadRequest());

        Map<String, Object> valid = new java.util.HashMap<>(common);
        valid.put("discountPaise", 400);
        mvc.perform(post("/api/billing/invoices").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(valid)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.totalPaise").value(0))
                .andExpect(jsonPath("$.duePaise").value(0));

        Map<String, Object> foreignPatient = new java.util.HashMap<>(common);
        foreignPatient.put("patientId", otherHospitalPatient.getId());
        mvc.perform(post("/api/billing/invoices").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(foreignPatient)))
                .andExpect(status().isNotFound());
    }

    @Test
    void concurrentIdenticalPaymentRetriesCreateOneLogicalPayment() throws Exception {
        String token = login("accounts1");
        MvcResult created = mvc.perform(post("/api/billing/invoices")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "patientName", patient.getName(), "invoiceType", "opd", "discountPaise", 0,
                                "items", java.util.List.of(Map.of("itemType", "other", "description", "Test charge",
                                        "qty", 1, "unitPricePaise", 1000, "discountPaise", 0, "taxRatePct", 0))))))
                .andExpect(status().isCreated()).andReturn();
        long invoiceId = mapper.readTree(created.getResponse().getContentAsString()).path("id").asLong();
        String request = mapper.writeValueAsString(Map.of("paymentMode", "upi", "amountPaise", 600,
                "referenceNo", "REF-RETRY", "idempotencyKey", UUID.randomUUID().toString()));

        ExecutorService executor = Executors.newFixedThreadPool(2);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        try {
            Future<MvcResult> first = executor.submit(
                    () -> concurrentPayment(token, invoiceId, request, ready, start));
            Future<MvcResult> second = executor.submit(
                    () -> concurrentPayment(token, invoiceId, request, ready, start));
            assertTrue(ready.await(10, TimeUnit.SECONDS));
            start.countDown();
            MvcResult firstResponse = first.get(30, TimeUnit.SECONDS);
            MvcResult secondResponse = second.get(30, TimeUnit.SECONDS);
            assertEquals(200, firstResponse.getResponse().getStatus());
            assertEquals(200, secondResponse.getResponse().getStatus());
            JsonNode firstInvoice = mapper.readTree(firstResponse.getResponse().getContentAsString());
            JsonNode secondInvoice = mapper.readTree(secondResponse.getResponse().getContentAsString());
            assertEquals(600, firstInvoice.path("paidPaise").asLong());
            assertEquals(600, secondInvoice.path("paidPaise").asLong());
            assertEquals(1, firstInvoice.path("payments").size());
            assertEquals(firstInvoice.path("payments").get(0).path("id").asLong(),
                    secondInvoice.path("payments").get(0).path("id").asLong());
        } finally {
            start.countDown();
            executor.shutdownNow();
        }
    }

    @Test
    void dispensingConsumesEarliestUnexpiredBatchesAndRejectsShortage() throws Exception {
        String token = login("pharmacy1");
        MvcResult medicineResponse = mvc.perform(post("/api/pharmacy/medicines")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Medicine A","form":"tablet","strength":"10mg","unit":"tablet",
                                 "taxRatePct":0,"reorderLevel":5}
                                """))
                .andExpect(status().isCreated())
                .andReturn();
        long medicineId = mapper.readTree(medicineResponse.getResponse().getContentAsString()).path("id").asLong();

        receive(token, medicineId, "BATCH-LATE", LocalDate.now(ZoneOffset.UTC).plusMonths(8), 5, 200);
        receive(token, medicineId, "BATCH-EARLY", LocalDate.now(ZoneOffset.UTC).plusMonths(2), 2, 100);

        mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(), "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 1),
                                        Map.of("medicineId", medicineId, "quantity", 1))))))
                .andExpect(status().isBadRequest());

        mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", otherHospitalPatient.getId(), "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 1))))))
                .andExpect(status().isNotFound());

        MvcResult dispensed = mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(), "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 5))))))
                .andExpect(status().isCreated())
                .andReturn();
        JsonNode response = mapper.readTree(dispensed.getResponse().getContentAsString());
        assertEquals(2, response.path("items").size());
        assertEquals("BATCH-EARLY", response.path("items").get(0).path("batchNo").asText());
        assertEquals(800, response.path("totalAmountPaise").asLong());

        mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(), "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 3))))))
                .andExpect(status().isConflict());
        MvcResult medicineList = mvc.perform(get("/api/pharmacy/medicines")
                        .header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andReturn();
        assertEquals(2, findById(mapper.readTree(medicineList.getResponse().getContentAsString()), medicineId)
                .path("stockQty").asInt());
    }

    @Test
    void pharmacyCatalogIsPagedAndDispensingIdempotencyPreventsRepeatedStockDeduction() throws Exception {
        String token = login("pharmacy1");
        MvcResult medicineResponse = mvc.perform(post("/api/pharmacy/medicines")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Retry Medicine","genericName":"Retry Generic","form":"tablet",
                                 "strength":"5mg","category":"analgesic","unit":"tablet",
                                 "taxRatePct":0,"reorderLevel":2}
                                """))
                .andExpect(status().isCreated()).andReturn();
        long medicineId = mapper.readTree(medicineResponse.getResponse().getContentAsString()).path("id").asLong();
        receive(token, medicineId, "RETRY-BATCH", LocalDate.now(ZoneOffset.UTC).plusDays(30), 5, 100);

        mvc.perform(post("/api/pharmacy/medicines").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"retry medicine","form":"tablet","strength":"5mg",
                                 "taxRatePct":0,"reorderLevel":0}
                                """))
                .andExpect(status().isConflict());

        mvc.perform(get("/api/pharmacy/medicines/{id}", medicineId).header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.stockQty").value(5));
        mvc.perform(get("/api/pharmacy/medicines/page?query=retry&category=analgesic&page=0&size=10")
                        .header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.items", hasSize(1)))
                .andExpect(jsonPath("$.totalElements").value(1));

        var batch = batches.findAllByHospitalIdAndMedicineIdAndDeletedFalseOrderByExpiryDateAsc(
                HOSPITAL_ONE_ID, medicineId).getFirst();
        saveMember("pharmacy2", "Other Hospital Pharmacist", MembershipRole.PHARMACIST, hospitalTwo);
        mvc.perform(get("/api/pharmacy/batches/{id}", batch.getId())
                        .header("Authorization", bearer(login("pharmacy2"))))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/pharmacy/medicines").header("Authorization", bearer(login("accounts1"))))
                .andExpect(status().isForbidden());

        String key = UUID.randomUUID().toString();
        Map<String, Object> request = Map.of("patientId", patient.getId(), "idempotencyKey", key,
                "items", java.util.List.of(Map.of("medicineId", medicineId, "quantity", 2)));
        String requestJson = mapper.writeValueAsString(request);
        MvcResult first = mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(requestJson))
                .andExpect(status().isCreated()).andReturn();
        long firstId = mapper.readTree(first.getResponse().getContentAsString()).path("id").asLong();
        MvcResult retry = mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(requestJson))
                .andExpect(status().isCreated()).andReturn();
        assertEquals(firstId, mapper.readTree(retry.getResponse().getContentAsString()).path("id").asLong());

        mvc.perform(post("/api/pharmacy/dispensings").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "idempotencyKey", key,
                                "items", java.util.List.of(Map.of("medicineId", medicineId, "quantity", 3))))))
                .andExpect(status().isConflict());
        MvcResult list = mvc.perform(get("/api/pharmacy/medicines").header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andReturn();
        assertEquals(3, findById(mapper.readTree(list.getResponse().getContentAsString()), medicineId)
                .path("stockQty").asInt());

        String concurrentKey = UUID.randomUUID().toString();
        String concurrentRequest = mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                "idempotencyKey", concurrentKey,
                "items", java.util.List.of(Map.of("medicineId", medicineId, "quantity", 1))));
        ExecutorService executor = Executors.newFixedThreadPool(2);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        try {
            Future<MvcResult> firstConcurrent = executor.submit(
                    () -> concurrentDispenseResult(token, concurrentRequest, ready, start));
            Future<MvcResult> secondConcurrent = executor.submit(
                    () -> concurrentDispenseResult(token, concurrentRequest, ready, start));
            assertTrue(ready.await(10, TimeUnit.SECONDS));
            start.countDown();
            MvcResult concurrentFirst = firstConcurrent.get(30, TimeUnit.SECONDS);
            MvcResult concurrentSecond = secondConcurrent.get(30, TimeUnit.SECONDS);
            assertEquals(201, concurrentFirst.getResponse().getStatus());
            assertEquals(201, concurrentSecond.getResponse().getStatus());
            assertEquals(mapper.readTree(concurrentFirst.getResponse().getContentAsString()).path("id").asLong(),
                    mapper.readTree(concurrentSecond.getResponse().getContentAsString()).path("id").asLong());
            MvcResult afterConcurrent = mvc.perform(get("/api/pharmacy/medicines")
                            .header("Authorization", bearer(token)))
                    .andExpect(status().isOk()).andReturn();
            assertEquals(2, findById(mapper.readTree(afterConcurrent.getResponse().getContentAsString()), medicineId)
                    .path("stockQty").asInt());
        } finally {
            start.countDown();
            executor.shutdownNow();
        }
    }

    @Test
    void concurrentDispensingsCannotOversellTheSameBatch() throws Exception {
        String token = login("pharmacy1");
        MvcResult medicineResponse = mvc.perform(post("/api/pharmacy/medicines")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Concurrent Medicine","form":"tablet","strength":"10mg","unit":"tablet",
                                 "taxRatePct":0,"reorderLevel":0}
                                """))
                .andExpect(status().isCreated())
                .andReturn();
        long medicineId = mapper.readTree(medicineResponse.getResponse().getContentAsString()).path("id").asLong();
        receive(token, medicineId, "CONCURRENT-BATCH", LocalDate.now(ZoneOffset.UTC).plusDays(30), 5, 100);
        String request = mapper.writeValueAsString(Map.of("patientId", patient.getId(), "items",
                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 4))));

        ExecutorService executor = Executors.newFixedThreadPool(2);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        try {
            Future<Integer> first = executor.submit(() -> concurrentDispense(token, request, ready, start));
            Future<Integer> second = executor.submit(() -> concurrentDispense(token, request, ready, start));
            assertTrue(ready.await(10, TimeUnit.SECONDS));
            start.countDown();
            int firstStatus = first.get(30, TimeUnit.SECONDS);
            int secondStatus = second.get(30, TimeUnit.SECONDS);

            assertEquals(1, java.util.stream.Stream.of(firstStatus, secondStatus).filter(status -> status == 201).count());
            assertEquals(1, java.util.stream.Stream.of(firstStatus, secondStatus).filter(status -> status == 409).count());
            int stock = batches.findAllByHospitalIdAndMedicineIdAndDeletedFalseOrderByExpiryDateAsc(HOSPITAL_ONE_ID, medicineId)
                    .stream().mapToInt(MedicineBatch::getQuantityOnHand).sum();
            assertEquals(1, stock);
        } finally {
            start.countDown();
            executor.shutdownNow();
        }
    }

    @Test
    void concurrentPharmacyAdjustmentsCannotDriveBatchBelowZero() throws Exception {
        String token = login("pharmacy1");
        MvcResult medicineResponse = mvc.perform(post("/api/pharmacy/medicines")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Adjustment Race Medicine","form":"tablet","strength":"1mg",
                                 "taxRatePct":0,"reorderLevel":0}
                                """))
                .andExpect(status().isCreated()).andReturn();
        long medicineId = mapper.readTree(medicineResponse.getResponse().getContentAsString()).path("id").asLong();
        receive(token, medicineId, "ADJUST-RACE", LocalDate.now(ZoneOffset.UTC).plusDays(30), 5, 100);
        long batchId = batches.findAllByHospitalIdAndMedicineIdAndDeletedFalseOrderByExpiryDateAsc(
                HOSPITAL_ONE_ID, medicineId).getFirst().getId();
        String request = mapper.writeValueAsString(Map.of("batchId", batchId,
                "adjustmentQuantity", -4, "reason", "Count correction"));

        ExecutorService executor = Executors.newFixedThreadPool(2);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        try {
            Future<Integer> first = executor.submit(() -> concurrentAdjustment(token, request, ready, start));
            Future<Integer> second = executor.submit(() -> concurrentAdjustment(token, request, ready, start));
            assertTrue(ready.await(10, TimeUnit.SECONDS));
            start.countDown();
            int firstStatus = first.get(30, TimeUnit.SECONDS);
            int secondStatus = second.get(30, TimeUnit.SECONDS);
            assertEquals(1, java.util.stream.Stream.of(firstStatus, secondStatus)
                    .filter(status -> status == 201).count());
            assertEquals(1, java.util.stream.Stream.of(firstStatus, secondStatus)
                    .filter(status -> status == 409).count());
        } finally {
            start.countDown();
            executor.shutdownNow();
        }
        mvc.perform(get("/api/pharmacy/batches/{id}", batchId).header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.quantityOnHand").value(1));
        mvc.perform(get("/api/pharmacy/stock/adjustments").header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andExpect(jsonPath("$", hasSize(1)));
    }

    @Test
    void batchesExpiringTodayAreExcludedFromPharmacyAndReportStock() throws Exception {
        String pharmacyToken = login("pharmacy1");
        MvcResult medicineResponse = mvc.perform(post("/api/pharmacy/medicines")
                        .header("Authorization", bearer(pharmacyToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Today Expiry Medicine","form":"tablet","strength":"10mg","unit":"tablet",
                                 "taxRatePct":0,"reorderLevel":1}
                                """))
                .andExpect(status().isCreated())
                .andReturn();
        long medicineId = mapper.readTree(medicineResponse.getResponse().getContentAsString()).path("id").asLong();
        var medicine = medicines.findById(medicineId).orElseThrow();
        batches.save(new MedicineBatch(HOSPITAL_ONE_ID, medicine, "TODAY-EXPIRY", LocalDate.now(ZoneOffset.UTC),
                null, 5, 50, 100, null));

        MvcResult medicineList = mvc.perform(get("/api/pharmacy/medicines")
                        .header("Authorization", bearer(pharmacyToken)))
                .andExpect(status().isOk()).andReturn();
        JsonNode pharmacyMedicine = findById(mapper.readTree(medicineList.getResponse().getContentAsString()),
                medicineId);
        assertEquals(0, pharmacyMedicine.path("stockQty").asInt());

        MvcResult alerts = mvc.perform(get("/api/reports/stock-alerts")
                        .header("Authorization", bearer(login("accounts1"))))
                .andExpect(status().isOk()).andReturn();
        JsonNode stockAlert = findById(mapper.readTree(alerts.getResponse().getContentAsString()), medicineId);
        assertEquals(0, stockAlert.path("stockQty").asInt());
    }

    @Test
    void visitAdmissionAndPrescriptionReferencesAreHospitalAndPatientScoped() throws Exception {
        String doctorToken = login("doctor1");
        String visitUuid = UUID.randomUUID().toString();
        Map<String, Object> visitRequest = Map.of(
                "uuid", visitUuid,
                "patientUuid", patient.getUuid(),
                "visitType", "opd",
                "visitDate", LocalDate.now(ZoneOffset.UTC).toString(),
                "status", "open");
        MvcResult visitResponse = mvc.perform(post("/api/visits")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(visitRequest)))
                .andExpect(status().isCreated()).andReturn();
        long visitId = mapper.readTree(visitResponse.getResponse().getContentAsString()).path("id").asLong();
        mvc.perform(post("/api/visits").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(visitRequest)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.id").value(visitId));

        Map<String, Object> foreignVisit = new java.util.HashMap<>(visitRequest);
        foreignVisit.put("uuid", UUID.randomUUID().toString());
        foreignVisit.put("patientUuid", otherHospitalPatient.getUuid());
        mvc.perform(post("/api/visits").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(foreignVisit)))
                .andExpect(status().isNotFound());

        String admissionUuid = UUID.randomUUID().toString();
        Map<String, Object> admissionRequest = Map.of(
                "uuid", admissionUuid,
                "patientUuid", patient.getUuid(),
                "visitUuid", visitUuid,
                "admitDate", LocalDate.now(ZoneOffset.UTC).toString(),
                "reason", "Observation",
                "status", "admitted");
        MvcResult admissionResponse = mvc.perform(post("/api/admissions")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(admissionRequest)))
                .andExpect(status().isCreated()).andReturn();
        assertEquals(visitId, mapper.readTree(admissionResponse.getResponse().getContentAsString())
                .path("visitId").asLong());

        Map<String, Object> mismatchedAdmission = new java.util.HashMap<>(admissionRequest);
        mismatchedAdmission.put("uuid", UUID.randomUUID().toString());
        mismatchedAdmission.put("patientUuid", otherHospitalPatient.getUuid());
        mvc.perform(post("/api/admissions").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(mismatchedAdmission)))
                .andExpect(status().isNotFound());

        Patient secondPatient = patients.save(newPatient(hospitalOne,
                accounts.findByUsername("doctor1").orElseThrow().getId(), "Another Local Patient"));
        Map<String, Object> wrongPatientVisit = new java.util.HashMap<>(admissionRequest);
        wrongPatientVisit.put("uuid", UUID.randomUUID().toString());
        wrongPatientVisit.put("patientUuid", secondPatient.getUuid());
        mvc.perform(post("/api/admissions").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(wrongPatientVisit)))
                .andExpect(status().isBadRequest());

        String prescriptionUuid = UUID.randomUUID().toString();
        MvcResult prescriptionResponse = mvc.perform(post("/api/prescriptions")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("uuid", prescriptionUuid,
                                "visitUuid", visitUuid, "doctorId", doctor.getId()))))
                .andExpect(status().isCreated()).andReturn();
        assertEquals(patient.getId(), mapper.readTree(prescriptionResponse.getResponse().getContentAsString())
                .path("patientId").asLong());
        long prescriptionId = mapper.readTree(prescriptionResponse.getResponse().getContentAsString())
                .path("id").asLong();

        String pharmacyToken = login("pharmacy1");
        MvcResult medicineResponse = mvc.perform(post("/api/pharmacy/medicines")
                        .header("Authorization", bearer(pharmacyToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Prescription Medicine","form":"tablet","strength":"10mg","unit":"tablet",
                                 "taxRatePct":0,"reorderLevel":0}
                                """))
                .andExpect(status().isCreated()).andReturn();
        long medicineId = mapper.readTree(medicineResponse.getResponse().getContentAsString()).path("id").asLong();
        receive(pharmacyToken, medicineId, "PRESCRIPTION-BATCH",
                LocalDate.now(ZoneOffset.UTC).plusDays(30), 2, 100);
        MvcResult dispensing = mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(pharmacyToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "prescriptionUuid", prescriptionUuid, "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 1))))))
                .andExpect(status().isCreated()).andReturn();
        assertEquals(prescriptionId,
                mapper.readTree(dispensing.getResponse().getContentAsString()).path("prescriptionId").asLong());

        mvc.perform(post("/api/pharmacy/dispensings")
                        .header("Authorization", bearer(pharmacyToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "prescriptionUuid", UUID.randomUUID().toString(), "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 1))))))
                .andExpect(status().isNotFound());

        String otherDoctorToken = login("doctor2");
        String foreignVisitUuid = UUID.randomUUID().toString();
        mvc.perform(post("/api/visits").header("Authorization", bearer(otherDoctorToken))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("uuid", foreignVisitUuid,
                                "patientUuid", otherHospitalPatient.getUuid(), "visitType", "opd",
                                "visitDate", LocalDate.now(ZoneOffset.UTC).toString(), "status", "open"))))
                .andExpect(status().isCreated());
        String foreignPrescriptionUuid = UUID.randomUUID().toString();
        mvc.perform(post("/api/prescriptions").header("Authorization", bearer(otherDoctorToken))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("uuid", foreignPrescriptionUuid,
                                "visitUuid", foreignVisitUuid, "doctorId", otherHospitalDoctor.getId()))))
                .andExpect(status().isCreated());
        mvc.perform(post("/api/pharmacy/dispensings").header("Authorization", bearer(pharmacyToken))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "prescriptionUuid", foreignPrescriptionUuid, "items",
                                java.util.List.of(Map.of("medicineId", medicineId, "quantity", 1))))))
                .andExpect(status().isNotFound());

        MvcResult invoice = mvc.perform(post("/api/billing/invoices")
                        .header("Authorization", bearer(login("accounts1"))).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "patientName", patient.getName(), "invoiceType", "ipd", "discountPaise", 0,
                                "visitUuid", visitUuid, "admissionUuid", admissionUuid,
                                "items", java.util.List.of(Map.of("itemType", "service", "description", "Bed",
                                        "qty", 1, "unitPricePaise", 100, "discountPaise", 0, "taxRatePct", 0))))))
                .andExpect(status().isCreated()).andReturn();
        assertEquals(visitId, mapper.readTree(invoice.getResponse().getContentAsString()).path("visitId").asLong());

        mvc.perform(post("/api/billing/invoices")
                        .header("Authorization", bearer(login("accounts1"))).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "patientName", patient.getName(), "invoiceType", "ipd", "discountPaise", 0,
                                "visitUuid", visitUuid, "admissionUuid", UUID.randomUUID().toString(),
                                "items", java.util.List.of(Map.of("itemType", "service", "description", "Bed",
                                        "qty", 1, "unitPricePaise", 100, "discountPaise", 0, "taxRatePct", 0))))))
                .andExpect(status().isNotFound());
    }

    @Test
    void outstandingReportValueIsCurrentAcrossTheSelectedDateRange() throws Exception {
        String token = login("accounts1");
        MvcResult beforeResponse = mvc.perform(get("/api/reports/summary")
                        .header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andReturn();
        long outstandingBefore = mapper.readTree(beforeResponse.getResponse().getContentAsString())
                .path("currentOutstandingPaise").asLong();

        mvc.perform(post("/api/billing/invoices").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("patientId", patient.getId(),
                                "patientName", patient.getName(), "invoiceType", "opd", "discountPaise", 0,
                                "items", java.util.List.of(Map.of("itemType", "service", "description", "Visit",
                                        "qty", 1, "unitPricePaise", 1000, "discountPaise", 0, "taxRatePct", 0))))))
                .andExpect(status().isCreated());

        MvcResult historicalResponse = mvc.perform(get("/api/reports/summary")
                        .param("from", "2000-01-01").param("to", "2000-01-01")
                        .header("Authorization", bearer(token)))
                .andExpect(status().isOk()).andReturn();
        JsonNode summary = mapper.readTree(historicalResponse.getResponse().getContentAsString());
        assertEquals(0, summary.path("invoiceCount").asInt());
        assertEquals(outstandingBefore + 1000, summary.path("currentOutstandingPaise").asLong());

        MvcResult otherHospitalResponse = mvc.perform(get("/api/reports/summary")
                        .header("Authorization", bearer(login("accounts2"))))
                .andExpect(status().isOk()).andReturn();
        assertEquals(0, mapper.readTree(otherHospitalResponse.getResponse().getContentAsString())
                .path("currentOutstandingPaise").asInt());
    }

    @Test
    void reportDateRangesRejectReversedAndOverlongIntervals() throws Exception {
        String token = login("accounts1");
        mvc.perform(get("/api/reports/revenue").param("from", "2026-06-02").param("to", "2026-06-01")
                        .header("Authorization", bearer(token)))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/reports/summary").param("from", "2025-01-01").param("to", "2026-01-02")
                        .header("Authorization", bearer(token)))
                .andExpect(status().isBadRequest());
    }

    @Test
    void labOrdersRequireOrderedWorkflowAndConfiguredResults() throws Exception {
        String doctorToken = login("doctor1");
        String labToken = login("lab1");
        String visitUuid = UUID.randomUUID().toString();
        MvcResult visitResponse = mvc.perform(post("/api/visits")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("uuid", visitUuid,
                                "patientUuid", patient.getUuid(), "visitType", "opd",
                                "visitDate", LocalDate.now(ZoneOffset.UTC).toString(), "status", "open"))))
                .andExpect(status().isCreated()).andReturn();
        long visitId = mapper.readTree(visitResponse.getResponse().getContentAsString()).path("id").asLong();
        MvcResult testResult = mvc.perform(post("/api/lab/tests")
                        .header("Authorization", bearer(labToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name":"Complete Blood Count","category":"Blood","sampleType":"Blood",
                                 "pricePaise":5000,"turnaroundHours":24,
                                 "parameters":[{"parameterName":"Hemoglobin","unit":"g/dL","rangeLow":12.0,"rangeHigh":17.0}]}
                                """))
                .andExpect(status().isCreated()).andReturn();
        long testId = mapper.readTree(testResult.getResponse().getContentAsString()).path("id").asLong();
        mvc.perform(get("/api/lab/tests/{id}", testId).header("Authorization", bearer(labToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.id").value(testId));

        Map<String, Object> orderRequest = new java.util.HashMap<>(Map.of(
                "patientId", patient.getId(),
                "patientName", patient.getName(),
                "uhid", patient.getUhid(),
                "visitUuid", visitUuid,
                "doctorId", doctor.getId(),
                "testId", testId));

        Map<String, Object> foreignPatient = new java.util.HashMap<>(orderRequest);
        foreignPatient.put("patientId", otherHospitalPatient.getId());
        mvc.perform(post("/api/lab/orders").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(foreignPatient)))
                .andExpect(status().isNotFound());

        Map<String, Object> foreignDoctor = new java.util.HashMap<>(orderRequest);
        foreignDoctor.put("doctorId", otherHospitalDoctor.getId());
        mvc.perform(post("/api/lab/orders").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(foreignDoctor)))
                .andExpect(status().isNotFound());

        Map<String, Object> invalidPriority = new java.util.HashMap<>(orderRequest);
        invalidPriority.put("priority", "immediate");
        mvc.perform(post("/api/lab/orders").header("Authorization", bearer(doctorToken))
                        .contentType(MediaType.APPLICATION_JSON).content(mapper.writeValueAsString(invalidPriority)))
                .andExpect(status().isBadRequest());

        mvc.perform(post("/api/lab/tests")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Unauthorized test\",\"pricePaise\":100,\"turnaroundHours\":1}"))
                .andExpect(status().isForbidden());

        String labOrderUuid = UUID.randomUUID().toString();
        String labOrderPayload = mapper.writeValueAsString(Map.of(
                "uuid", labOrderUuid,
                "patientId", patient.getId(),
                "patientName", patient.getName(), "uhid", patient.getUhid(),
                "visitUuid", visitUuid,
                "doctorId", doctor.getId(), "testId", testId));
        MvcResult orderResult = mvc.perform(post("/api/lab/orders")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(labOrderPayload))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.status").value("pending"))
                .andExpect(jsonPath("$.visitId").value(visitId))
                .andReturn();
        long orderId = mapper.readTree(orderResult.getResponse().getContentAsString()).path("id").asLong();
        // Offline retry with same client UUID returns existing lab order idempotently.
        mvc.perform(post("/api/lab/orders")
                        .header("Authorization", bearer(doctorToken)).contentType(MediaType.APPLICATION_JSON)
                        .content(labOrderPayload))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.id").value(orderId));
        mvc.perform(get("/api/lab/orders").header("Authorization", bearer(doctorToken)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)));
        mvc.perform(get("/api/lab/orders").header("Authorization", bearer(login("doctor2"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(0)));
        mvc.perform(get("/api/lab/orders").header("Authorization", bearer(login("receptionist1"))))
                .andExpect(status().isForbidden());

        mvc.perform(post("/api/lab/orders/{id}/results", orderId)
                        .header("Authorization", bearer(labToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"results":[{"parameterName":"Hemoglobin","value":"14.2","unit":"g/dL",
                                 "referenceRange":"12-17 g/dL","abnormalFlag":"normal"}]}
                                """))
                .andExpect(status().isConflict());
        mvc.perform(post("/api/lab/orders/{id}/collect", orderId)
                        .header("Authorization", bearer(labToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("collected"));
        mvc.perform(post("/api/lab/orders/{id}/start", orderId)
                        .header("Authorization", bearer(labToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("processing"));
        mvc.perform(post("/api/lab/orders/{id}/results", orderId)
                        .header("Authorization", bearer(labToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"results":[{"parameterName":"Hemoglobin","value":"14.2","unit":"g/dL",
                                 "referenceRange":"12-17 g/dL","abnormalFlag":"normal"}]}
                                """))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("resulted"));
        mvc.perform(post("/api/lab/orders/{id}/verify", orderId).header("Authorization", bearer(labToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("verified"));
        mvc.perform(post("/api/lab/orders/{id}/deliver", orderId).header("Authorization", bearer(labToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("delivered"));

        mvc.perform(get("/api/lab/orders/{id}", orderId).header("Authorization", bearer(doctorToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.results", hasSize(1)))
                .andExpect(jsonPath("$.results[0].value").value("14.2"));
        mvc.perform(get("/api/lab/orders/page?page=0&size=1&status=delivered")
                        .header("Authorization", bearer(doctorToken)))
                .andExpect(status().isOk()).andExpect(jsonPath("$.items", hasSize(1)))
                .andExpect(jsonPath("$.totalElements").value(1));
        mvc.perform(get("/api/lab/orders/{id}", orderId)
                        .header("Authorization", bearer(login("doctor2"))))
                .andExpect(status().isNotFound());
        mvc.perform(post("/api/lab/orders/{id}/results", orderId)
                        .header("Authorization", bearer(labToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"results":[{"parameterName":"Hemoglobin","value":"14.2","unit":"g/dL",
                                 "referenceRange":"12-17 g/dL","abnormalFlag":"normal"}]}
                                """))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("delivered"));
        mvc.perform(post("/api/lab/orders/{id}/results", orderId)
                        .header("Authorization", bearer(labToken)).contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"results":[{"parameterName":"Hemoglobin","value":"14.3","unit":"g/dL",
                                 "referenceRange":"12-17 g/dL","abnormalFlag":"normal"}]}
                                """))
                .andExpect(status().isConflict());
    }

    private void receive(String token, long medicineId, String batch, LocalDate expiry, int qty, long mrp)
            throws Exception {
        mvc.perform(post("/api/pharmacy/stock/receive")
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("medicineId", medicineId, "batchNo", batch,
                                "expiryDate", expiry.toString(), "quantity", qty, "purchasePricePaise", mrp / 2,
                                "mrpPaise", mrp))))
                .andExpect(status().isCreated());
    }

    private String login(String username) throws Exception {
        AuthAccount account = accounts.findByUsername(username).orElseThrow();
        MvcResult result = mvc.perform(post("/api/auth/hospital-login").contentType(MediaType.APPLICATION_JSON)
                        .content(mapper.writeValueAsString(Map.of("username", username,
                                "password", "CorrectHorseBattery9!",
                                "hospitalId", account.getHospitalId().toString()))))
                .andExpect(status().isOk()).andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).path("accessToken").asText();
    }

    private static String bearer(String token) { return "Bearer " + token; }

    private StaffMember saveDoctor(long hospitalId, String name, String phone) {
        return staff.save(new StaffMember(hospitalId, name, "Other", null, phone, null, "", "doctor", null,
                "", null, null, "", 0, 0, 7, 30, true));
    }

    private int concurrentDispense(String token, String request, CountDownLatch ready, CountDownLatch start)
            throws Exception {
        ready.countDown();
        if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Concurrent test did not start");
        return mvc.perform(post("/api/pharmacy/dispensings").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andReturn().getResponse().getStatus();
    }

    private MvcResult concurrentDispenseResult(String token, String request, CountDownLatch ready,
                                                CountDownLatch start) throws Exception {
        ready.countDown();
        if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Concurrent test did not start");
        return mvc.perform(post("/api/pharmacy/dispensings").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andReturn();
    }

    private MvcResult concurrentPayment(String token, long invoiceId, String request,
                                        CountDownLatch ready, CountDownLatch start) throws Exception {
        ready.countDown();
        if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Concurrent test did not start");
        return mvc.perform(post("/api/billing/invoices/{id}/payments", invoiceId)
                        .header("Authorization", bearer(token)).contentType(MediaType.APPLICATION_JSON)
                        .content(request))
                .andReturn();
    }

    private int concurrentAdjustment(String token, String request, CountDownLatch ready, CountDownLatch start)
            throws Exception {
        ready.countDown();
        if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException("Concurrent test did not start");
        return mvc.perform(post("/api/pharmacy/stock/adjustments").header("Authorization", bearer(token))
                        .contentType(MediaType.APPLICATION_JSON).content(request))
                .andReturn().getResponse().getStatus();
    }

    private static JsonNode findById(JsonNode rows, long id) {
        for (JsonNode row : rows) {
            if (row.path("id").asLong() == id || row.path("medicineId").asLong() == id) return row;
        }
        throw new AssertionError("Expected record was not found");
    }
}
