package com.caresync.backend.hospital.dto;

import com.caresync.backend.hospital.entity.HospitalOrganization;

import java.time.Instant;
import java.util.UUID;

public record OrganizationResponse(
        UUID organizationId,
        String organizationName,
        Instant createdAt,
        Instant updatedAt) {

    public static OrganizationResponse from(HospitalOrganization org) {
        return new OrganizationResponse(
                org.getId(),
                org.getOrganizationName(),
                org.getCreatedAt(),
                org.getUpdatedAt());
    }
}
