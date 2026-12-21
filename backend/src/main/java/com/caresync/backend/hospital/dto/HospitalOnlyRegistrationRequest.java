package com.caresync.backend.hospital.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/** Step 1 public hospital registration payload (no initial admin credentials yet). */
public record HospitalOnlyRegistrationRequest(
        @NotBlank @Size(max = 255) String name,
        @NotBlank @Size(max = 255) String code,
        @NotBlank @Size(max = 255) String type,
        @Size(max = 255) String address,
        @Size(max = 255) String phone,
        @Email @Size(max = 255) String email,
        @Size(max = 255) String taxId,
        @NotBlank @Size(max = 64) String timeZone) {

    public HospitalOnlyRegistrationRequest {
        address = blankToNull(address);
        phone = blankToNull(phone);
        email = blankToNull(email);
        taxId = blankToNull(taxId);
        timeZone = timeZone == null ? null : timeZone.trim();
    }

    private static String blankToNull(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }

    @Override
    public String toString() {
        return "HospitalOnlyRegistrationRequest[details=<redacted>]";
    }
}
