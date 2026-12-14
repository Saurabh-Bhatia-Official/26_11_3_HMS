package com.caresync.backend.opd.entity;

import jakarta.persistence.*;
import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;

@Entity
@Table(name = "opd_consultations", uniqueConstraints = {
        @UniqueConstraint(name = "uk_opd_consultations_visit_hospital", columnNames = {"visit_id", "hospital_uuid"})
})
public class OpdConsultation {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
    @Column(nullable = false, unique = true, updatable = false) private UUID uuid;
    @Column(name = "visit_id", nullable = false, updatable = false) private Long visitId;
    @Column(name = "hospital_uuid", nullable = false, updatable = false) private UUID hospitalUuid;
    @Column(columnDefinition = "text") private String complaint;
    @Column(columnDefinition = "text") private String history;
    @Column(columnDefinition = "text") private String examination;
    @Column(columnDefinition = "text") private String diagnosis;
    @Column(columnDefinition = "text") private String advice;
    @Column(name = "medications_json", nullable = false, columnDefinition = "text") private String medicationsJson = "[]";
    @Column(name = "follow_up_date") private LocalDate followUpDate;
    @Column(name = "created_by", nullable = false, updatable = false) private Long createdBy;
    @Column(name = "updated_by", nullable = false) private Long updatedBy;
    @Column(name = "created_at", nullable = false, updatable = false) private Instant createdAt;
    @Column(name = "updated_at", nullable = false) private Instant updatedAt;

    protected OpdConsultation() {}
    public OpdConsultation(Long visitId, UUID hospitalUuid, Long accountId) {
        this.visitId = visitId; this.hospitalUuid = hospitalUuid;
        this.createdBy = accountId; this.updatedBy = accountId;
    }
    public void update(String complaint, String history, String examination, String diagnosis,
            String advice, String medicationsJson, LocalDate followUpDate, Long accountId) {
        this.complaint = complaint; this.history = history; this.examination = examination;
        this.diagnosis = diagnosis; this.advice = advice;
        this.medicationsJson = medicationsJson == null ? "[]" : medicationsJson;
        this.followUpDate = followUpDate; this.updatedBy = accountId;
    }
    @PrePersist protected void onCreate() { Instant n=Instant.now(); if(uuid==null)uuid=UUID.randomUUID(); if(createdAt==null)createdAt=n; updatedAt=n; }
    @PreUpdate protected void onUpdate() { updatedAt=Instant.now(); }
    public Long getId(){return id;} public UUID getUuid(){return uuid;} public Long getVisitId(){return visitId;}
    public UUID getHospitalUuid(){return hospitalUuid;} public String getComplaint(){return complaint;}
    public String getHistory(){return history;} public String getExamination(){return examination;}
    public String getDiagnosis(){return diagnosis;} public String getAdvice(){return advice;}
    public String getMedicationsJson(){return medicationsJson;} public LocalDate getFollowUpDate(){return followUpDate;}
    public Long getCreatedBy(){return createdBy;} public Long getUpdatedBy(){return updatedBy;}
    public Instant getCreatedAt(){return createdAt;} public Instant getUpdatedAt(){return updatedAt;}
}
