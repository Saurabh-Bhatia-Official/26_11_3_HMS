package com.caresync.backend.hospital.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Index;
import jakarta.persistence.Table;

import java.time.Instant;
import java.util.UUID;

/**
 * Logical grouping for multi-branch hospital organizations.
 * Does NOT replace {@link Hospital#getId()} (hospital_uuid) as the tenant-isolation key.
 */
@Entity
@Table(name = "hospital_organizations",
        indexes = @Index(name = "ix_hospital_organization_name", columnList = "organization_name"))
public class HospitalOrganization {
    @Id
    @Column(name = "organization_id", nullable = false, updatable = false)
    private UUID id;

    @Column(name = "organization_name", nullable = false, length = 255)
    private String organizationName;

    @Column(name = "created_at", nullable = false, updatable = false)
    private Instant createdAt;

    @Column(name = "updated_at", nullable = false)
    private Instant updatedAt;

    protected HospitalOrganization() {}

    public HospitalOrganization(UUID id, String organizationName, Instant createdAt, Instant updatedAt) {
        this.id = id;
        this.organizationName = organizationName;
        this.createdAt = createdAt;
        this.updatedAt = updatedAt;
    }

    public UUID getId() { return id; }
    public String getOrganizationName() { return organizationName; }
    public Instant getCreatedAt() { return createdAt; }
    public Instant getUpdatedAt() { return updatedAt; }

    public void rename(String organizationName, Instant updatedAt) {
        this.organizationName = organizationName;
        this.updatedAt = updatedAt;
    }
}
