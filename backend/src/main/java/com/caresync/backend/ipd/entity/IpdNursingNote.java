package com.caresync.backend.ipd.entity;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity @Table(name = "ipd_nursing_notes")
public class IpdNursingNote {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
    @Column(nullable = false, unique = true) private UUID uuid;
    @Column(name = "hospital_uuid", nullable = false) private UUID hospitalUuid;
    @Column(name = "admission_id", nullable = false) private Long admissionId;
    @Column(nullable = false, columnDefinition = "text") private String note;
    @Column(columnDefinition = "text") private String observations;
    @Column(name = "created_by", nullable = false) private Long createdBy;
    @Column(name = "created_at", nullable = false) private Instant createdAt;
    protected IpdNursingNote() {}
    public IpdNursingNote(UUID uuid, UUID hospitalUuid, long admissionId, String note,
                          String observations, long createdBy) {
        this.uuid = uuid; this.hospitalUuid = hospitalUuid; this.admissionId = admissionId;
        this.note = note; this.observations = observations; this.createdBy = createdBy;
        this.createdAt = Instant.now();
    }
    public UUID getUuid() { return uuid; }
    public Long getAdmissionId() { return admissionId; }
    public String getNote() { return note; }
    public String getObservations() { return observations; }
    public Long getCreatedBy() { return createdBy; }
    public Instant getCreatedAt() { return createdAt; }
}
