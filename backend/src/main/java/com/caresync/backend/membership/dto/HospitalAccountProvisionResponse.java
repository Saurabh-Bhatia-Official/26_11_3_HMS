package com.caresync.backend.membership.dto;

import java.time.Instant;
import java.util.UUID;

import com.caresync.backend.membership.entity.HospitalMembership;

public record HospitalAccountProvisionResponse(
        long accountId,
        String username,
        UUID membershipId,
        String role,
        String status,
        Instant createdAt) {

    public static HospitalAccountProvisionResponse from(HospitalMembership membership) {
        return new HospitalAccountProvisionResponse(
                membership.getAccount().getId(), membership.getAccount().getUsername(),
                membership.getId(), membership.getRole().name(), membership.getStatus().name(),
                membership.getCreatedAt());
    }
}
