package com.caresync.backend.common;

import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.security.BearerTokenFilter;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

class AccessContextTests {
    @AfterEach
    void clearAuthentication() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void rejectsTenantContextsMissingMembershipOrCanonicalHospitalIdentity() {
        long hospitalId = 123_456_789_012L;
        var principal = new BearerTokenFilter.AuthPrincipal(17L, "tenant-user", "Tenant User", "DOCTOR", hospitalId);
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(principal, null, List.of()));

        TenantContextHolder missingMembership = new TenantContextHolder();
        missingMembership.bind(new TenantContext(17L, null, UUID.randomUUID(), hospitalId, MembershipRole.DOCTOR));
        assertForbidden(new AccessContext(missingMembership));

        TenantContextHolder missingHospitalUuid = new TenantContextHolder();
        missingHospitalUuid.bind(new TenantContext(17L, UUID.randomUUID(), null, hospitalId, MembershipRole.DOCTOR));
        assertForbidden(new AccessContext(missingHospitalUuid));

        TenantContextHolder missingRole = new TenantContextHolder();
        missingRole.bind(new TenantContext(17L, UUID.randomUUID(), UUID.randomUUID(), hospitalId, null));
        assertForbidden(new AccessContext(missingRole));
    }

    @Test
    void acceptsOnlyTenantMatchingAuthenticatedPrincipal() {
        long hospitalId = 123_456_789_012L;
        var principal = new BearerTokenFilter.AuthPrincipal(17L, "tenant-user", "Tenant User", "DOCTOR", hospitalId);
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(principal, null, List.of()));
        TenantContextHolder holder = new TenantContextHolder();
        holder.bind(new TenantContext(17L, UUID.randomUUID(), UUID.randomUUID(), hospitalId, MembershipRole.DOCTOR));

        assertEquals(hospitalId, new AccessContext(holder).hospitalId());

        holder.bind(new TenantContext(18L, UUID.randomUUID(), UUID.randomUUID(), hospitalId, MembershipRole.DOCTOR));
        assertForbidden(new AccessContext(holder));

        holder.bind(new TenantContext(17L, UUID.randomUUID(), UUID.randomUUID(), hospitalId, MembershipRole.NURSE));
        assertForbidden(new AccessContext(holder));
    }

    private static void assertForbidden(AccessContext access) {
        ResponseStatusException exception = assertThrows(ResponseStatusException.class, access::hospitalId);
        assertEquals(HttpStatus.FORBIDDEN, exception.getStatusCode());
    }
}
