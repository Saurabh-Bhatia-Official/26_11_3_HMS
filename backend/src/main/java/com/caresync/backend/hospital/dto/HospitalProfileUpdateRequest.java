package com.caresync.backend.hospital.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Size;

/** Partial update for hospital-owned contact profile fields. Null means unchanged. */
public record HospitalProfileUpdateRequest(
        @Size(max = 255) String name,
        @Size(max = 255) String address,
        @Size(max = 255) String phone,
        @Email @Size(max = 255) String email) {

    public HospitalProfileUpdateRequest {
        name = trim(name);
        address = trim(address);
        phone = trim(phone);
        email = trim(email);
    }

    private static String trim(String value) {
        return value == null ? null : value.trim();
    }
}
