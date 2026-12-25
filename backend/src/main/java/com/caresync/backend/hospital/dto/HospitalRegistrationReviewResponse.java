package com.caresync.backend.hospital.dto;

import java.time.Instant;
import java.util.UUID;

public record HospitalRegistrationReviewResponse(
        UUID registrationId,
        String status,
        String hospitalId,
        String name,
        String code,
        String type,
        UUID organizationId,
        String organizationName,
        String address,
        String city,
        String state,
        String phone,
        String email,
        String taxId,
        String firstAdminUsername,
        String firstAdminFullName,
        String rejectionReason,
        Instant submittedAt,
        Instant reviewedAt,
        Long reviewedByAccountId) {}
