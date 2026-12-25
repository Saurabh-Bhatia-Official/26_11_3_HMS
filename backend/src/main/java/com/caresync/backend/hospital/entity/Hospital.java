package com.caresync.backend.hospital.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.Id;
import jakarta.persistence.Index;
import jakarta.persistence.Table;
import jakarta.persistence.UniqueConstraint;
import org.hibernate.annotations.Check;

import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "hospitals",
        uniqueConstraints = {
                @UniqueConstraint(name = "uk_hospital_public_id", columnNames = "hospital_id"),
                @UniqueConstraint(name = "uk_hospital_organization_code", columnNames = {"organization_id", "code"})
        },
        indexes = {
                @Index(name = "ix_hospital_status_name", columnList = "status, name"),
                @Index(name = "ix_hospital_organization_id", columnList = "organization_id")
        })
@Check(name = "ck_hospital_public_id_12_digits", constraints = "hospital_id IS NULL OR hospital_id BETWEEN 100000000000 AND 999999999999")
public class Hospital {
    @Id
    @Column(name = "hospital_uuid", nullable = false, updatable = false)
    private UUID id;

    /** Logical organization owning this branch; tenant isolation remains strictly by hospital_uuid. */
    @Column(name = "organization_id", nullable = false)
    private UUID organizationId;

    /** Separate 12-digit identifier; remains null until central approval. */
    @Column(name = "hospital_id")
    private Long hospitalId;

    @Column(nullable = false, length = 255)
    private String name;

    @Column(nullable = false, length = 255)
    private String code;

    @Column(nullable = false, length = 255)
    private String type;

    @Column(length = 255)
    private String address;

    @Column(length = 255)
    private String phone;

    @Column(length = 255)
    private String email;

    @Column(name = "tax_id", length = 255)
    private String taxId;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 16)
    private HospitalStatus status;

    @Column(name = "created_at", nullable = false, updatable = false)
    private Instant createdAt;

    /** IANA time zone configured by an authorized Hospital administrator; null means not configured. */
    @Column(name = "time_zone", length = 64)
    private String timeZone;

    @Column(length = 100)
    private String city;

    @Column(length = 100)
    private String district;

    @Column(length = 100)
    private String state;

    @Column(length = 32)
    private String pincode;

    @Column(name = "status_reason", length = 500)
    private String statusReason;

    @Column(name = "status_updated_at")
    private Instant statusUpdatedAt;

    @Column(name = "updated_at")
    private Instant updatedAt;

    protected Hospital() {}

    public Hospital(UUID id, String name, String code, String type, String address, String phone,
                    String email, String taxId, Instant createdAt) {
        this(id, id, name, code, type, address, phone, email, taxId, createdAt);
    }

    public Hospital(UUID id, UUID organizationId, String name, String code, String type, String address,
                    String phone, String email, String taxId, Instant createdAt) {
        this.id = id;
        this.organizationId = organizationId;
        this.name = name;
        this.code = code;
        this.type = type;
        this.address = address;
        this.phone = phone;
        this.email = email;
        this.taxId = taxId;
        this.status = HospitalStatus.PENDING;
        this.createdAt = createdAt;
    }

    public UUID getId() { return id; }
    public UUID getOrganizationId() { return organizationId; }
    public Long getHospitalId() { return hospitalId; }
    public String getName() { return name; }
    public String getCode() { return code; }
    public String getType() { return type; }
    public String getAddress() { return address; }
    public String getPhone() { return phone; }
    public String getEmail() { return email; }
    public String getTaxId() { return taxId; }
    public HospitalStatus getStatus() { return status; }
    public Instant getCreatedAt() { return createdAt; }
    public String getTimeZone() { return timeZone; }
    public String getCity() { return city; }
    public String getDistrict() { return district; }
    public String getState() { return state; }
    public String getPincode() { return pincode; }
    public String getStatusReason() { return statusReason; }
    public Instant getStatusUpdatedAt() { return statusUpdatedAt; }
    public Instant getUpdatedAt() { return updatedAt; }

    public void configureTimeZone(String timeZone) { this.timeZone = timeZone; }

    public void updateProfile(String name, String address, String phone, String email) {
        if (name != null) this.name = name;
        if (address != null) this.address = address.isBlank() ? null : address;
        if (phone != null) this.phone = phone.isBlank() ? null : phone;
        if (email != null) this.email = email.isBlank() ? null : email;
        this.updatedAt = Instant.now();
    }

    public void updatePlatformProfile(String name, String type, String address, String city,
                                      String district, String state, String pincode,
                                      String phone, String email, Instant now) {
        if (name != null && !name.isBlank()) this.name = name.trim();
        if (type != null && !type.isBlank()) this.type = type.trim();
        if (address != null) this.address = address.isBlank() ? null : address.trim();
        if (city != null) this.city = city.isBlank() ? null : city.trim();
        if (district != null) this.district = district.isBlank() ? null : district.trim();
        if (state != null) this.state = state.isBlank() ? null : state.trim();
        if (pincode != null) this.pincode = pincode.isBlank() ? null : pincode.trim();
        if (phone != null) this.phone = phone.isBlank() ? null : phone.trim();
        if (email != null) this.email = email.isBlank() ? null : email.trim();
        this.updatedAt = now;
    }

    public void transitionPlatformStatus(HospitalStatus targetStatus, String reason, Instant now) {
        this.status = targetStatus;
        this.statusReason = (reason == null || reason.isBlank()) ? null : reason.trim();
        this.statusUpdatedAt = now;
        this.updatedAt = now;
    }

    /** Assigns the generated 12-digit Hospital ID while keeping the hospital PENDING approval. */
    public void assignPendingHospitalId(long hospitalId) {
        if (status != HospitalStatus.PENDING) {
            throw new IllegalStateException("Hospital ID can only be assigned while pending");
        }
        if (hospitalId < 100_000_000_000L || hospitalId > 999_999_999_999L) {
            throw new IllegalArgumentException("Hospital ID must contain exactly 12 digits");
        }
        this.hospitalId = hospitalId;
    }

    public void approve(long hospitalId) {
        if (status != HospitalStatus.PENDING && status != HospitalStatus.UNDER_REVIEW) {
            throw new IllegalStateException("Only pending hospitals can be approved");
        }
        if (hospitalId < 100_000_000_000L || hospitalId > 999_999_999_999L) {
            throw new IllegalArgumentException("Hospital ID must contain exactly 12 digits");
        }
        this.hospitalId = hospitalId;
        this.status = HospitalStatus.APPROVED;
        Instant now = Instant.now();
        this.statusUpdatedAt = now;
        this.updatedAt = now;
    }

    public void reject() {
        if (status != HospitalStatus.PENDING) throw new IllegalStateException("Only pending hospitals can be rejected");
        this.status = HospitalStatus.REJECTED;
    }

    public void suspend() {
        if (status != HospitalStatus.APPROVED) throw new IllegalStateException("Only approved hospitals can be suspended");
        this.status = HospitalStatus.SUSPENDED;
    }
}
