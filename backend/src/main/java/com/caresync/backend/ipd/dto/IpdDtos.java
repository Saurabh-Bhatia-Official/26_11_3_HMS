package com.caresync.backend.ipd.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.PositiveOrZero;
import jakarta.validation.constraints.Size;
import java.time.Instant;
import java.util.List;
import java.util.UUID;

public final class IpdDtos {
    private IpdDtos() {}

    public record AdmissionRequest(@NotNull UUID uuid, @NotBlank String patientUuid,
            @NotBlank String visitUuid, UUID bedUuid, @Size(max = 30) String bedNo,
            @Size(max = 100) String wardName, Long doctorId, String doctorUuid,
            @Size(max = 160) String doctorName,
            @NotNull Instant admitDate, @NotBlank @Size(max = 4000) String reason,
            @PositiveOrZero Long depositPaise, UUID doctorMembershipId,
            @PositiveOrZero Long payableAmountPaise) {
        public AdmissionRequest(UUID uuid, String patientUuid, String visitUuid, UUID bedUuid,
                String bedNo, String wardName, Long doctorId, String doctorUuid, String doctorName,
                Instant admitDate, String reason, Long depositPaise, UUID doctorMembershipId) {
            this(uuid, patientUuid, visitUuid, bedUuid, bedNo, wardName, doctorId, doctorUuid,
                    doctorName, admitDate, reason, depositPaise, doctorMembershipId, null);
        }
    }
    public record CancellationRequest(@NotBlank @Size(max = 4000) String reason) {}
    public record TransferRequest(@NotNull UUID uuid, @NotNull UUID bedUuid,
            @Size(max = 2000) String reason) {}
    public record NursingNoteRequest(@NotNull UUID uuid, @NotBlank @Size(max = 10000) String note,
            @Size(max = 10000) String observations) {}
    public record TreatmentRequest(@NotNull UUID uuid, @NotBlank String recordType,
            @NotBlank @Size(max = 10000) String details, @Size(max = 40) String medicationStatus) {}
    public record DischargeRequest(@NotNull UUID uuid, @NotBlank @Size(max = 80) String disposition,
            @NotBlank @Size(max = 20000) String summary, @Size(max = 10000) String followUp) {}
    public record BedInfo(UUID uuid, String bedNo, UUID roomUuid, String roomNumber,
            UUID wardUuid, String wardName, String status) {}
    public record TransferResponse(UUID uuid, UUID fromBedUuid, UUID toBedUuid,
            String reason, Instant transferredAt) {}
    public record NursingNoteResponse(UUID uuid, String note, String observations,
            long createdBy, Instant createdAt) {}
    public record TreatmentResponse(UUID uuid, String recordType, String details,
            String medicationStatus, long createdBy, Instant createdAt) {}
    public record DischargeResponse(UUID uuid, Instant dischargeDate, String disposition,
            String summary, String followUp, long dischargedBy) {}
    /** Nursing view omits physician-authored summary text entirely. */
    public record NursingDischargeResponse(Instant dischargeDate, String disposition, String followUp) {}
    public record AdmissionResponse(UUID uuid, String admissionNumber, UUID patientUuid,
            String patientName, String uhid, String visitUuid, Long doctorId, String doctorName,
            Instant admitDate, String reason, String status, long depositPaise, BedInfo bed,
            Instant createdAt, Instant updatedAt, List<TransferResponse> transfers,
            List<NursingNoteResponse> nursingNotes, List<TreatmentResponse> treatments,
            Object discharge, UUID doctorMembershipId, Instant cancelledAt, Long cancelledBy,
            String cancellationReason, Long payableAmountPaise, long remainingBalancePaise) {}
}
