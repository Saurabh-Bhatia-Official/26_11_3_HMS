package com.caresync.backend.hospital.dto;

import com.caresync.backend.hospital.entity.Hospital;

import java.time.Instant;
import java.util.UUID;

/** Platform operations view. Excludes tax identifiers and authentication data. */
public record PlatformHospitalResponse(
        UUID hospitalUuid,
        UUID organizationId,
        String hospitalId,
        String name,
        String code,
        String type,
        String status,
        String address,
        String city,
        String district,
        String state,
        String pincode,
        String phone,
        String email,
        String timeZone,
        String statusReason,
        Instant statusUpdatedAt,
        Instant createdAt,
        Instant updatedAt) {

    public static PlatformHospitalResponse from(Hospital hospital) {
        return new PlatformHospitalResponse(
                hospital.getId(),
                hospital.getOrganizationId(),
                hospital.getHospitalId() == null ? null : hospital.getHospitalId().toString(),
                hospital.getName(),
                hospital.getCode(),
                hospital.getType(),
                hospital.getStatus().name(),
                hospital.getAddress(),
                hospital.getCity(),
                hospital.getDistrict(),
                hospital.getState(),
                hospital.getPincode(),
                hospital.getPhone(),
                hospital.getEmail(),
                hospital.getTimeZone(),
                hospital.getStatusReason(),
                hospital.getStatusUpdatedAt(),
                hospital.getCreatedAt(),
                hospital.getUpdatedAt());
    }
}
