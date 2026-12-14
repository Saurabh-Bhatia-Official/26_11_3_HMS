package com.caresync.backend.reports.service;

import com.caresync.backend.appointment.entity.Appointment;
import com.caresync.backend.appointment.entity.AppointmentStatus;
import com.caresync.backend.appointment.repository.AppointmentRepository;
import com.caresync.backend.facility.entity.BedStatus;
import com.caresync.backend.facility.repository.BedRepository;
import com.caresync.backend.ipd.repository.IpdAdmissionRepository;
import com.caresync.backend.common.AccessContext;
import com.caresync.backend.doctor.repository.DoctorProfileRepository;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.reports.dto.ReportDtos;
import com.caresync.backend.opd.repository.OpdVisitRepository;
import com.caresync.backend.staff.repository.StaffRepository;
import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

@Service
@Transactional(readOnly = true)
public class HospitalDashboardService {
    private static final int RECENT_APPOINTMENT_LIMIT = 5;

    private final AccessContext access;
    private final HospitalReportingContext reportingContext;
    private final PatientRepository patients;
    private final DoctorProfileRepository doctors;
    private final StaffRepository staff;
    private final AppointmentRepository appointments;
    private final BedRepository beds;
    private final IpdAdmissionRepository admissions;
    private final OpdVisitRepository opdVisits;
    private final ReportService reports;

    public HospitalDashboardService(AccessContext access, HospitalReportingContext reportingContext,
                                    PatientRepository patients, DoctorProfileRepository doctors,
                                    StaffRepository staff, AppointmentRepository appointments,
                                    BedRepository beds, IpdAdmissionRepository admissions,
                                    OpdVisitRepository opdVisits, ReportService reports) {
        this.access = access;
        this.reportingContext = reportingContext;
        this.patients = patients;
        this.doctors = doctors;
        this.staff = staff;
        this.appointments = appointments;
        this.beds = beds;
        this.admissions = admissions;
        this.opdVisits = opdVisits;
        this.reports = reports;
    }

    public ReportDtos.DashboardStats dashboard(LocalDate requestedDate) {
        access.requireAnyRole(MembershipRole.HOSPITAL_SUPER_ADMIN, MembershipRole.HOSPITAL_ADMIN,
                MembershipRole.ADMIN);
        UUID hospitalUuid = reportingContext.hospitalUuid();
        ZoneId zone = reportingContext.zoneId();
        LocalDate date = requestedDate == null ? LocalDate.now(zone) : requestedDate;
        OffsetDateTime dayStart = date.atStartOfDay(zone).toOffsetDateTime();
        OffsetDateTime dayEnd = date.plusDays(1).atStartOfDay(zone).toOffsetDateTime();

        Map<AppointmentStatus, Long> statusCounts = new EnumMap<>(AppointmentStatus.class);
        for (AppointmentStatus status : AppointmentStatus.values()) statusCounts.put(status, 0L);
        for (Object[] row : appointments.countDashboardAppointmentsByStatus(hospitalUuid)) {
            statusCounts.put((AppointmentStatus) row[0], ((Number) row[1]).longValue());
        }

        long totalAppointments = statusCounts.values().stream().mapToLong(Long::longValue).sum();
        long pendingAppointments = statusCounts.get(AppointmentStatus.SCHEDULED)
                + statusCounts.get(AppointmentStatus.CONFIRMED);
        List<ReportDtos.RecentAppointment> recent = appointments
                .findRecentDashboardAppointments(hospitalUuid, PageRequest.of(0, RECENT_APPOINTMENT_LIMIT))
                .stream().map(HospitalDashboardService::recentAppointment).toList();

        Object[] visitCounts = opdVisits.countDashboardVisitsAndPatients(hospitalUuid,
                access.hospitalId(), date).get(0);
        long todayOpdVisits = ((Number) visitCounts[0]).longValue();
        long todayOpdPatients = ((Number) visitCounts[1]).longValue();
        Map<BedStatus, Long> bedCounts = new EnumMap<>(BedStatus.class);
        for (BedStatus status : BedStatus.values()) bedCounts.put(status, 0L);
        for (Object[] row : beds.countDashboardBedsByStatus(access.hospitalId())) {
            bedCounts.put((BedStatus) row[0], ((Number) row[1]).longValue());
        }
        long totalBeds = bedCounts.values().stream().mapToLong(Long::longValue).sum();
        long occupiedBeds = bedCounts.get(BedStatus.OCCUPIED);
        ReportDtos.Summary reportSummary = reports.summary(date, date);
        long todayRevenuePaise = reportSummary.revenuePaise();
        ReportDtos.BedOccupancy bedOccupancy = new ReportDtos.BedOccupancy(totalBeds, occupiedBeds,
                bedCounts.get(BedStatus.AVAILABLE), totalBeds == 0 ? 0.0 : occupiedBeds * 100.0 / totalBeds);

        return new ReportDtos.DashboardStats(
                patients.countDashboardPatients(hospitalUuid),
                doctors.countByHospital_Id(hospitalUuid),
                staff.countDashboardStaffByHospitalUuid(hospitalUuid),
                totalAppointments,
                appointments.countDashboardAppointmentsForDay(hospitalUuid, dayStart, dayEnd),
                pendingAppointments,
                recent,
                statusCounts,
                todayOpdPatients,
                todayOpdVisits,
                admissions.countCurrentDashboardAdmissions(hospitalUuid, access.hospitalId()),
                todayRevenuePaise / 100.0,
                todayRevenuePaise,
                bedOccupancy,
                reportSummary.pendingLabOrderCount(),
                reportSummary.lowStockMedicineCount());
    }

    private static ReportDtos.RecentAppointment recentAppointment(Appointment appointment) {
        return new ReportDtos.RecentAppointment(appointment.getId(), appointment.getPatient().getName(),
                appointment.getDoctor().getMembership().getAccount().getFullName(), appointment.getStartsAt(),
                appointment.getStatus());
    }
}
