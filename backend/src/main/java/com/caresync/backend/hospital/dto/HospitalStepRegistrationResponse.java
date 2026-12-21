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
        String setupToken) {

    @Override
    public String toString() {
        return "HospitalStepRegistrationResponse[registrationId=" + registrationId
                + ", status=" + status + ", hospitalId=" + hospitalId + ", setupToken=<redacted>]";
    }
}
