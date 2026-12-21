package com.caresync.backend.facility.service;

import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

import java.util.EnumSet;
import java.util.Set;

@Component
public class FacilityTenantAccess {
    private static final Set<MembershipRole> ADMIN_ROLES = EnumSet.of(
            MembershipRole.HOSPITAL_SUPER_ADMIN,
            MembershipRole.HOSPITAL_ADMIN,
            MembershipRole.ADMIN
    );

    private static final Set<MembershipRole> READER_ROLES = EnumSet.of(
            MembershipRole.HOSPITAL_SUPER_ADMIN,
            MembershipRole.HOSPITAL_ADMIN,
            MembershipRole.ADMIN,
            MembershipRole.DOCTOR,
            MembershipRole.NURSE,
            MembershipRole.RECEPTIONIST,
            MembershipRole.ACCOUNTS,
            MembershipRole.STAFF
    );

    private final TenantContextHolder tenantContextHolder;

    public FacilityTenantAccess(TenantContextHolder tenantContextHolder) {
        this.tenantContextHolder = tenantContextHolder;
    }

    public long requireAdministrator(long requestedHospitalId) {
        TenantContext tenant = requireMembership(requestedHospitalId);
        if (!ADMIN_ROLES.contains(tenant.membershipRole())) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital administrator role required");
        }
        return tenant.hospitalId();
    }

    public long requireReader(long requestedHospitalId) {
        TenantContext tenant = requireMembership(requestedHospitalId);
        if (!READER_ROLES.contains(tenant.membershipRole())) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Role is not permitted to view hospital facilities");
        }
        return tenant.hospitalId();
    }

    private TenantContext requireMembership(long requestedHospitalId) {
        TenantContext tenant = tenantContextHolder.get();
        if (tenant == null || !tenant.belongsToHospital(requestedHospitalId)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Active Hospital membership required");
        }
        return tenant;
    }
}
