package com.caresync.backend.ipd.entity;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "ipd_admissions", uniqueConstraints = {
        @UniqueConstraint(name = "uk_ipd_admission_uuid", columnNames = "uuid"),
        @UniqueConstraint(name = "uk_ipd_admission_number", columnNames = {"hospital_uuid", "admission_number"})
})
public class IpdAdmission {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
    @Column(nullable = false, updatable = false) private UUID uuid;
    @Column(name = "hospital_uuid", nullable = false, updatable = false) private UUID hospitalUuid;
    @Column(name = "admission_number", nullable = false, updatable = false, length = 40) private String admissionNumber;
    @Column(name = "patient_id", nullable = false, updatable = false) private Long patientId;
    @Column(name = "visit_id", nullable = false, updatable = false) private Long visitId;
    @Column(name = "doctor_id") private Long doctorId;
    @Column(name = "assigned_doctor_membership_id") private UUID assignedDoctorMembershipId;
    @Column(name = "bed_id", nullable = false) private Long bedId;
    @Column(name = "admit_date", nullable = false, updatable = false) private Instant admitDate;
    @Column(nullable = false, columnDefinition = "text") private String reason;
    @Column(nullable = false, length = 20) private String status = "ADMITTED";
    @Column(name = "deposit_paise", nullable = false) private long depositPaise;
    @Column(name = "payable_amount_paise") private Long payableAmountPaise;
    @Column(name = "created_at", nullable = false, updatable = false) private Instant createdAt;
    @Column(name = "updated_at", nullable = false) private Instant updatedAt;
    @Column(name = "cancelled_at") private Instant cancelledAt;
    @Column(name = "cancelled_by") private Long cancelledBy;
    @Column(name = "cancellation_reason", columnDefinition = "text") private String cancellationReason;

    protected IpdAdmission() {}
    public IpdAdmission(UUID uuid, UUID hospitalUuid, String admissionNumber, long patientId, long visitId,
                        Long doctorId, long bedId, Instant admitDate, String reason, long depositPaise) {
        this.uuid = uuid; this.hospitalUuid = hospitalUuid; this.admissionNumber = admissionNumber;
        this.patientId = patientId; this.visitId = visitId; this.doctorId = doctorId; this.bedId = bedId;
        this.admitDate = admitDate; this.reason = reason; this.depositPaise = depositPaise;
    }
    @PrePersist void created() { Instant now = Instant.now(); createdAt = now; updatedAt = now; }
    @PreUpdate void updated() { updatedAt = Instant.now(); }
    public Long getId() { return id; }
    public UUID getUuid() { return uuid; }
    public UUID getHospitalUuid() { return hospitalUuid; }
    public String getAdmissionNumber() { return admissionNumber; }
    public Long getPatientId() { return patientId; }
    public Long getVisitId() { return visitId; }
    public Long getDoctorId() { return doctorId; }
    public UUID getAssignedDoctorMembershipId() { return assignedDoctorMembershipId; }
    public Long getBedId() { return bedId; }
    public Instant getAdmitDate() { return admitDate; }
    public String getReason() { return reason; }
    public String getStatus() { return status; }
    public long getDepositPaise() { return depositPaise; }
    public Long getPayableAmountPaise() { return payableAmountPaise; }
    public void setPayableAmountPaise(Long payableAmountPaise) { this.payableAmountPaise = payableAmountPaise; }
    public Instant getCreatedAt() { return createdAt; }
    public Instant getUpdatedAt() { return updatedAt; }
    public Instant getCancelledAt() { return cancelledAt; }
    public Long getCancelledBy() { return cancelledBy; }
    public String getCancellationReason() { return cancellationReason; }
    public void transferTo(long bedId) { this.bedId = bedId; }
    public void discharge() { this.status = "DISCHARGED"; }
    public void assignDoctorMembership(UUID membershipId) { this.assignedDoctorMembershipId = membershipId; }
    public void cancel(long actorId, String reason, Instant at) {
        this.status = "CANCELLED";
        this.cancelledAt = at;
        this.cancelledBy = actorId;
        this.cancellationReason = reason;
    }
}
