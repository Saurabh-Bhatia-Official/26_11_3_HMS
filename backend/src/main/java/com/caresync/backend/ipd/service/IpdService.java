package com.caresync.backend.ipd.service;

import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.facility.entity.Bed;
import com.caresync.backend.facility.entity.BedStatus;
import com.caresync.backend.facility.repository.BedRepository;
import com.caresync.backend.doctor.entity.DoctorProfile;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.ipd.dto.IpdDtos;
import com.caresync.backend.ipd.entity.*;
import com.caresync.backend.ipd.repository.*;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.entity.MembershipStatus;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.reference.VisitRecord;
import com.caresync.backend.reference.VisitRepository;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffRepository;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import com.caresync.backend.security.SecurityAuditEvent;
import com.caresync.backend.security.SecurityAuditEventRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.http.HttpStatus;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.UUID;

@Service
@Transactional
public class IpdService {
    private final AccessContext access;
    private final TenantContextHolder tenants;
    private final PatientRepository patients;
    private final VisitRepository visits;
    private final StaffRepository staff;
    private final BedRepository beds;
    private final IpdAdmissionRepository admissions;
    private final IpdBedTransferRepository transfers;
    private final IpdNursingNoteRepository notes;
    private final IpdTreatmentRecordRepository treatments;
    private final IpdDischargeRepository discharges;
    private final HospitalMembershipRepository memberships;
    private final DoctorProfileRepository doctorProfiles;
    private final SecurityAuditEventRepository auditEvents;

    public IpdService(AccessContext access, TenantContextHolder tenants, PatientRepository patients,
            VisitRepository visits, StaffRepository staff, BedRepository beds,
            IpdAdmissionRepository admissions, IpdBedTransferRepository transfers,
            IpdNursingNoteRepository notes, IpdTreatmentRecordRepository treatments,
            IpdDischargeRepository discharges, HospitalMembershipRepository memberships,
            DoctorProfileRepository doctorProfiles, SecurityAuditEventRepository auditEvents) {
        this.access = access; this.tenants = tenants; this.patients = patients; this.visits = visits;
        this.staff = staff; this.beds = beds; this.admissions = admissions; this.transfers = transfers;
        this.notes = notes; this.treatments = treatments; this.discharges = discharges;
        this.memberships = memberships; this.doctorProfiles = doctorProfiles;
        this.auditEvents = auditEvents;
    }

