package com.caresync.backend.common;

import com.caresync.backend.security.BearerTokenFilter;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.tenant.TenantContext;
import com.caresync.backend.tenant.TenantContextHolder;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Component;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

@Component
public class AccessContext {
    private final TenantContextHolder tenantContextHolder;

    public AccessContext(TenantContextHolder tenantContextHolder) {
        this.tenantContextHolder = tenantContextHolder;
    }

    public long hospitalId() {
        BearerTokenFilter.AuthPrincipal principal = principal();
        TenantContext tenant = tenantContextHolder.get();
        if (tenant == null || !tenant.matches(principal.userId(), principal.hospitalId(), principal.role())) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Active Hospital membership required");
        }
        return principal.hospitalId();
    }

    public long userId() {
        return principal().userId();
    }

    public void requireAnyRole(MembershipRole... allowedRoles) {
        TenantContext tenant = tenantContextHolder.get();
        hospitalId();
        if (tenant == null || java.util.Arrays.stream(allowedRoles)
                .noneMatch(role -> role == tenant.membershipRole())) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Hospital role is not permitted for this operation");
        }
    }

    private BearerTokenFilter.AuthPrincipal principal() {
        Authentication authentication = SecurityContextHolder.getContext().getAuthentication();
        if (authentication == null || !(authentication.getPrincipal() instanceof BearerTokenFilter.AuthPrincipal principal)) {
            throw new AccessDeniedException("Authentication is required");
        }
        return principal;
    }
}
