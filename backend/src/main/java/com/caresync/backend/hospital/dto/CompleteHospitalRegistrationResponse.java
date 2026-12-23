package com.caresync.backend.hospital.dto;

import java.time.Instant;
import java.util.UUID;

public record CompleteHospitalRegistrationResponse(
        UUID registrationId,
        String status,
        Instant submittedAt,
        UUID hospitalUuid,
        String hospitalId,
        String hospitalName,
        String timeZone,
        UUID organizationId,
        String organizationName,
        String adminUsername) {}
