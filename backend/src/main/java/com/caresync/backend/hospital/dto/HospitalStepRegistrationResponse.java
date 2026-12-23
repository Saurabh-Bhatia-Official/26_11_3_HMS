package com.caresync.backend.hospital.dto;

import java.time.Instant;
import java.util.UUID;

/** Response returned immediately after Step 1 hospital creation with the generated 12-digit ID and one-time setup token. */
public record HospitalStepRegistrationResponse(
        UUID registrationId,
        String status,
        Instant submittedAt,
        String hospitalId,
        String hospitalName,
        String timeZone,
        String setupToken,
        UUID organizationId,
        String organizationName) {

    public HospitalStepRegistrationResponse(
            UUID registrationId, String status, Instant submittedAt,
            String hospitalId, String hospitalName, String timeZone, String setupToken) {
        this(registrationId, status, submittedAt, hospitalId, hospitalName, timeZone, setupToken, null, null);
    }

    @Override
    public String toString() {
        return "HospitalStepRegistrationResponse[registrationId=" + registrationId
                + ", status=" + status + ", hospitalId=" + hospitalId + ", setupToken=<redacted>]";
    }
}
