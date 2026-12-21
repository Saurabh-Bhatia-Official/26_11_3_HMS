package com.caresync.backend.facility.service;

import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import org.junit.jupiter.api.Test;
import org.springframework.web.server.ResponseStatusException;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

class FacilityTenantAccessTests {
    private FacilityTenantAccess access(MembershipRole role, long hospitalId) {
        TenantContextHolder holder = new TenantContextHolder();
        holder.bind(new TenantContext(7L, UUID.randomUUID(), UUID.randomUUID(), hospitalId, role));
        return new FacilityTenantAccess(holder);
    }

    @Test
    void hospitalAdministratorMayAccessOwnFacilities() {
        assertEquals(123456789012L, access(MembershipRole.HOSPITAL_ADMIN, 123456789012L)
                .requireAdministrator(123456789012L));
        assertEquals(123456789012L, access(MembershipRole.HOSPITAL_SUPER_ADMIN, 123456789012L)
                .requireAdministrator(123456789012L));
    }

    @Test
    void wrongTenantAndNonAdministratorAreDenied() {
        assertThrows(ResponseStatusException.class,
                () -> access(MembershipRole.ADMIN, 123456789012L).requireAdministrator(123456789013L));
        assertThrows(ResponseStatusException.class,
                () -> access(MembershipRole.DOCTOR, 123456789012L).requireAdministrator(123456789012L));
    }

    @Test
    void clinicalAndFrontDeskRolesMayReadOwnHospitalFacilities() {
        assertEquals(123456789012L, access(MembershipRole.DOCTOR, 123456789012L)
                .requireReader(123456789012L));
        assertEquals(123456789012L, access(MembershipRole.NURSE, 123456789012L)
                .requireReader(123456789012L));
        assertEquals(123456789012L, access(MembershipRole.RECEPTIONIST, 123456789012L)
                .requireReader(123456789012L));
        assertEquals(123456789012L, access(MembershipRole.STAFF, 123456789012L)
                .requireReader(123456789012L));
        assertEquals(123456789012L, access(MembershipRole.HOSPITAL_ADMIN, 123456789012L)
                .requireReader(123456789012L));
    }

    @Test
    void unrelatedRolesAndWrongTenantCannotReadFacilities() {
        assertThrows(ResponseStatusException.class,
                () -> access(MembershipRole.DOCTOR, 123456789012L).requireReader(123456789013L));
        assertThrows(ResponseStatusException.class,
                () -> access(MembershipRole.PHARMACIST, 123456789012L).requireReader(123456789012L));
        assertThrows(ResponseStatusException.class,
                () -> access(MembershipRole.LAB_TECHNICIAN, 123456789012L).requireReader(123456789012L));
    }
}
