package com.caresync.backend.hospital.controller;

import com.caresync.backend.hospital.dto.CompleteHospitalRegistrationRequest;
import com.caresync.backend.hospital.dto.CompleteHospitalRegistrationResponse;
import com.caresync.backend.hospital.dto.HospitalApprovalResponse;
import com.caresync.backend.hospital.dto.HospitalLoginOption;
import com.caresync.backend.hospital.dto.HospitalOnlyRegistrationRequest;
import com.caresync.backend.hospital.dto.HospitalRegistrationRequest;
import com.caresync.backend.hospital.dto.HospitalRegistrationReviewResponse;
import com.caresync.backend.hospital.dto.HospitalRegistrationSubmitted;
import com.caresync.backend.hospital.dto.HospitalStepRegistrationResponse;
import com.caresync.backend.hospital.dto.HospitalProfileResponse;
import com.caresync.backend.hospital.dto.HospitalProfileUpdateRequest;
import com.caresync.backend.hospital.dto.HospitalTimeZoneRequest;
import com.caresync.backend.hospital.dto.OrganizationCreateRequest;
import com.caresync.backend.hospital.dto.OrganizationResponse;
import com.caresync.backend.hospital.dto.PlatformHospitalResponse;
import com.caresync.backend.hospital.dto.SuperAdminProvisionedResponse;
import com.caresync.backend.hospital.dto.SuperAdminSetupRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import com.caresync.backend.hospital.service.HospitalManagementService;
import com.caresync.backend.security.BearerTokenFilter;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.RequestParam;

import java.util.List;
import java.util.UUID;

@RestController
@Validated
@RequestMapping("/api/v1")
public class HospitalController {
    private static final Object[] ORG_REGISTRATION_LOCKS = new Object[64];
    static {
        for (int i = 0; i < ORG_REGISTRATION_LOCKS.length; i++) {
            ORG_REGISTRATION_LOCKS[i] = new Object();
        }
    }

    private final HospitalManagementService hospitals;

    public HospitalController(HospitalManagementService hospitals) {
        this.hospitals = hospitals;
    }

    @PostMapping("/organizations")
    @ResponseStatus(HttpStatus.CREATED)
    public OrganizationResponse createOrganization(
            @Valid @RequestBody OrganizationCreateRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        synchronized (orgLockFor(request.organizationName())) {
            return hospitals.createOrganization(request, principal);
        }
    }

    @GetMapping("/organizations")
    public List<OrganizationResponse> organizations() {
        return hospitals.listOrganizations();
    }

    @GetMapping("/organizations/{organizationId}")
    public OrganizationResponse organization(@PathVariable UUID organizationId) {
        return hospitals.getOrganization(organizationId);
    }

    @PostMapping("/hospital-registrations")
    @ResponseStatus(HttpStatus.ACCEPTED)
    public HospitalRegistrationSubmitted register(@Valid @RequestBody HospitalRegistrationRequest request) {
        if (request.organizationId() == null) {
            String key = request.organizationName() != null ? request.organizationName() : request.name();
            synchronized (orgLockFor(key)) {
                return hospitals.submit(request);
            }
        }
        return hospitals.submit(request);
    }

    @PostMapping("/hospital-registrations/complete")
    @ResponseStatus(HttpStatus.CREATED)
    public CompleteHospitalRegistrationResponse registerComplete(
            @Valid @RequestBody CompleteHospitalRegistrationRequest request) {
        if (request.organizationId() == null) {
            String key = request.organizationName() != null ? request.organizationName() : request.name();
            synchronized (orgLockFor(key)) {
                return hospitals.registerComplete(request);
            }
        }
        return hospitals.registerComplete(request);
    }

    @PostMapping("/hospital-registrations/hospital")
    @ResponseStatus(HttpStatus.CREATED)
    public HospitalStepRegistrationResponse registerHospitalOnly(
            @Valid @RequestBody HospitalOnlyRegistrationRequest request) {
        if (request.organizationId() == null) {
            String key = request.organizationName() != null ? request.organizationName() : request.name();
            synchronized (orgLockFor(key)) {
                return hospitals.submitHospitalOnly(request);
            }
        }
        return hospitals.submitHospitalOnly(request);
    }

    private static Object orgLockFor(String rawName) {
        String normalized = rawName == null ? "" : rawName.trim().toUpperCase(java.util.Locale.ROOT);
        return ORG_REGISTRATION_LOCKS[Math.floorMod(normalized.hashCode(), ORG_REGISTRATION_LOCKS.length)];
    }

    @PostMapping("/hospital-registrations/{hospitalId}/super-admin")
    @ResponseStatus(HttpStatus.CREATED)
    public SuperAdminProvisionedResponse createInitialSuperAdmin(
            @PathVariable String hospitalId,
            @Valid @RequestBody SuperAdminSetupRequest request) {
        return hospitals.provisionInitialSuperAdmin(hospitalId, request);
    }

    @GetMapping("/platform/hospital-registrations")
    public List<HospitalRegistrationReviewResponse> pendingRegistrations(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.pendingRegistrations(principal);
    }

    @PostMapping("/platform/hospital-registrations/{registrationId}/approve")
    public HospitalApprovalResponse approve(@PathVariable UUID registrationId,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.approve(registrationId, principal);
    }

    public record RejectRegistrationRequest(String reason) {}

    @PostMapping("/platform/hospital-registrations/{registrationId}/reject")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void reject(@PathVariable UUID registrationId,
            @RequestBody(required = false) RejectRegistrationRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        hospitals.reject(registrationId, request == null ? null : request.reason(), principal);
    }

    @GetMapping("/platform/hospitals")
    public PaginationResponse<PlatformHospitalResponse> platformHospitals(
            @RequestParam(required = false) String status,
            @RequestParam(defaultValue = "0") @Min(0) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.platformHospitals(status, page, size, principal);
    }

    @GetMapping("/platform/hospitals/{hospitalUuid}")
    public PlatformHospitalResponse platformHospital(
            @PathVariable UUID hospitalUuid,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.platformHospital(hospitalUuid, principal);
    }

    @GetMapping("/hospitals")
    public List<HospitalLoginOption> approvedHospitals() {
        return hospitals.approvedHospitals();
    }

    @GetMapping("/hospitals/me")
    public HospitalProfileResponse currentHospital(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.currentHospital(principal);
    }

    @PatchMapping("/hospitals/me")
    public HospitalProfileResponse updateCurrentHospital(
            @Valid @RequestBody HospitalProfileUpdateRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.updateCurrentHospitalProfile(request, principal);
    }

    @PatchMapping("/hospitals/me/time-zone")
    public HospitalProfileResponse configureTimeZone(@Valid @RequestBody HospitalTimeZoneRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return hospitals.configureCurrentHospitalTimeZone(request, principal);
    }

    @GetMapping("/hospitals/lookup/{hospitalId}")
    public HospitalLoginOption lookup(@PathVariable String hospitalId) {
        if (hospitalId == null || !hospitalId.matches("[0-9]{12}")) {
            throw new com.caresync.backend.hospital.service.HospitalApiException(HttpStatus.NOT_FOUND, "Hospital not found");
        }
        return hospitals.findApprovedHospital(Long.parseLong(hospitalId));
    }
}
