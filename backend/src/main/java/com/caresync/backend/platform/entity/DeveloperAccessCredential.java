package com.caresync.backend.platform.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

import java.time.Instant;

/**
 * Single-row deployment-provisioned developer access verification credential.
 * PIN is stored strictly as a BCrypt hash; never expose plaintext or hash via API.
 */
@Entity
@Table(name = "developer_access_credentials")
public class DeveloperAccessCredential {
    public static final short SINGLETON_ID = 1;

    @Id
    private short id = SINGLETON_ID;

    @Column(nullable = false, length = 64)
    private String username;

    @Column(name = "pin_hash", nullable = false, length = 100)
    private String pinHash;

    @Column(name = "provisioned_at", nullable = false, updatable = false)
    private Instant provisionedAt;

    @Column(name = "updated_at", nullable = false)
    private Instant updatedAt;

    @Column(name = "failed_attempts", nullable = false)
    private int failedAttempts;

    @Column(name = "locked_until")
    private Instant lockedUntil;

    protected DeveloperAccessCredential() {}

    public DeveloperAccessCredential(String username, String pinHash, Instant now) {
        this.id = SINGLETON_ID;
        this.username = username.trim().toLowerCase();
        this.pinHash = pinHash;
        this.provisionedAt = now;
        this.updatedAt = now;
        this.failedAttempts = 0;
    }

    public short getId() { return id; }
    public String getUsername() { return username; }
    public String getPinHash() { return pinHash; }
    public Instant getProvisionedAt() { return provisionedAt; }
    public Instant getUpdatedAt() { return updatedAt; }
    public int getFailedAttempts() { return failedAttempts; }
    public Instant getLockedUntil() { return lockedUntil; }

    public void resetExpiredLockout(Instant now) {
        if (lockedUntil != null && !lockedUntil.isAfter(now)) {
            failedAttempts = 0;
            lockedUntil = null;
        }
    }

    public void recordFailure(Instant now) {
        failedAttempts++;
        if (failedAttempts >= 5) {
            lockedUntil = now.plusSeconds(900);
        }
    }

    public void recordSuccess() {
        failedAttempts = 0;
        lockedUntil = null;
    }

    public void updateCredentials(String newUsername, String newPinHash, Instant now) {
        if (newUsername != null && !newUsername.isBlank()) {
            this.username = newUsername.trim().toLowerCase();
        }
        if (newPinHash != null && !newPinHash.isBlank()) {
            this.pinHash = newPinHash;
        }
        this.updatedAt = now;
        this.failedAttempts = 0;
        this.lockedUntil = null;
    }
}
