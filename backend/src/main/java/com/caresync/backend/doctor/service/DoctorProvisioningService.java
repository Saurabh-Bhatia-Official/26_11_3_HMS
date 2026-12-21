package com.caresync.backend.doctor.service;

import com.caresync.backend.doctor.dto.DoctorProfileCreateRequest;
import com.caresync.backend.doctor.dto.DoctorProfileResponse;
import com.caresync.backend.doctor.dto.DoctorProvisionRequest;
import com.caresync.backend.doctor.dto.DoctorStaffLinkRequest;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.security.BearerTokenFilter;
import com.caresync.backend.staff.dto.StaffDtos;
import com.caresync.backend.staff.service.StaffService;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.UUID;

/** Atomically provisions all records required for a hospital doctor. */
@Service
public class DoctorProvisioningService {
    private final MembershipService memberships;
    private final StaffService staff;
    private final DoctorProfileService doctors;
    private final DoctorSchedulingService scheduling;

    public DoctorProvisioningService(MembershipService memberships, StaffService staff,
                                     DoctorProfileService doctors, DoctorSchedulingService scheduling) {
        this.memberships = memberships;
        this.staff = staff;
        this.doctors = doctors;
        this.scheduling = scheduling;
    }

    @Transactional
    public DoctorProfileResponse provision(DoctorProvisionRequest request, BearerTokenFilter.AuthPrincipal actor) {
        HospitalMembership membership = memberships.provisionAccount(actor.userId(), request.username(),
                request.password(), request.fullName(), MembershipRole.DOCTOR);
        String staffUuid = request.uuid() == null || request.uuid().isBlank()
                ? UUID.randomUUID().toString() : UUID.fromString(request.uuid()).toString();
        StaffDtos.StaffResponse staffRecord = staff.create(new StaffDtos.StaffRequest(
                request.fullName(), "Other", null, request.phone(), request.email(), "", "doctor",
                null, request.qualification(), request.registrationReference(), null, request.specialization(),
                request.consultationFeePaise() == null ? 0L : request.consultationFeePaise(),
                0L, 7, 30, true, staffUuid));
        DoctorProfileResponse profile = doctors.create(new DoctorProfileCreateRequest(
                membership.getId(), null, request.specialization(), request.qualification(),
                request.registrationReference()), actor);
        DoctorProfileResponse linked = doctors.linkStaff(profile.id(), new DoctorStaffLinkRequest(staffRecord.id(),
                "Staff record created together with doctor account provisioning"), actor);
        scheduling.createDefaultWeeklySchedule(linked.id(), actor);
        return linked;
    }
}
