package com.caresync.backend.reports.dto;

import com.caresync.backend.appointment.entity.AppointmentStatus;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.util.List;
import java.util.Map;
import java.util.UUID;

public final class ReportDtos {
    private ReportDtos() {}

    public record Summary(LocalDate from, LocalDate to, long invoiceCount, long revenuePaise,
                          long currentOutstandingPaise, long lowStockMedicineCount, long pendingLabOrderCount,
                          long activeStaffCount) {}
    public record RevenuePoint(LocalDate date, long revenuePaise) {}
    public record StockAlert(long medicineId, String medicineName, int stockQty, int reorderLevel) {}

    public record DashboardStats(long totalPatients, long totalDoctors, long totalStaff,
                                 long totalAppointments, long todayAppointments, long pendingAppointments,
                                 List<RecentAppointment> recentAppointments,
                                 Map<AppointmentStatus, Long> appointmentStatusSummary,
                                 long todayOpdPatients, long todayOpdVisits, long currentAdmissions,
                                 double todayRevenue, long todayRevenuePaise, BedOccupancy bedOccupancy,
                                 long pendingLabTests, long lowStockMedicines) {}

    public record BedOccupancy(long totalBeds, long occupiedBeds, long availableBeds,
                               double occupancyPercentage) {}

    public record RecentAppointment(UUID appointmentUuid, String patientName, String doctorName,
                                    OffsetDateTime startsAt, AppointmentStatus status) {}
}
