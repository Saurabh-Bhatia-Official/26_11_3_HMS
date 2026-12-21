package com.caresync.backend.doctor.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Index;
import jakarta.persistence.PreRemove;
import jakarta.persistence.PreUpdate;
import jakarta.persistence.Table;

import java.time.Instant;
import java.util.UUID;

/** Append-only record of an administrator-verified doctor-profile/staff mapping action. */
@Entity
@Table(name = "doctor_profile_staff_link_audit_events", indexes = @Index(
        name = "ix_doctor_staff_audit_profile_time",
        columnList = "hospital_uuid, doctor_uuid, occurred_at"))
public class DoctorStaffLinkAuditEvent {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "hospital_uuid", nullable = false, updatable = false)
    private UUID hospitalUuid;

    @Column(name = "doctor_uuid", nullable = false, updatable = false)
    private UUID doctorUuid;

    @Column(name = "staff_id", nullable = false, updatable = false)
    private Long staffId;

    @Column(name = "actor_membership_id", nullable = false, updatable = false)
    private UUID actorMembershipId;

    @Column(name = "action_type", nullable = false, updatable = false, length = 16)
    private String actionType;

    @Column(name = "occurred_at", nullable = false, updatable = false)
    private Instant occurredAt;

    @Column(name = "reason", nullable = false, updatable = false, columnDefinition = "text")
    private String reason;

    protected DoctorStaffLinkAuditEvent() {}

    public DoctorStaffLinkAuditEvent(UUID hospitalUuid, UUID doctorUuid, Long staffId,
                                     UUID actorMembershipId, String actionType,
                                     Instant occurredAt, String reason) {
        this.hospitalUuid = hospitalUuid;
        this.doctorUuid = doctorUuid;
        this.staffId = staffId;
        this.actorMembershipId = actorMembershipId;
        this.actionType = actionType;
        this.occurredAt = occurredAt;
        this.reason = reason;
    }

    @PreUpdate
    @PreRemove
    private void rejectMutation() {
        throw new IllegalStateException("Doctor-to-staff mapping audit events are append-only");
    }

    public Long getId() { return id; }
    public UUID getHospitalUuid() { return hospitalUuid; }
    public UUID getDoctorUuid() { return doctorUuid; }
    public Long getStaffId() { return staffId; }
    public UUID getActorMembershipId() { return actorMembershipId; }
    public String getActionType() { return actionType; }
    public Instant getOccurredAt() { return occurredAt; }
    public String getReason() { return reason; }
}
