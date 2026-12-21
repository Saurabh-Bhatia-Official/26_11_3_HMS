package com.caresync.backend.tenant;

import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.security.BearerTokenFilter;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;

import java.io.IOException;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.mockito.Mockito.never;

class TenantContextFilterTests {
    @AfterEach
    void clearSecurityContext() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void requestContextIsClearedWhenDownstreamThrows() throws Exception {
        MembershipService memberships = mock(MembershipService.class);
        TenantContextHolder holder = new TenantContextHolder();
        TenantContext expected = new TenantContext(5L, UUID.randomUUID(), UUID.randomUUID(),
                123456789012L, MembershipRole.DOCTOR);
        when(memberships.resolveActiveContext(5L)).thenReturn(Optional.of(expected));
        var principal = new BearerTokenFilter.AuthPrincipal(5L, "doctor", "Doctor", "DOCTOR", expected.hospitalId());
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(principal, null, List.of()));

        TenantContextFilter filter = new TenantContextFilter(memberships, holder);
        jakarta.servlet.http.HttpServletRequest request = mock(jakarta.servlet.http.HttpServletRequest.class);
        jakarta.servlet.http.HttpServletResponse response = mock(jakarta.servlet.http.HttpServletResponse.class);
        jakarta.servlet.FilterChain chain = (req, res) -> {
            if (holder.get() != expected) throw new AssertionError("Tenant was not bound for this request");
            throw new IOException("simulated downstream failure");
        };

        org.junit.jupiter.api.Assertions.assertThrows(IOException.class,
                () -> filter.doFilter(request, response, chain));
        assertNull(holder.get());
    }

    @Test
    void contextIsClearedAfterSuccessAndReboundForTheNextPrincipal() throws Exception {
        MembershipService memberships = mock(MembershipService.class);
        TenantContextHolder holder = new TenantContextHolder();
        TenantContext first = new TenantContext(5L, UUID.randomUUID(), UUID.randomUUID(),
                123456789012L, MembershipRole.DOCTOR);
        TenantContext second = new TenantContext(6L, UUID.randomUUID(), UUID.randomUUID(),
                123456789013L, MembershipRole.NURSE);
        when(memberships.resolveActiveContext(5L)).thenReturn(Optional.of(first));
        when(memberships.resolveActiveContext(6L)).thenReturn(Optional.of(second));
        TenantContextFilter filter = new TenantContextFilter(memberships, holder);

        authenticate(5L, "doctor", "DOCTOR", first.hospitalId());
        filter.doFilter(new org.springframework.mock.web.MockHttpServletRequest(),
                new org.springframework.mock.web.MockHttpServletResponse(),
                (request, response) -> assertSame(first, holder.get()));
        assertNull(holder.get());

        authenticate(6L, "nurse", "NURSE", second.hospitalId());
        filter.doFilter(new org.springframework.mock.web.MockHttpServletRequest(),
                new org.springframework.mock.web.MockHttpServletResponse(),
                (request, response) -> assertSame(second, holder.get()));
        assertNull(holder.get());
    }

    @Test
    void missingMembershipRejectsRequestAndClearsContextBeforeDownstream() throws Exception {
        MembershipService memberships = mock(MembershipService.class);
        TenantContextHolder holder = new TenantContextHolder();
        when(memberships.resolveActiveContext(5L)).thenReturn(Optional.empty());
        authenticate(5L, "legacy-user", "DOCTOR", 123456789012L);
        var response = new org.springframework.mock.web.MockHttpServletResponse();
        var chain = mock(jakarta.servlet.FilterChain.class);

        new TenantContextFilter(memberships, holder).doFilter(
                new org.springframework.mock.web.MockHttpServletRequest(), response, chain);

        org.junit.jupiter.api.Assertions.assertEquals(403, response.getStatus());
        assertNull(holder.get());
        verify(chain, never()).doFilter(org.mockito.ArgumentMatchers.any(), org.mockito.ArgumentMatchers.any());
    }

    private static void authenticate(long accountId, String username, String role, long hospitalId) {
        var principal = new BearerTokenFilter.AuthPrincipal(accountId, username, username, role, hospitalId);
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(principal, null, List.of()));
    }
}
