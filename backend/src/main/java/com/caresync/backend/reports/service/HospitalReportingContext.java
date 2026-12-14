package com.caresync.backend.reports.service;

import java.time.DateTimeException;
import java.time.ZoneId;
import java.util.UUID;

import org.springframework.stereotype.Component;

import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;

/** Resolves report dates from the authenticated hospital's configured time zone. */
@Component
public class HospitalReportingContext {
    private final AccessContext access;
    private final TenantContextHolder tenantContext;
    private final HospitalRepository hospitals;

    public HospitalReportingContext(AccessContext access, TenantContextHolder tenantContext,
                                    HospitalRepository hospitals) {
        this.access = access;
        this.tenantContext = tenantContext;
        this.hospitals = hospitals;
    }

    public UUID hospitalUuid() {
        access.hospitalId();
        return tenantContext.require().hospitalUuid();
    }

    public ZoneId zoneId() {
        TenantContext tenant = tenantContext.require();
        access.hospitalId();
        Hospital hospital = hospitals.findById(tenant.hospitalUuid())
                .orElseThrow(() -> BusinessException.notFound("Hospital"));
        String configuredZone = hospital.getTimeZone();
        if (configuredZone == null || configuredZone.isBlank()) {
            throw BusinessException.conflict("Configure the hospital time zone before requesting date-based reports");
        }
        try {
            ZoneId zone = ZoneId.of(configuredZone);
            if (!"UTC".equals(configuredZone) && !ZoneId.getAvailableZoneIds().contains(configuredZone)) {
                throw new DateTimeException("Not an IANA time zone");
            }
            return zone;
        } catch (DateTimeException invalidZone) {
            throw BusinessException.conflict("The configured hospital time zone is invalid");
        }
    }
}