    public IpdDtos.AdmissionResponse create(IpdDtos.AdmissionRequest request) {
        Scope scope = scope();
        UUID patientUuid = parseUuid(request.patientUuid(), "Patient UUID");
        UUID visitUuid = parseUuid(request.visitUuid(), "Visit UUID");
        Patient patient = patients.lockByUuidAndHospitalId(patientUuid, scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Patient"));
        VisitRecord visit = visits.findByUuidAndHospitalIdAndDeletedFalse(visitUuid.toString(), scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Visit"));
        if (!patient.getId().equals(visit.getPatient().getId())) throw BusinessException.invalid("Visit does not belong to the patient");
        AssignedDoctor assignment = resolveAssignedDoctor(request.doctorMembershipId(), scope);
        if (scope.role == MembershipRole.DOCTOR && assignment == null)
            throw BusinessException.invalid("Doctor membership assignment is required");
        if (scope.role == MembershipRole.DOCTOR
                && !assignment.membership().getId().equals(tenants.get().membershipId()))
            throw forbidden("Doctors may admit only under their own membership");
        StaffMember doctor;
        if (assignment == null) {
            doctor = doctor(request, scope.hospitalId);
        } else {
            if (request.doctorId() != null && !request.doctorId().equals(assignment.staff().getId()))
                throw BusinessException.invalid("doctorId does not match the selected doctor membership");
            if (request.doctorUuid() != null && !request.doctorUuid().isBlank()) {
                StaffMember supplied = staff.findByUuidAndHospitalIdAndDeletedFalse(
                                request.doctorUuid(), scope.hospitalId)
                        .filter(value -> value.isActive() && "doctor".equalsIgnoreCase(value.getRole()))
                        .orElseThrow(() -> BusinessException.notFound("Doctor"));
                if (!supplied.getId().equals(assignment.staff().getId()))
                    throw BusinessException.invalid("doctorUuid does not match the selected doctor membership");
            }
            doctor = assignment.staff();
        }
        Bed bed = resolveBed(request, scope.hospitalId, true);
        long depositPaise = request.depositPaise() == null ? 0L : request.depositPaise();
        Long requestedPayablePaise = request.payableAmountPaise();
        long effectivePayablePaise = requestedPayablePaise != null
                ? requestedPayablePaise
                : Math.max(0L, bed.getDailyTariffPaise());
        validateAdvanceDeposit(depositPaise, effectivePayablePaise, requestedPayablePaise != null);
        Instant admitDate = request.admitDate().truncatedTo(ChronoUnit.MICROS);
        IpdAdmission existing = admissions.findByUuidAndHospitalUuid(request.uuid(), scope.hospitalUuid).orElse(null);
        if (existing != null) {
            if (!existing.getPatientId().equals(patient.getId()) || !existing.getVisitId().equals(visit.getId())
                    || !existing.getBedId().equals(bed.getId())
                    || !java.util.Objects.equals(existing.getDoctorId(), doctor == null ? null : doctor.getId())
                    || !java.util.Objects.equals(existing.getAssignedDoctorMembershipId(),
                            assignment == null ? null : assignment.membership().getId())
                    || existing.getDepositPaise() != depositPaise
                    || (existing.getPayableAmountPaise() != null
                            ? existing.getPayableAmountPaise()
                            : Math.max(0L, bed.getDailyTariffPaise())) != effectivePayablePaise
                    || !existing.getAdmitDate().equals(admitDate)
                    || !existing.getReason().equals(request.reason().trim()))
                throw BusinessException.conflict("Admission UUID is already assigned to different admission data");
            return response(existing, scope);
        }
        if (bed.getStatus() != BedStatus.AVAILABLE) throw BusinessException.conflict("Bed is not available");
        String number = "IPD-" + DateTimeFormatter.BASIC_ISO_DATE.withZone(ZoneOffset.UTC).format(admitDate)
                + "-" + request.uuid().toString().replace("-", "").substring(0, 16).toUpperCase();
        IpdAdmission admission = new IpdAdmission(request.uuid(), scope.hospitalUuid,
                number, patient.getId(), visit.getId(), doctor == null ? null : doctor.getId(), bed.getId(),
                admitDate, request.reason().trim(), depositPaise);
        admission.setPayableAmountPaise(requestedPayablePaise != null ? requestedPayablePaise : effectivePayablePaise);
        if (assignment != null) admission.assignDoctorMembership(assignment.membership().getId());
        admission = admissions.saveAndFlush(admission);
        bed.setStatus(BedStatus.OCCUPIED);
        beds.save(bed);
        return response(admission, scope);
    }

    @Transactional(readOnly = true)
    public List<IpdDtos.AdmissionResponse> list(String status) {
        Scope scope = scope();
        return admissions.findAllByHospitalUuidOrderByAdmitDateDesc(scope.hospitalUuid).stream()
                .filter(a -> status == null || status.isBlank() || a.getStatus().equalsIgnoreCase(status))
                .map(a -> response(a, scope)).toList();
    }

    @Transactional(readOnly = true)
    public IpdDtos.AdmissionResponse get(UUID uuid) { Scope scope = scope(); return response(admission(uuid, scope), scope); }

    public IpdDtos.AdmissionResponse transfer(UUID uuid, IpdDtos.TransferRequest request) {
        Scope scope = scope();
        IpdAdmission admission = lockedAdmission(uuid, scope);
        requireAdmitted(admission);
        IpdBedTransfer prior = transfers.findByUuidAndHospitalUuid(request.uuid(), scope.hospitalUuid).orElse(null);
        if (prior != null) {
            if (!prior.getAdmissionId().equals(admission.getId()) || !prior.getToBedId().equals(admission.getBedId()))
                throw BusinessException.conflict("Transfer UUID is already assigned to different data");
            return response(admission, scope);
        }
        Bed target = resolveBed(request.bedUuid(), null, null, scope.hospitalId, true);
        if (target.getId().equals(admission.getBedId())) return response(admission, scope);
        if (target.getStatus() != BedStatus.AVAILABLE) throw BusinessException.conflict("Bed is not available");
        Bed previous = beds.findByIdAndHospitalId(admission.getBedId(), scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Bed"));
        previous.setStatus(BedStatus.CLEANING);
        target.setStatus(BedStatus.OCCUPIED);
        beds.save(previous); beds.save(target);
        transfers.save(new IpdBedTransfer(request.uuid(), scope.hospitalUuid, admission.getId(), previous.getId(),
                target.getId(), trim(request.reason()), access.userId()));
        admission.transferTo(target.getId());
        return response(admissions.save(admission), scope);
    }

    public IpdDtos.NursingNoteResponse addNote(UUID uuid, IpdDtos.NursingNoteRequest request) {
        Scope scope = scope(); IpdAdmission admission = lockedAdmission(uuid, scope);
        requireAdmitted(admission);
        IpdNursingNote prior = notes.findByUuidAndHospitalUuid(request.uuid(), scope.hospitalUuid).orElse(null);
        if (prior != null) {
            if (!prior.getAdmissionId().equals(admission.getId()) || !prior.getNote().equals(request.note().trim())
                    || !java.util.Objects.equals(prior.getObservations(), trim(request.observations())))
                throw BusinessException.conflict("Nursing note UUID is already assigned to different data");
            return new IpdDtos.NursingNoteResponse(prior.getUuid(), prior.getNote(), prior.getObservations(), prior.getCreatedBy(), prior.getCreatedAt());
        }
        IpdNursingNote note = notes.save(new IpdNursingNote(request.uuid(), scope.hospitalUuid,
                admission.getId(), request.note().trim(), trim(request.observations()), access.userId()));
        return new IpdDtos.NursingNoteResponse(request.uuid(), request.note().trim(), trim(request.observations()), access.userId(), Instant.now());
    }

    public IpdDtos.TreatmentResponse addTreatment(UUID uuid, IpdDtos.TreatmentRequest request) {
        Scope scope = scope(); IpdAdmission admission = lockedAdmission(uuid, scope); requireAdmitted(admission);
        String type = request.recordType().trim().toUpperCase();
        if (!List.of("TREATMENT", "PROGRESS", "MEDICATION").contains(type)) throw BusinessException.invalid("Invalid treatment record type");
        IpdTreatmentRecord prior = treatments.findByUuidAndHospitalUuid(request.uuid(), scope.hospitalUuid).orElse(null);
        if (prior != null) {
            if (!prior.getAdmissionId().equals(admission.getId()) || !prior.getDetails().equals(request.details().trim())
                    || !prior.getRecordType().equals(type)
                    || !java.util.Objects.equals(prior.getMedicationStatus(), trim(request.medicationStatus())))
                throw BusinessException.conflict("Treatment UUID is already assigned to different data");
            return new IpdDtos.TreatmentResponse(prior.getUuid(), prior.getRecordType(), prior.getDetails(), prior.getMedicationStatus(), prior.getCreatedBy(), prior.getCreatedAt());
        }
        IpdTreatmentRecord record = treatments.save(new IpdTreatmentRecord(request.uuid(), scope.hospitalUuid,
                admission.getId(), type, request.details().trim(), trim(request.medicationStatus()), access.userId()));
        return new IpdDtos.TreatmentResponse(request.uuid(), type, request.details().trim(), trim(request.medicationStatus()), access.userId(), Instant.now());
    }

    public IpdDtos.AdmissionResponse discharge(UUID uuid, IpdDtos.DischargeRequest request) {
        Scope scope = scope(); IpdAdmission admission = lockedAdmission(uuid, scope);
        IpdDischarge existing = discharges.findByHospitalUuidAndAdmissionId(scope.hospitalUuid, admission.getId()).orElse(null);
        if (existing != null) {
            if (!existing.getUuid().equals(request.uuid())
                    || !existing.getDisposition().equals(request.disposition().trim())
                    || !existing.getSummary().equals(request.summary().trim())
                    || !java.util.Objects.equals(existing.getFollowUp(), trim(request.followUp())))
                throw BusinessException.conflict("Discharge UUID is already assigned to different data");
            return response(admission, scope);
        }
        requireAdmitted(admission);
        Bed bed = beds.findByIdAndHospitalId(admission.getBedId(), scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Bed"));
        discharges.save(new IpdDischarge(request.uuid(), scope.hospitalUuid, admission.getId(),
                request.disposition().trim(), request.summary().trim(), trim(request.followUp()), access.userId()));
        admission.discharge(); bed.setStatus(BedStatus.CLEANING);
        beds.save(bed); admissions.save(admission);
        return response(admission, scope);
    }

    public IpdDtos.AdmissionResponse cancel(UUID uuid, IpdDtos.CancellationRequest request) {
        Scope scope = scope();
        requireCancellationRole(scope.role);
        IpdAdmission admission = lockedAdmission(uuid, scope);
        if (scope.role == MembershipRole.DOCTOR) {
            HospitalMembership actorMembership = memberships.findByIdAndHospital_Id(
                            tenants.get().membershipId(), scope.hospitalUuid)
                    .filter(m -> m.getStatus() == MembershipStatus.ACTIVE
                            && m.getRole() == MembershipRole.DOCTOR
                            && m.getAccount().isActive()
                            && "DOCTOR".equals(m.getAccount().getRole()))
                    .orElseThrow(() -> forbidden("Active doctor membership required"));
            if (admission.getAssignedDoctorMembershipId() == null
                    || !admission.getAssignedDoctorMembershipId().equals(actorMembership.getId()))
                throw forbidden("Doctors may cancel only their assigned admissions");
            DoctorProfile profile = doctorProfiles.findByMembership_IdAndHospital_Id(
                            actorMembership.getId(), scope.hospitalUuid)
                    .filter(DoctorProfile::isActive)
                    .orElseThrow(() -> forbidden("Active doctor profile required"));
            if (profile.getStaffId() == null || admission.getDoctorId() == null
                    || !profile.getStaffId().equals(admission.getDoctorId()))
                throw forbidden("Doctor profile does not match the admission staff doctor");
            staff.findByIdAndHospitalIdAndDeletedFalse(profile.getStaffId(), scope.hospitalId)
                    .filter(StaffMember::isActive)
                    .filter(value -> "doctor".equalsIgnoreCase(value.getRole()))
                    .orElseThrow(() -> forbidden("Active mapped doctor staff record required"));
        }
        String reason = request.reason().trim();
        if ("CANCELLED".equals(admission.getStatus())) {
            if (!reason.equals(admission.getCancellationReason()))
                throw BusinessException.conflict("Admission was already cancelled for a different reason");
            return response(admission, scope);
        }
        requireAdmitted(admission);
        if (notes.existsByHospitalUuidAndAdmissionId(scope.hospitalUuid, admission.getId())
                || treatments.existsByHospitalUuidAndAdmissionId(scope.hospitalUuid, admission.getId())
                || transfers.existsByHospitalUuidAndAdmissionId(scope.hospitalUuid, admission.getId()))
            throw BusinessException.conflict("Admission with nursing, treatment, or transfer records cannot be cancelled");
        Bed bed = beds.lockByIdAndHospitalId(admission.getBedId(), scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Bed"));
        if (admissions.existsByHospitalUuidAndBedIdAndStatusAndIdNot(
                scope.hospitalUuid, bed.getId(), "ADMITTED", admission.getId()))
            throw BusinessException.conflict("Bed is assigned to another active admission");
        Instant cancelledAt = Instant.now();
        admission.cancel(access.userId(), reason, cancelledAt);
        if (bed.getStatus() == BedStatus.OCCUPIED) {
            bed.setStatus(BedStatus.AVAILABLE);
            beds.save(bed);
        }
        IpdAdmission saved = admissions.save(admission);
        auditEvents.save(new SecurityAuditEvent("IPD_ADMISSION_CANCELLED", access.userId(), cancelledAt));
        return response(saved, scope);
    }

    private IpdDtos.AdmissionResponse response(IpdAdmission a, Scope scope) {
        Patient patient = patients.findByIdAndHospital_HospitalIdAndArchivedAtIsNull(a.getPatientId(), scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Patient"));
        VisitRecord visit = visits.findByIdAndHospitalIdAndDeletedFalse(a.getVisitId(), scope.hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Visit"));
        Bed bed = beds.findByIdAndHospitalId(a.getBedId(), scope.hospitalId).orElseThrow(() -> BusinessException.notFound("Bed"));
        var room = bed.getRoom(); var ward = room.getWard();
        StaffMember doctor = a.getDoctorId() == null ? null : staff.findByIdAndHospitalIdAndDeletedFalse(a.getDoctorId(), scope.hospitalId).orElse(null);
        String doctorName = doctor != null ? doctor.getName() : a.getAssignedDoctorMembershipId() == null ? null
                : memberships.findByIdAndHospital_Id(a.getAssignedDoctorMembershipId(), scope.hospitalUuid)
                        .map(m -> m.getAccount().getFullName()).orElse(null);
        List<IpdDtos.TransferResponse> history = transfers.findAllByHospitalUuidAndAdmissionIdOrderByTransferredAtDesc(scope.hospitalUuid, a.getId())
                .stream().map(t -> new IpdDtos.TransferResponse(t.getUuid(), bedUuid(t.getFromBedId(), scope),
                        bedUuid(t.getToBedId(), scope), t.getReason(), t.getTransferredAt())).toList();
        List<IpdDtos.NursingNoteResponse> nursing = notes.findAllByHospitalUuidAndAdmissionIdOrderByCreatedAtDesc(scope.hospitalUuid, a.getId())
                .stream().map(n -> new IpdDtos.NursingNoteResponse(n.getUuid(), n.getNote(), n.getObservations(), n.getCreatedBy(), n.getCreatedAt())).toList();
        List<IpdDtos.TreatmentResponse> treatment = treatments.findAllByHospitalUuidAndAdmissionIdOrderByCreatedAtDesc(scope.hospitalUuid, a.getId())
                .stream()
                // The free-text TREATMENT and PROGRESS classifications are not yet
                // separated into nurse-safe orders versus physician documentation.
                // Expose only explicitly typed medication instructions to nurses.
                .filter(t -> scope.role != MembershipRole.NURSE || "MEDICATION".equals(t.getRecordType()))
                .map(t -> new IpdDtos.TreatmentResponse(t.getUuid(), t.getRecordType(), t.getDetails(),
                        t.getMedicationStatus(), t.getCreatedBy(), t.getCreatedAt())).toList();
        Object discharge = discharges.findByHospitalUuidAndAdmissionId(scope.hospitalUuid, a.getId())
                .<Object>map(d -> scope.role == MembershipRole.NURSE
                        ? new IpdDtos.NursingDischargeResponse(d.getDischargeDate(),
                                d.getDisposition(), d.getFollowUp())
                        : new IpdDtos.DischargeResponse(d.getUuid(), d.getDischargeDate(), d.getDisposition(),
                                d.getSummary(), d.getFollowUp(), d.getDischargedBy()))
                .orElse(null);
        long effectivePayable = a.getPayableAmountPaise() != null
                ? a.getPayableAmountPaise()
                : Math.max(0L, bed.getDailyTariffPaise());
        long remainingBalance = Math.max(0L, effectivePayable - a.getDepositPaise());
        return new IpdDtos.AdmissionResponse(a.getUuid(), a.getAdmissionNumber(), patient.getUuid(), patient.getName(),
                patient.getUhid(), visit.getUuid(), a.getDoctorId(), doctorName,
                a.getAdmitDate(), a.getReason(), a.getStatus(), a.getDepositPaise(),
                new IpdDtos.BedInfo(bed.getUuid(), bed.getBedNo(), room.getUuid(), room.getRoomNumber(),
                        ward.getUuid(), ward.getName(), bed.getStatus().name()), a.getCreatedAt(), a.getUpdatedAt(),
                history, nursing, treatment, discharge, a.getAssignedDoctorMembershipId(),
                a.getCancelledAt(), a.getCancelledBy(), a.getCancellationReason(),
                effectivePayable, remainingBalance);
    }

    private Bed resolveBed(IpdDtos.AdmissionRequest request, long hospitalId, boolean lock) {
        return resolveBed(request.bedUuid(), request.bedNo(), request.wardName(), hospitalId, lock);
    }
    private Bed resolveBed(UUID uuid, String bedNo, String wardName, long hospitalId, boolean lock) {
        if (uuid != null) return (lock ? beds.lockByUuidAndHospitalId(uuid, hospitalId)
                : beds.findByUuidAndHospitalId(uuid, hospitalId)).orElseThrow(() -> BusinessException.notFound("Bed"));
        if (bedNo == null || bedNo.isBlank() || wardName == null || wardName.isBlank())
            throw BusinessException.invalid("Provide a bed UUID or both bed number and ward name");
        List<Bed> matches = beds.findBeds(hospitalId, null, null, null).stream()
                .filter(b -> b.getBedNo().equalsIgnoreCase(bedNo.trim())
                        && b.getRoom().getWard().getName().equalsIgnoreCase(wardName.trim())).toList();
        if (matches.isEmpty()) throw BusinessException.notFound("Bed");
        if (matches.size() != 1) throw BusinessException.conflict("Bed number and ward do not identify one bed");
        return (lock ? beds.lockByUuidAndHospitalId(matches.getFirst().getUuid(), hospitalId)
                : beds.findByUuidAndHospitalId(matches.getFirst().getUuid(), hospitalId))
                .orElseThrow(() -> BusinessException.notFound("Bed"));
    }
    private UUID bedUuid(Long id, Scope scope) {
        if (id == null) return null;
        return beds.findByIdAndHospitalId(id, scope.hospitalId).orElseThrow(() -> BusinessException.notFound("Bed")).getUuid();
    }
    private IpdAdmission admission(UUID uuid, Scope s) { return admissions.findByUuidAndHospitalUuid(uuid, s.hospitalUuid).orElseThrow(() -> BusinessException.notFound("Admission")); }
    private IpdAdmission lockedAdmission(UUID uuid, Scope s) { return admissions.lockByUuid(uuid, s.hospitalUuid).orElseThrow(() -> BusinessException.notFound("Admission")); }
    private AssignedDoctor resolveAssignedDoctor(UUID membershipId, Scope scope) {
        if (membershipId == null) return null;
        HospitalMembership membership = memberships.findByIdAndHospital_Id(membershipId, scope.hospitalUuid)
                .filter(m -> m.getStatus() == MembershipStatus.ACTIVE
                        && m.getRole() == MembershipRole.DOCTOR
                        && m.getAccount().isActive()
                        && "DOCTOR".equals(m.getAccount().getRole()))
                .orElseThrow(() -> BusinessException.invalid("Assigned doctor membership is not active and valid"));
        DoctorProfile profile = doctorProfiles.findByMembership_IdAndHospital_Id(membershipId, scope.hospitalUuid)
                .filter(p -> p.isActive())
                .orElseThrow(() -> BusinessException.invalid("Assigned doctor profile is not active"));
        if (!profile.getMembership().getId().equals(membership.getId()))
            throw BusinessException.invalid("Doctor profile membership does not match assignment");
        if (profile.getStaffId() == null)
            throw BusinessException.invalid("Assigned doctor profile has no verified staff mapping");
        StaffMember mappedStaff = staff.findByIdAndHospitalIdAndDeletedFalse(profile.getStaffId(), scope.hospitalId)
                .filter(StaffMember::isActive)
                .filter(value -> "doctor".equalsIgnoreCase(value.getRole()))
                .orElseThrow(() -> BusinessException.invalid("Mapped doctor staff record is not active and valid"));
        return new AssignedDoctor(membership, profile, mappedStaff);
    }
    private StaffMember legacyDoctorReference(IpdDtos.AdmissionRequest request, long hospitalId) {
        if (request.doctorId() == null && (request.doctorUuid() == null || request.doctorUuid().isBlank())) return null;
        return doctor(request, hospitalId);
    }
    private StaffMember doctor(IpdDtos.AdmissionRequest request, long hospitalId) {
        if (request.doctorId() == null && request.doctorUuid() == null
                && (request.doctorName() == null || request.doctorName().isBlank())) return null;
        if (request.doctorUuid() != null && !request.doctorUuid().isBlank()) {
            return staff.findByUuidAndHospitalIdAndDeletedFalse(request.doctorUuid(), hospitalId)
                    .filter(d -> d.isActive() && "doctor".equalsIgnoreCase(d.getRole()))
                    .orElseThrow(() -> BusinessException.notFound("Doctor"));
        }
        Long id = request.doctorId();
        if (id == null) {
            throw BusinessException.invalid("Doctor names cannot establish doctor identity; provide doctorId or doctorUuid");
        }
        return staff.findByIdAndHospitalIdAndDeletedFalse(id, hospitalId)
                .filter(d -> d.isActive() && "doctor".equalsIgnoreCase(d.getRole()))
                .orElseThrow(() -> BusinessException.notFound("Doctor"));
    }
    private Scope scope() {
        long id = access.hospitalId(); TenantContext tenant = tenants.get();
        if (tenant == null || tenant.hospitalId() != id || tenant.hospitalUuid() == null)
            throw new org.springframework.security.access.AccessDeniedException("Active hospital membership required");
        return new Scope(id, tenant.hospitalUuid(), tenant.membershipRole());
    }
    private static UUID parseUuid(String value, String field) {
        try { return UUID.fromString(value); } catch (RuntimeException e) { throw BusinessException.invalid(field + " is invalid"); }
    }
    private static String trim(String value) { return value == null || value.isBlank() ? null : value.trim(); }
    private static void requireCancellationRole(MembershipRole role) {
        if (role != MembershipRole.ADMIN && role != MembershipRole.HOSPITAL_SUPER_ADMIN
                && role != MembershipRole.HOSPITAL_ADMIN && role != MembershipRole.DOCTOR)
            throw forbidden("Role cannot cancel IPD admissions");
    }
    private static BusinessException forbidden(String message) {
        return new BusinessException(HttpStatus.FORBIDDEN, message);
    }
    private static final String MIN_ADVANCE_MESSAGE =
            "Minimum advance payment required is 25% of the total payable amount.";

    public static long calculateMinimumAdvancePaise(long totalPayablePaise) {
        if (totalPayablePaise <= 0) return 0L;
        return BigDecimal.valueOf(totalPayablePaise)
                .multiply(new BigDecimal("0.25"))
                .setScale(0, RoundingMode.CEILING)
                .longValueExact();
    }

    private static void validateAdvanceDeposit(long depositPaise, long payablePaise, boolean enforceUpperBound) {
        if (depositPaise < 0) {
            throw BusinessException.invalid("Advance payment cannot be negative.");
        }
        if (payablePaise <= 0) {
            return;
        }
        long minimumAdvancePaise = calculateMinimumAdvancePaise(payablePaise);
        if (depositPaise == 0 || depositPaise < minimumAdvancePaise) {
            throw BusinessException.invalid(MIN_ADVANCE_MESSAGE);
        }
        if (enforceUpperBound && depositPaise > payablePaise) {
            throw BusinessException.invalid("Advance payment cannot exceed total payable amount.");
        }
    }

    private static void requireAdmitted(IpdAdmission a) { if (!"ADMITTED".equals(a.getStatus())) throw BusinessException.conflict("Admission is not active"); }
    private record Scope(long hospitalId, UUID hospitalUuid, MembershipRole role) {}
    private record AssignedDoctor(HospitalMembership membership, DoctorProfile profile, StaffMember staff) {}
}
