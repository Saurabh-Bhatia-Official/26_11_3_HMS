package com.caresync.backend.hospital.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.FetchType;
import jakarta.persistence.Id;
import jakarta.persistence.Index;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.OneToOne;
import jakarta.persistence.Table;

import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "hospital_registrations",
        uniqueConstraints = @jakarta.persistence.UniqueConstraint(
                name = "uk_hospital_registration_pending_admin_username", columnNames = "admin_username_reservation"),
        indexes = @Index(name = "ix_hospital_registration_status_date", columnList = "status, submitted_at"))
public class HospitalRegistration {
    @Id
    @Column(name = "registration_uuid", nullable = false, updatable = false)
    private UUID id;

    @OneToOne(fetch = FetchType.LAZY, optional = false)
    @JoinColumn(name = "hospital_uuid", nullable = false, unique = true)
    private Hospital hospital;

    @Column(name = "admin_username", nullable = false, length = 64)
    private String adminUsername;

    /** Unique while pending; released at decision so rejected applications can be resubmitted. */
    @Column(name = "admin_username_reservation", length = 64)
    private String adminUsernameReservation;

    @Column(name = "admin_full_name", nullable = false, length = 160)
    private String adminFullName;

    /** BCrypt hash only; never store the submitted password. Cleared after review. */
    @Column(name = "admin_password_hash", length = 100)
    private String adminPasswordHash;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 16)
    private HospitalStatus status;

    @Column(name = "submitted_at", nullable = false, updatable = false)
    private Instant submittedAt;

    @Column(name = "reviewed_at")
    private Instant reviewedAt;

    @Column(name = "reviewed_by_account_id")
    private Long reviewedByAccountId;

    /** SHA-256 hash of one-time setup token for two-step initial Super Admin creation. */
    @Column(name = "setup_token_hash", length = 64)
    private String setupTokenHash;

    /** BCrypt-hashed starter role accounts awaiting Platform Super Admin approval; cleared after review. */
    @Column(name = "pending_role_accounts_json", length = 4000)
    private String pendingRoleAccountsJson;

    /** Mandatory reason recorded when Platform Super Admin rejects the registration. */
    @Column(name = "rejection_reason", length = 500)
    private String rejectionReason;

    protected HospitalRegistration() {}

    public HospitalRegistration(UUID id, Hospital hospital, String adminUsername, String adminFullName,
                                String adminPasswordHash, Instant submittedAt) {
        this.id = id;
        this.hospital = hospital;
        this.adminUsername = adminUsername;
        this.adminUsernameReservation = adminUsername;
        this.adminFullName = adminFullName;
        this.adminPasswordHash = adminPasswordHash;
        this.status = HospitalStatus.PENDING;
        this.submittedAt = submittedAt;
    }

    public UUID getId() { return id; }
    public Hospital getHospital() { return hospital; }
    public String getAdminUsername() { return adminUsername; }
    public String getAdminFullName() { return adminFullName; }
    public String getAdminPasswordHash() { return adminPasswordHash; }
    public HospitalStatus getStatus() { return status; }
    public Instant getSubmittedAt() { return submittedAt; }
    public Instant getReviewedAt() { return reviewedAt; }
    public Long getReviewedByAccountId() { return reviewedByAccountId; }
    public String getSetupTokenHash() { return setupTokenHash; }
    public String getPendingRoleAccountsJson() { return pendingRoleAccountsJson; }
    public String getRejectionReason() { return rejectionReason; }

    public void setPendingRoleAccountsJson(String pendingRoleAccountsJson) {
        this.pendingRoleAccountsJson = pendingRoleAccountsJson;
    }

    /** Creates a Step 1 registration awaiting initial Super Admin provisioning via one-time setup token. */
    public static HospitalRegistration awaitingInitialSuperAdmin(UUID id, Hospital hospital,
                                                                   String setupTokenHash, Instant submittedAt) {
        HospitalRegistration registration = new HospitalRegistration();
        registration.id = id;
        registration.hospital = hospital;
        registration.adminUsername = "__pending__:" + id.toString().substring(0, 8);
        registration.adminUsernameReservation = null;
        registration.adminFullName = "Pending Super Admin";
        registration.adminPasswordHash = null;
        registration.setupTokenHash = setupTokenHash;
        registration.status = HospitalStatus.PENDING;
        registration.submittedAt = submittedAt;
        return registration;
    }

    /** Records Step 2 two-step credentials while keeping the registration PENDING Platform Super Admin approval. */
    public void recordPendingInitialSuperAdminSetup(String adminUsername, String adminFullName,
                                                      String adminPasswordHash, String pendingRoleAccountsJson) {
        if (status != HospitalStatus.PENDING || setupTokenHash == null) {
            throw new IllegalStateException("Hospital registration is not awaiting initial Super Admin setup");
        }
        this.adminUsername = adminUsername;
        this.adminUsernameReservation = adminUsername;
        this.adminFullName = adminFullName;
        this.adminPasswordHash = adminPasswordHash;
        this.pendingRoleAccountsJson = pendingRoleAccountsJson;
        this.setupTokenHash = null;
        this.status = HospitalStatus.PENDING;
    }

    /** Completes Step 2 two-step provisioning once the sole initial Hospital Super Admin is created. */
    public void completeInitialSuperAdminSetup(String adminUsername, String adminFullName, Instant now) {
        if (status != HospitalStatus.PENDING || setupTokenHash == null) {
            throw new IllegalStateException("Hospital registration is not awaiting initial Super Admin setup");
        }
        this.adminUsername = adminUsername;
        this.adminUsernameReservation = null;
        this.adminFullName = adminFullName;
        this.adminPasswordHash = null;
        this.setupTokenHash = null;
        this.status = HospitalStatus.APPROVED;
        this.reviewedByAccountId = null;
        this.reviewedAt = now;
    }

    public void approve(long reviewerAccountId, Instant now) {
        if (status != HospitalStatus.PENDING) throw new IllegalStateException("Only pending registrations can be approved");
        status = HospitalStatus.APPROVED;
        reviewedByAccountId = reviewerAccountId;
        reviewedAt = now;
        adminPasswordHash = null;
        pendingRoleAccountsJson = null;
        adminUsernameReservation = null;
    }

    /** Completes the temporary immediate-provisioning workflow without claiming a human reviewer. */
    public void completeSelfRegistration(Instant now) {
        if (status != HospitalStatus.PENDING) throw new IllegalStateException("Only pending registrations can be completed");
        status = HospitalStatus.APPROVED;
        reviewedByAccountId = null;
        reviewedAt = now;
        adminPasswordHash = null;
        pendingRoleAccountsJson = null;
        adminUsernameReservation = null;
    }

    public void reject(long reviewerAccountId, Instant now) {
        reject(reviewerAccountId, null, now);
    }

    public void reject(long reviewerAccountId, String reason, Instant now) {
        if (status != HospitalStatus.PENDING) throw new IllegalStateException("Only pending registrations can be rejected");
        status = HospitalStatus.REJECTED;
        reviewedByAccountId = reviewerAccountId;
        reviewedAt = now;
        rejectionReason = (reason == null || reason.isBlank()) ? null : reason.trim();
        adminPasswordHash = null;
        pendingRoleAccountsJson = null;
        adminUsernameReservation = null;
    }

    /** Expires a pending registration without adding a new public status or schema column. */
    public void expire(Instant now) {
        if (status != HospitalStatus.PENDING) throw new IllegalStateException("Only pending registrations can expire");
        status = HospitalStatus.REJECTED;
        reviewedByAccountId = null;
        reviewedAt = now;
        adminPasswordHash = null;
        pendingRoleAccountsJson = null;
        adminUsernameReservation = null;
        setupTokenHash = null;
        if (hospital.getStatus() == HospitalStatus.PENDING) {
            hospital.reject();
        } else if (hospital.getStatus() == HospitalStatus.APPROVED) {
            hospital.suspend();
        }
    }
}
