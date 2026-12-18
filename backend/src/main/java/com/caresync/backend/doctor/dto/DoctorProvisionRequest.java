package com.caresync.backend.doctor.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

/** Creates the doctor login, hospital membership, staff record and doctor profile as one transaction. */
public record DoctorProvisionRequest(
        @NotBlank @Size(max = 64) String username,
        @NotBlank @Size(min = 8, max = 72) String password,
        @NotBlank @Size(max = 160) String fullName,
        @NotBlank @Pattern(regexp = "[0-9]{10}") String phone,
        @Email @Size(max = 254) String email,
        @NotBlank @Size(max = 160) String qualification,
        @Size(max = 64) String registrationReference,
        @NotBlank @Size(max = 160) String specialization,
        @Pattern(regexp = "(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$") String uuid,
        Long consultationFeePaise) {
    public DoctorProvisionRequest {
        username = username == null ? null : username.trim().toLowerCase(java.util.Locale.ROOT);
        fullName = fullName == null ? null : fullName.trim();
        email = email == null || email.isBlank() ? null : email.trim();
        qualification = qualification == null ? null : qualification.trim();
        specialization = specialization == null ? null : specialization.trim();
        registrationReference = registrationReference == null || registrationReference.isBlank() ? null : registrationReference.trim();
    }
}
