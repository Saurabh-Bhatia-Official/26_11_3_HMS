package com.caresync.backend.opd.service;

import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.ObjectMapper;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.opd.dto.OpdConsultationRequest;
import com.caresync.backend.opd.dto.OpdConsultationResponse;
import com.caresync.backend.opd.entity.OpdConsultation;
import com.caresync.backend.opd.repository.OpdConsultationRepository;
import com.caresync.backend.opd.repository.OpdVisitRepository;
import com.caresync.backend.security.BearerTokenFilter.AuthPrincipal;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import java.util.List;
import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
public class OpdConsultationService {
    private final OpdConsultationRepository consultations;
    private final OpdVisitRepository visits;
    private final TenantContextHolder tenantHolder;
    private final ObjectMapper mapper;
    private final DoctorProfileRepository doctors;
    public OpdConsultationService(OpdConsultationRepository consultations, OpdVisitRepository visits,
            TenantContextHolder tenantHolder, ObjectMapper mapper, DoctorProfileRepository doctors) {
        this.consultations=consultations; this.visits=visits; this.tenantHolder=tenantHolder;
        this.mapper=mapper; this.doctors=doctors;
    }
    @Transactional
    public OpdConsultationResponse put(Long visitId, OpdConsultationRequest request, AuthPrincipal actor) {
        TenantContext t=authorize(actor, true);
        var visit=visits.findByIdAndHospitalUuid(visitId,t.hospitalUuid())
                .orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"OPD visit not found"));
        checkDoctorAssignment(visit.getDoctorUuid(),t,actor);
        try {
            String meds=mapper.writeValueAsString(request.medications()==null?List.of():request.medications());
            if(meds.length()>20000) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Medication list is too large");
            OpdConsultation c=consultations.findByVisitIdAndHospitalUuid(visitId,t.hospitalUuid())
                    .orElseGet(()->new OpdConsultation(visitId,t.hospitalUuid(),actor.userId()));
            c.update(request.complaint(),request.history(),request.examination(),request.diagnosis(),
                    request.advice(),meds,request.followUpDate(),actor.userId());
            return response(consultations.saveAndFlush(c));
        } catch (ResponseStatusException e) { throw e; }
        catch(Exception e){throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Invalid consultation data");}
    }
    @Transactional
    public OpdConsultationResponse putByUuid(java.util.UUID visitUuid, OpdConsultationRequest request, AuthPrincipal actor) {
        TenantContext t=authorize(actor,true);
        var visit=visits.findByUuidAndHospitalUuid(visitUuid,t.hospitalUuid())
                .orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"OPD visit not found"));
        checkDoctorAssignment(visit.getDoctorUuid(),t,actor);
        return put(visit.getId(),request,actor);
    }
    @Transactional(readOnly=true)
    public OpdConsultationResponse get(Long visitId, AuthPrincipal actor) {
        TenantContext t=authorize(actor,false);
        var visit=visits.findByIdAndHospitalUuid(visitId,t.hospitalUuid())
                .orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"OPD visit not found"));
        checkDoctorAssignment(visit.getDoctorUuid(),t,actor);
        return consultations.findByVisitIdAndHospitalUuid(visitId,t.hospitalUuid()).map(this::response)
                .orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"Consultation not found"));
    }
    @Transactional(readOnly=true)
    public OpdConsultationResponse getByUuid(java.util.UUID visitUuid, AuthPrincipal actor) {
        TenantContext t=authorize(actor,false);
        var visit=visits.findByUuidAndHospitalUuid(visitUuid,t.hospitalUuid())
                .orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"OPD visit not found"));
        checkDoctorAssignment(visit.getDoctorUuid(),t,actor);
        return consultations.findByVisitIdAndHospitalUuid(visit.getId(),t.hospitalUuid()).map(this::response)
                .orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"Consultation not found"));
    }
    private TenantContext authorize(AuthPrincipal actor, boolean write) {
        TenantContext t=tenantHolder.get();
        if(actor==null||t==null||!t.matches(actor.userId(),actor.hospitalId(),actor.role()))
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Active hospital membership required");
        MembershipRole r=t.membershipRole();
        if(write&&r!=MembershipRole.DOCTOR)
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Only a doctor may author an OPD consultation");
        if(r!=MembershipRole.HOSPITAL_SUPER_ADMIN&&r!=MembershipRole.HOSPITAL_ADMIN&&r!=MembershipRole.ADMIN
                &&r!=MembershipRole.DOCTOR&&r!=MembershipRole.NURSE)
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Role cannot access consultations");
        return t;
    }
    private OpdConsultationResponse response(OpdConsultation c) {
        try { List<Map<String,String>> meds=mapper.readValue(c.getMedicationsJson(),new TypeReference<>(){});
            return new OpdConsultationResponse(c.getUuid(),c.getVisitId(),c.getComplaint(),c.getHistory(),
                    c.getExamination(),c.getDiagnosis(),c.getAdvice(),meds,c.getFollowUpDate(),c.getCreatedAt(),c.getUpdatedAt());
        } catch(Exception e){throw new IllegalStateException("Stored consultation medication data is invalid",e);}
    }
    private void checkDoctorAssignment(java.util.UUID doctorUuid,TenantContext tenant,AuthPrincipal actor) {
        if(tenant.membershipRole()!=MembershipRole.DOCTOR)return;
        boolean assigned=doctorUuid!=null&&doctors.findByIdAndHospital_Id(doctorUuid,tenant.hospitalUuid())
                .map(d->d.getMembership().getId().equals(tenant.membershipId())
                        && d.getMembership().getAccount().getId()==actor.userId()
                        && d.isActive()).orElse(false);
        if(!assigned)throw new ResponseStatusException(HttpStatus.FORBIDDEN,"You are not assigned to this OPD visit");
    }
}
