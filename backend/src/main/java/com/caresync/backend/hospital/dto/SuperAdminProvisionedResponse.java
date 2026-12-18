package com.caresync.backend.hospital.dto;

import java.util.UUID;

/** Response returned after provisioning the sole initial Hospital Super Admin account. */
public record SuperAdminProvisionedResponse(
        UUID registrationId,
        String status,
        String hospitalId,
        String hospitalName,
        String adminUsername) {}
