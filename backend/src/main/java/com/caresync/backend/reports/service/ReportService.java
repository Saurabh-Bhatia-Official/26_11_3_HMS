package com.caresync.backend.reports.service;

import com.caresync.backend.billing.repository.InvoiceRepository;
import com.caresync.backend.billing.entity.Payment;
import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.lab.repository.LabOrderRepository;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.pharmacy.repository.MedicineRepository;
import com.caresync.backend.reports.dto.ReportDtos;
import com.caresync.backend.staff.repository.StaffRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

@Service
@Transactional(readOnly = true)
public class ReportService {
    private static final List<String> OPEN_LAB_STATUSES = List.of("pending", "collected", "processing", "resulted");
    private final AccessContext access;
    private final InvoiceRepository invoices;
    private final LabOrderRepository labOrders;
    private final MedicineRepository medicines;
    private final StaffRepository staff;
    private final HospitalReportingContext reportingContext;

    public ReportService(AccessContext access, InvoiceRepository invoices, LabOrderRepository labOrders,
                         MedicineRepository medicines, StaffRepository staff,
                         HospitalReportingContext reportingContext) {
        this.access = access;
        this.invoices = invoices;
        this.labOrders = labOrders;
        this.medicines = medicines;
        this.staff = staff;
        this.reportingContext = reportingContext;
    }

    public ReportDtos.Summary summary(LocalDate from, LocalDate to) {
        access.requireAnyRole(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.ACCOUNTS);
        ZoneId zone = reportingContext.zoneId();
        DateRange range = range(from, to, zone);
        long hospitalId = access.hospitalId();
        long revenue = invoices.sumPaymentAmountsBetween(hospitalId, range.start(), range.end());
        long invoiceCount = invoices.countByHospitalIdAndDeletedFalseAndCreatedAtGreaterThanEqualAndCreatedAtLessThan(
                hospitalId, range.start(), range.end());
        return new ReportDtos.Summary(range.from(), range.to(), invoiceCount, revenue,
                invoices.sumCurrentOutstanding(hospitalId), stockAlerts(hospitalId, range.today()).size(),
                labOrders.countByHospitalIdAndDeletedFalseAndStatusIn(hospitalId, OPEN_LAB_STATUSES),
                staff.countByHospitalIdAndActiveTrueAndDeletedFalse(hospitalId));
    }

    public List<ReportDtos.RevenuePoint> revenue(LocalDate from, LocalDate to) {
        access.requireAnyRole(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.ACCOUNTS);
        ZoneId zone = reportingContext.zoneId();
        DateRange range = range(from, to, zone);
        Map<LocalDate, Long> totals = new HashMap<>();
        for (Payment payment : invoices.paymentsBetween(access.hospitalId(), range.start(), range.end())) {
            LocalDate paidDate = payment.getPaidAt().atZone(zone).toLocalDate();
            totals.merge(paidDate, payment.getAmountPaise(), (left, right) -> Math.addExact(left, right));
        }
        List<ReportDtos.RevenuePoint> result = new ArrayList<>();
        for (LocalDate day = range.from(); !day.isAfter(range.to()); day = day.plusDays(1)) {
            result.add(new ReportDtos.RevenuePoint(day, totals.getOrDefault(day, 0L)));
        }
        return result;
    }

    public List<ReportDtos.StockAlert> stockAlerts() {
        access.requireAnyRole(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.ACCOUNTS);
        ZoneId zone = reportingContext.zoneId();
        return stockAlerts(access.hospitalId(), LocalDate.now(zone));
    }

    private List<ReportDtos.StockAlert> stockAlerts(long hospitalId, LocalDate today) {
        return medicines.findDashboardLowStock(hospitalId, today).stream()
                .map(row -> new ReportDtos.StockAlert(row.getMedicineId(), row.getMedicineName(),
                        Math.toIntExact(Math.min(row.getStockQty(), Integer.MAX_VALUE)), row.getReorderLevel()))
                .toList();
    }

    private static DateRange range(LocalDate from, LocalDate to, ZoneId zone) {
        LocalDate today = LocalDate.now(zone);
        LocalDate end = to == null ? today : to;
        LocalDate start = from == null ? end : from;
        if (start.isAfter(end)) throw BusinessException.invalid("The start date must not be after the end date");
        if (end.equals(LocalDate.MAX) || ChronoUnit.DAYS.between(start, end) > 365) {
            throw BusinessException.invalid("Report date range cannot exceed 366 days");
        }
        return new DateRange(start, end, today, start.atStartOfDay(zone).toInstant(),
                end.plusDays(1).atStartOfDay(zone).toInstant());
    }

    private record DateRange(LocalDate from, LocalDate to, LocalDate today, Instant start, Instant end) {}
}
