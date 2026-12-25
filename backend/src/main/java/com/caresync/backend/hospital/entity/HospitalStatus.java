package com.caresync.backend.hospital.entity;

/** Lifecycle states for hospital registration and platform administration. */
public enum HospitalStatus {
    PENDING,
    UNDER_REVIEW,
    APPROVED,
    ACTIVE,
    REJECTED,
    SUSPENDED,
    DEACTIVATED;

    /** Statuses permitted for hospital login, token refresh, and operational API access. */
    public boolean isOperational() {
        return this == APPROVED || this == ACTIVE;
    }
}
