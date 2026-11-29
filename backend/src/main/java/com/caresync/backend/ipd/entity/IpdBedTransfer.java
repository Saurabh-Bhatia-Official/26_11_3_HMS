package com.caresync.backend.ipd.entity;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity @Table(name = "ipd_bed_transfers")
public class IpdBedTransfer {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
    @Column(nullable = false, unique = true) private UUID uuid;
    @Column(name = "hospital_uuid", nullable = false) private UUID hospitalUuid;
    @Column(name = "admission_id", nullable = false) private Long admissionId;
    @Column(name = "from_bed_id") private Long fromBedId;
    @Column(name = "to_bed_id", nullable = false) private Long toBedId;
    @Column(columnDefinition = "text") private String reason;
    @Column(name = "transferred_at", nullable = false) private Instant transferredAt;
    @Column(name = "transferred_by", nullable = false) private Long transferredBy;
    protected IpdBedTransfer() {}
    public IpdBedTransfer(UUID uuid, UUID hospitalUuid, long admissionId, Long fromBedId, long toBedId,
                          String reason, long transferredBy) {
        this.uuid = uuid; this.hospitalUuid = hospitalUuid; this.admissionId = admissionId;
        this.fromBedId = fromBedId; this.toBedId = toBedId; this.reason = reason;
        this.transferredBy = transferredBy; this.transferredAt = Instant.now();
    }
    public UUID getUuid() { return uuid; }
    public Long getAdmissionId() { return admissionId; }
    public Long getFromBedId() { return fromBedId; }
    public Long getToBedId() { return toBedId; }
    public String getReason() { return reason; }
    public Instant getTransferredAt() { return transferredAt; }
}
