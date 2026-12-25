package com.caresync.backend.platform.controller;

import com.caresync.backend.common.dto.PaginationResponse;
import com.caresync.backend.hospital.dto.PlatformHospitalResponse;
import com.caresync.backend.platform.dto.PlatformDtos;
import com.caresync.backend.platform.service.PlatformAdminService;
import com.caresync.backend.security.BearerTokenFilter;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.UUID;

@RestController
@Validated
@RequestMapping("/api/v1")
public class PlatformAdminController {
    private final PlatformAdminService platform;

    public PlatformAdminController(PlatformAdminService platform) {
        this.platform = platform;
    }

    /** Public Stage 1 gate: verifies deployment developer PIN without authenticating a user. */
    @PostMapping("/platform-access/verify")
    public PlatformDtos.DeveloperVerifyResponse verifyDeveloperAccess(
            @Valid @RequestBody PlatformDtos.DeveloperVerifyRequest request) {
        return platform.verifyDeveloperAccess(request);
    }

    @GetMapping("/platform/dashboard")
    public PlatformDtos.DashboardResponse dashboard(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.dashboard(principal);
    }

    @GetMapping("/platform/hospitals/search")
    public PaginationResponse<PlatformHospitalResponse> searchHospitals(
            @RequestParam(required = false) String query,
            @RequestParam(required = false) String status,
            @RequestParam(defaultValue = "0") @Min(0) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.searchHospitals(query, status, page, size, principal);
    }

    @PatchMapping("/platform/hospitals/{hospitalUuid}")
    public PlatformHospitalResponse updateHospitalProfile(
            @PathVariable UUID hospitalUuid,
            @Valid @RequestBody PlatformDtos.UpdateHospitalProfileRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.updateHospitalProfile(hospitalUuid, request, principal);
    }

    @PostMapping("/platform/hospitals/{hospitalUuid}/status")
    public PlatformHospitalResponse updateHospitalStatus(
            @PathVariable UUID hospitalUuid,
            @Valid @RequestBody PlatformDtos.UpdateHospitalStatusRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.updateHospitalStatus(hospitalUuid, request, principal);
    }

    @GetMapping("/platform/settings")
    public PlatformDtos.SettingsResponse settings(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.getSettings(principal);
    }

    @PutMapping("/platform/settings")
    public PlatformDtos.SettingsResponse updateSettings(
            @Valid @RequestBody PlatformDtos.UpdateSettingsRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.updateSettings(request, principal);
    }

    @GetMapping("/platform/admins")
    public List<PlatformDtos.PlatformAdminResponse> admins(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.listPlatformAdmins(principal);
    }

    @PostMapping("/platform/admins")
    @ResponseStatus(HttpStatus.CREATED)
    public PlatformDtos.PlatformAdminResponse createAdmin(
            @Valid @RequestBody PlatformDtos.CreatePlatformAdminRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.createPlatformAdmin(request, principal);
    }

    @PostMapping("/platform/admins/{accountId}/deactivate")
    public PlatformDtos.PlatformAdminResponse deactivateAdmin(
            @PathVariable Long accountId,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.deactivatePlatformAdmin(accountId, principal);
    }

    @PostMapping("/platform/admins/{accountId}/revoke-sessions")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void revokeSessions(
            @PathVariable Long accountId,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        platform.revokePlatformAdminSessions(accountId, principal);
    }

    @GetMapping("/platform/audit-logs")
    public PaginationResponse<PlatformDtos.AuditLogResponse> auditLogs(
            @RequestParam(required = false) String query,
            @RequestParam(required = false) String action,
            @RequestParam(required = false) String result,
            @RequestParam(defaultValue = "0") @Min(0) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.auditLogs(query, action, result, page, size, principal);
    }

    @GetMapping("/platform/monitoring")
    public PlatformDtos.MonitoringResponse monitoring(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.monitoring(principal);
    }

    @GetMapping("/platform/developer-access/status")
    public PlatformDtos.DeveloperAccessStatusResponse developerAccessStatus(
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.getDeveloperAccessStatus(principal);
    }

    @PutMapping("/platform/developer-access/credentials")
    public PlatformDtos.DeveloperAccessStatusResponse updateDeveloperCredentials(
            @Valid @RequestBody PlatformDtos.UpdateDeveloperCredentialsRequest request,
            @AuthenticationPrincipal BearerTokenFilter.AuthPrincipal principal) {
        return platform.updateDeveloperCredentials(request, principal);
    }
}
