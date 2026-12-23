package com.caresync.backend.hospital.dto;

import java.time.Instant;
import java.util.UUID;

public record HospitalRegistrationSubmitted(
        UUID registrationId,
        String status,
        Instant submittedAt,
        String hospitalId,
        String hospitalName,
        String adminUsername,
        UUID organizationId,
        String organizationName) {

    public HospitalRegistrationSubmitted(
            UUID registrationId, String status, Instant submittedAt,
            String hospitalId, String hospitalName, String adminUsername) {
        this(registrationId, status, submittedAt, hospitalId, hospitalName, adminUsername, null, null);
    }
}
