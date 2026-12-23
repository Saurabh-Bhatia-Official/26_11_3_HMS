package com.caresync.backend.hospital.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record OrganizationCreateRequest(
        @NotBlank @Size(max = 255) String organizationName) {

    public OrganizationCreateRequest {
        organizationName = organizationName == null ? null : organizationName.trim();
    }
}
