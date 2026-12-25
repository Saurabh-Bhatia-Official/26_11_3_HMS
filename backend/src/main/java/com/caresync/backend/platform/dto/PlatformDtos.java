package com.caresync.backend.platform.dto;

import com.caresync.backend.hospital.dto.PlatformHospitalResponse;
import com.caresync.backend.platform.entity.DeveloperAccessCredential;
import com.caresync.backend.platform.entity.PlatformAuditLog;
import com.caresync.backend.platform.entity.PlatformSettings;
import com.caresync.backend.security.AuthAccount;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

public final class PlatformDtos {
    private PlatformDtos() {}

    public record DeveloperVerifyRequest(
            @NotBlank @Size(max = 64) String username,
            @NotBlank @Pattern(regexp = "[0-9]{6}", message = "Developer PIN must be exactly 6 numeric digits.") String pin) {
        @Override public String toString() { return "DeveloperVerifyRequest[credentials=<redacted>]"; }
    }

    public record DeveloperVerifyResponse(boolean verified, String message) {}

    public record DeveloperAccessStatusResponse(
            boolean configured,
            String username,
            Instant provisionedAt,
            Instant updatedAt,
            int failedAttempts,
            Instant lockedUntil) {
        public static DeveloperAccessStatusResponse from(DeveloperAccessCredential c) {
            return new DeveloperAccessStatusResponse(
                    true, c.getUsername(), c.getProvisionedAt(), c.getUpdatedAt(),
                    c.getFailedAttempts(), c.getLockedUntil());
        }
    }

    public record UpdateDeveloperCredentialsRequest(
            @NotBlank @Pattern(regexp = "[0-9]{6}", message = "Current Developer PIN must be exactly 6 numeric digits.") String currentPin,
            @Size(max = 64) String newUsername,
            @Pattern(regexp = "[0-9]{6}", message = "New Developer PIN must be exactly 6 numeric digits.") String newPin) {
        @Override public String toString() { return "UpdateDeveloperCredentialsRequest[credentials=<redacted>]"; }
    }

    public record DashboardResponse(
            long totalHospitals,
            long activeHospitals,
            long approvedHospitals,
            long pendingRegistrations,
            long underReviewHospitals,
            long suspendedHospitals,
            long rejectedRegistrations,
            long deactivatedHospitals,
            boolean maintenanceMode,
            List<PlatformHospitalResponse> recentHospitals,
            List<AuditLogResponse> recentActivities) {}

    public record UpdateHospitalProfileRequest(
            @Size(max = 255) String name,
            @Size(max = 255) String type,
            @Size(max = 255) String address,
            @Size(max = 100) String city,
            @Size(max = 100) String district,
            @Size(max = 100) String state,
            @Size(max = 32) String pincode,
            @Size(max = 255) String phone,
            @Email @Size(max = 255) String email) {}

    public record UpdateHospitalStatusRequest(
            @NotBlank String status,
            @Size(max = 500) String reason) {}

    public record RejectRegistrationRequest(@Size(max = 500) String reason) {}

    public record SettingsResponse(
            String platformName,
            String platformLogoUrl,
            String supportEmail,
            String supportPhone,
            String globalAnnouncement,
            boolean maintenanceMode,
            Instant updatedAt) {
        public static SettingsResponse from(PlatformSettings s) {
            return new SettingsResponse(
                    s.getPlatformName(), s.getPlatformLogoUrl(), s.getSupportEmail(),
                    s.getSupportPhone(), s.getGlobalAnnouncement(), s.isMaintenanceMode(),
                    s.getUpdatedAt());
        }
    }

    public record UpdateSettingsRequest(
            @NotBlank @Size(max = 160) String platformName,
            @Size(max = 500) String platformLogoUrl,
            @Email @Size(max = 255) String supportEmail,
            @Size(max = 64) String supportPhone,
            @Size(max = 1000) String globalAnnouncement,
            boolean maintenanceMode) {}

    public record PlatformAdminResponse(
            Long id,
            String username,
            String fullName,
            String role,
            boolean active,
            int failedLoginAttempts,
            Instant lockedUntil) {
        public static PlatformAdminResponse from(AuthAccount a) {
            return new PlatformAdminResponse(
                    a.getId(), a.getUsername(), a.getFullName(), a.getRole(),
                    a.isActive(), a.getFailedLoginAttempts(), a.getLockedUntil());
        }
    }

    public record CreatePlatformAdminRequest(
            @NotBlank @Pattern(regexp = "[A-Za-z0-9._-]{3,64}") String username,
            @NotBlank @Size(min = 6, max = 72) String password,
            @NotBlank @Size(max = 160) String fullName) {
        @Override public String toString() { return "CreatePlatformAdminRequest[credentials=<redacted>]"; }
    }

    public record AuditLogResponse(
            UUID id,
            Long actorAccountId,
            String actorUsername,
            String actorRole,
            String action,
            String targetEntity,
            String targetId,
            String previousValue,
            String newValue,
            String reason,
            String result,
            Instant occurredAt) {
        public static AuditLogResponse from(PlatformAuditLog l) {
            return new AuditLogResponse(
                    l.getId(), l.getActorAccountId(), l.getActorUsername(), l.getActorRole(),
                    l.getAction(), l.getTargetEntity(), l.getTargetId(),
                    l.getPreviousValue(), l.getNewValue(), l.getReason(),
                    l.getResult(), l.getOccurredAt());
        }
    }

    public record MonitoringResponse(
            String status,
            String databaseStatus,
            String apiStatus,
            String applicationVersion,
            boolean maintenanceMode,
            Instant serverTime) {}
}
