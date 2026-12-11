package com.caresync.backend.facility.service;

import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

@Component
public class FacilityTenantAccess {
    private final TenantContextHolder tenantContextHolder;

    public FacilityTenantAccess(TenantContextHolder tenantContextHolder) {
        this.tenantContextHolder = tenantContextHolder;
    }

    public long requireAdministrator(long requestedHospitalId) {
        TenantContext tenant = tenantContextHolder.get();
        if (tenant == null || !tenant.belongsToHospital(requestedHospitalId)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Active Hospital membership required");
        }
        MembershipRole role = tenant.membershipRole();
        if (role != MembershipRole.HOSPITAL_SUPER_ADMIN
                && role != MembershipRole.HOSPITAL_ADMIN
                && role != MembershipRole.ADMIN) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital administrator role required");
        }
        return tenant.hospitalId();
    }
}
