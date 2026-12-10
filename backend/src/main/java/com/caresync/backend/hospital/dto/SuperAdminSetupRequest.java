package com.caresync.backend.hospital.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

/** Step 2 initial Hospital Super Admin provisioning request authorized by the one-time setup token. */
public record SuperAdminSetupRequest(
        @NotBlank @Size(max = 128) String setupToken,
        @NotBlank @Pattern(regexp = "[A-Za-z0-9._-]{3,64}") String adminUsername,
        @NotBlank @Size(min = 12, max = 256) String adminPassword,
        @NotBlank @Size(max = 160) String adminFullName) {

    @Override
    public String toString() {
        return "SuperAdminSetupRequest[credentials=<redacted>]";
    }
}
