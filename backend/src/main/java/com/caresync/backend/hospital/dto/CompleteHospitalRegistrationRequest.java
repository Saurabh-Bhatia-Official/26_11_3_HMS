package com.caresync.backend.hospital.dto;

import jakarta.validation.Valid;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.util.List;
import java.util.UUID;

/**
 * Single atomic registration payload (BUG-009): collects organization, hospital,
 * Hospital Super Admin, and required starter role accounts before any database
 * record or permanent Hospital ID is created.
 */
public record CompleteHospitalRegistrationRequest(
        UUID organizationId,
        @Size(max = 255) String organizationName,
        @NotBlank @Size(max = 255) String name,
        @NotBlank @Size(max = 255) String code,
        @NotBlank @Size(max = 255) String type,
        @Size(max = 255) String address,
        @Size(max = 255) String phone,
        @Email @Size(max = 255) String email,
        @Size(max = 255) String taxId,
        @NotBlank @Size(max = 64) String timeZone,
        @NotBlank @Pattern(regexp = "[A-Za-z0-9._-]{3,64}") String adminUsername,
        @NotBlank @Size(min = 12, max = 256) String adminPassword,
        @NotBlank @Size(max = 160) String adminFullName,
        @NotEmpty @Size(min = 4, max = 4) List<SuperAdminSetupRequest.@Valid InitialRoleAccount> roleAccounts) {

    public CompleteHospitalRegistrationRequest {
        organizationName = blankToNull(organizationName);
        address = blankToNull(address);
        phone = blankToNull(phone);
        email = blankToNull(email);
        taxId = blankToNull(taxId);
        timeZone = timeZone == null ? null : timeZone.trim();
        roleAccounts = roleAccounts == null ? null : List.copyOf(roleAccounts);
    }

    private static String blankToNull(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }

    @Override
    public String toString() {
        return "CompleteHospitalRegistrationRequest[details=<redacted>, credentials=<redacted>]";
    }
}
