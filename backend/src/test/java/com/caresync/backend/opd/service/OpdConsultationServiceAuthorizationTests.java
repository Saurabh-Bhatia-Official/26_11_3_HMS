package com.caresync.backend.opd.service;

import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.opd.dto.OpdConsultationRequest;
import com.caresync.backend.opd.repository.OpdConsultationRepository;
import com.caresync.backend.opd.repository.OpdVisitRepository;
import com.caresync.backend.security.BearerTokenFilter.AuthPrincipal;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import tools.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.web.server.ResponseStatusException;

import java.time.LocalDate;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verifyNoInteractions;

class OpdConsultationServiceAuthorizationTests {
    @Test
    void directServiceCallRejectsNurseBeforeLoadingOrChangingConsultation() {
        OpdConsultationRepository consultations = mock(OpdConsultationRepository.class);
        OpdVisitRepository visits = mock(OpdVisitRepository.class);
        DoctorProfileRepository doctors = mock(DoctorProfileRepository.class);
        TenantContextHolder tenantHolder = new TenantContextHolder();
        UUID hospitalUuid = UUID.randomUUID();
        tenantHolder.bind(new TenantContext(17L, UUID.randomUUID(), hospitalUuid, 91L, MembershipRole.NURSE));
        OpdConsultationService service = new OpdConsultationService(consultations, visits, tenantHolder,
                new ObjectMapper(), doctors);
        AuthPrincipal nurse = new AuthPrincipal(17L, "nurse", "Nurse", "NURSE", 91L);
        OpdConsultationRequest request = new OpdConsultationRequest("complaint", null, null, "diagnosis",
                "advice", null, LocalDate.now());

        ResponseStatusException exception = assertThrows(ResponseStatusException.class,
                () -> service.put(4L, request, nurse));

        assertEquals(403, exception.getStatusCode().value());
        verifyNoInteractions(consultations, visits, doctors);
    }
}
