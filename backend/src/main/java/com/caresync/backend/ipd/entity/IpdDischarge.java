package com.caresync.backend.ipd.entity;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity @Table(name = "ipd_discharges", uniqueConstraints =
        @UniqueConstraint(name = "uk_ipd_discharge_admission", columnNames = {"hospital_uuid", "admission_id"}))
public class IpdDischarge {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
    @Column(nullable = false, unique = true) private UUID uuid;
    @Column(name = "hospital_uuid", nullable = false) private UUID hospitalUuid;
    @Column(name = "admission_id", nullable = false) private Long admissionId;
    @Column(name = "discharge_date", nullable = false) private Instant dischargeDate;
    @Column(nullable = false, length = 80) private String disposition;
    @Column(nullable = false, columnDefinition = "text") private String summary;
    @Column(columnDefinition = "text") private String followUp;
    @Column(name = "discharged_by", nullable = false) private Long dischargedBy;
    @Column(name = "created_at", nullable = false) private Instant createdAt;
    protected IpdDischarge() {}
    public IpdDischarge(UUID uuid, UUID hospitalUuid, long admissionId, String disposition,
                        String summary, String followUp, long dischargedBy) {
        this.uuid = uuid; this.hospitalUuid = hospitalUuid; this.admissionId = admissionId;
        this.dischargeDate = Instant.now(); this.disposition = disposition; this.summary = summary;
        this.followUp = followUp; this.dischargedBy = dischargedBy; this.createdAt = Instant.now();
    }
    public UUID getUuid() { return uuid; }
    public String getDisposition() { return disposition; }
    public Instant getDischargeDate() { return dischargeDate; }
    public String getSummary() { return summary; }
    public String getFollowUp() { return followUp; }
    public Long getDischargedBy() { return dischargedBy; }
}
