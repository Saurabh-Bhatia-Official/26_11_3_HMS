package com.caresync.backend.reports.controller;

import com.caresync.backend.reports.dto.ReportDtos;
import com.caresync.backend.reports.service.ReportService;
import com.caresync.backend.reports.service.HospitalDashboardService;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDate;
import java.util.List;

@RestController
@RequestMapping("/api/reports")
public class ReportController {
    private final ReportService service;
    private final HospitalDashboardService dashboardService;

    public ReportController(ReportService service, HospitalDashboardService dashboardService) {
        this.service = service;
        this.dashboardService = dashboardService;
    }

    @GetMapping("/dashboard/stats")
    public ReportDtos.DashboardStats dashboardStats(
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate date) {
        return dashboardService.dashboard(date);
    }

    @GetMapping("/summary")
    public ReportDtos.Summary summary(@RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE)
                                      LocalDate from,
                                      @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE)
                                      LocalDate to) {
        return service.summary(from, to);
    }

    @GetMapping("/revenue")
    public List<ReportDtos.RevenuePoint> revenue(
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate from,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate to) {
        return service.revenue(from, to);
    }

    @GetMapping("/stock-alerts")
    public List<ReportDtos.StockAlert> stockAlerts() { return service.stockAlerts(); }
}
