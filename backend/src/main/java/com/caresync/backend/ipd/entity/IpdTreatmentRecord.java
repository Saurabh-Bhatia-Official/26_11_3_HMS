package com.caresync.backend.ipd.entity;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity @Table(name = "ipd_treatment_records")
public class IpdTreatmentRecord {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
    @Column(nullable = false, unique = true) private UUID uuid;
    @Column(name = "hospital_uuid", nullable = false) private UUID hospitalUuid;
    @Column(name = "admission_id", nullable = false) private Long admissionId;
    @Column(name = "record_type", nullable = false, length = 24) private String recordType;
    @Column(nullable = false, columnDefinition = "text") private String details;
    @Column(name = "medication_status", length = 20) private String medicationStatus;
    @Column(name = "created_by", nullable = false) private Long createdBy;
    @Column(name = "created_at", nullable = false) private Instant createdAt;
    protected IpdTreatmentRecord() {}
    public IpdTreatmentRecord(UUID uuid, UUID hospitalUuid, long admissionId, String recordType,
                              String details, String medicationStatus, long createdBy) {
        this.uuid = uuid; this.hospitalUuid = hospitalUuid; this.admissionId = admissionId;
        this.recordType = recordType; this.details = details; this.medicationStatus = medicationStatus;
        this.createdBy = createdBy; this.createdAt = Instant.now();
    }
    public UUID getUuid() { return uuid; }
    public Long getAdmissionId() { return admissionId; }
    public String getRecordType() { return recordType; }
    public String getDetails() { return details; }
    public String getMedicationStatus() { return medicationStatus; }
    public Long getCreatedBy() { return createdBy; }
    public Instant getCreatedAt() { return createdAt; }
}
