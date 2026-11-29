package com.caresync.backend.doctor.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;

public record DoctorStaffLinkRequest(
        @NotNull @Positive Long staffId,
        @NotBlank @Size(max = 2000) String reason) {
    public DoctorStaffLinkRequest {
        reason = reason == null ? null : reason.trim();
    }
}
