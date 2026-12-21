package com.caresync.backend.patient.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import java.util.Optional;
import java.util.UUID;

import org.junit.jupiter.api.Test;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.patient.dto.PatientCreateRequest;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.security.BearerTokenFilter.AuthPrincipal;
import com.caresync.backend.security.SecurityAuditEventRepository;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;

class PatientServiceCreateRaceTests {

    @Test
    void duplicateKeyRaceRejectsVipMismatch() {
        assertRaceConflict(true, null);
    }

    @Test
    void duplicateKeyRaceRejectsNotesMismatch() {
        assertRaceConflict(false, "pre-existing notes");
    }

    private void assertRaceConflict(boolean existingVip, String existingNotes) {
        UUID hospitalUuid = UUID.randomUUID();
        UUID patientUuid = UUID.randomUUID();
        TenantContextHolder tenantHolder = mock(TenantContextHolder.class);
        PatientRepository patients = mock(PatientRepository.class);
        PatientCreationTransaction creation = mock(PatientCreationTransaction.class);
        SecurityAuditEventRepository auditEvents = mock(SecurityAuditEventRepository.class);
        Patient existing = mock(Patient.class);
        Hospital hospital = mock(Hospital.class);

        when(tenantHolder.get()).thenReturn(new TenantContext(17L, UUID.randomUUID(), hospitalUuid,
                100000000001L, MembershipRole.ADMIN));
        when(creation.create(hospitalUuid, 17L, request(patientUuid)))
                .thenThrow(new DataIntegrityViolationException("simulated unique-key race"));
        when(patients.findByUuid(patientUuid)).thenReturn(Optional.of(existing));
        when(existing.getHospital()).thenReturn(hospital);
        when(hospital.getId()).thenReturn(hospitalUuid);
        when(existing.getArchivedAt()).thenReturn(null);
        when(existing.getName()).thenReturn("Patient");
        when(existing.isVip()).thenReturn(existingVip);
        when(existing.getNotes()).thenReturn(existingNotes);

        PatientService service = new PatientService(patients, creation, tenantHolder, auditEvents);
        PatientApiException error = assertThrows(PatientApiException.class,
                () -> service.create(request(patientUuid),
                        new AuthPrincipal(17L, "admin", "Admin", "ADMIN", 100000000001L)));

        assertEquals(HttpStatus.CONFLICT, error.getStatus());
        verify(patients).findByUuid(patientUuid);
    }

    private static PatientCreateRequest request(UUID patientUuid) {
        return new PatientCreateRequest(patientUuid, "Patient", null, null, null, null, null,
                null, null, null, null, null, null, null, null, false, null);
    }
}
