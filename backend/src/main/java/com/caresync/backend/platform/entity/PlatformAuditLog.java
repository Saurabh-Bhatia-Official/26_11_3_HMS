package com.caresync.backend.platform.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Index;
import jakarta.persistence.Table;

import java.time.Instant;
import java.util.UUID;

/** Immutable append-only audit log for platform-level administrative and access events. */
@Entity
@Table(name = "platform_audit_logs", indexes = {
        @Index(name = "ix_platform_audit_occurred_at", columnList = "occurred_at"),
        @Index(name = "ix_platform_audit_action", columnList = "action"),
        @Index(name = "ix_platform_audit_actor_username", columnList = "actor_username"),
        @Index(name = "ix_platform_audit_target_entity", columnList = "target_entity")
})
public class PlatformAuditLog {
    @Id
    private UUID id;

    @Column(name = "actor_account_id")
    private Long actorAccountId;

    @Column(name = "actor_username", length = 64)
    private String actorUsername;

    @Column(name = "actor_role", length = 32)
    private String actorRole;

    @Column(nullable = false, length = 64)
    private String action;

    @Column(name = "target_entity", nullable = false, length = 64)
    private String targetEntity;

    @Column(name = "target_id", length = 128)
    private String targetId;

    @Column(name = "previous_value", columnDefinition = "TEXT")
    private String previousValue;

    @Column(name = "new_value", columnDefinition = "TEXT")
    private String newValue;

    @Column(length = 500)
    private String reason;

    @Column(nullable = false, length = 16)
    private String result;

    @Column(name = "occurred_at", nullable = false, updatable = false)
    private Instant occurredAt;

    protected PlatformAuditLog() {}

    public PlatformAuditLog(UUID id, Long actorAccountId, String actorUsername, String actorRole,
                            String action, String targetEntity, String targetId,
                            String previousValue, String newValue, String reason,
                            String result, Instant occurredAt) {
        this.id = id;
        this.actorAccountId = actorAccountId;
        this.actorUsername = actorUsername;
        this.actorRole = actorRole;
        this.action = action;
        this.targetEntity = targetEntity;
        this.targetId = targetId;
        this.previousValue = previousValue;
        this.newValue = newValue;
        this.reason = reason;
        this.result = result;
        this.occurredAt = occurredAt;
    }

    public UUID getId() { return id; }
    public Long getActorAccountId() { return actorAccountId; }
    public String getActorUsername() { return actorUsername; }
    public String getActorRole() { return actorRole; }
    public String getAction() { return action; }
    public String getTargetEntity() { return targetEntity; }
    public String getTargetId() { return targetId; }
    public String getPreviousValue() { return previousValue; }
    public String getNewValue() { return newValue; }
    public String getReason() { return reason; }
    public String getResult() { return result; }
    public Instant getOccurredAt() { return occurredAt; }
}
