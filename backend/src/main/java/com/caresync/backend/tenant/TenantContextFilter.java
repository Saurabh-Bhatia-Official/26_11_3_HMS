package com.caresync.backend.tenant;

import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.security.BearerTokenFilter;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;

public class TenantContextFilter extends OncePerRequestFilter {
    private final MembershipService memberships;
    private final TenantContextHolder contextHolder;

    public TenantContextFilter(MembershipService memberships, TenantContextHolder contextHolder) {
        this.memberships = memberships;
        this.contextHolder = contextHolder;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        contextHolder.bind(null);
        try {
            Authentication authentication = SecurityContextHolder.getContext().getAuthentication();
            if (authentication != null && authentication.getPrincipal() instanceof BearerTokenFilter.AuthPrincipal principal
                    && !"SUPER_ADMIN".equals(principal.role())) {
                memberships.resolveActiveContext(principal.userId()).ifPresent(contextHolder::bind);
                TenantContext resolved = contextHolder.get();
                if (resolved == null
                        || (principal.hospitalId() != null && principal.hospitalId() != resolved.hospitalId())
                        || (principal.hospitalUuid() != null && !principal.hospitalUuid().equals(resolved.hospitalUuid()))
                        || (principal.membershipId() != null && !principal.membershipId().equals(resolved.membershipId()))) {
                    contextHolder.bind(null);
                    response.setStatus(HttpStatus.FORBIDDEN.value());
                    response.setContentType("application/json");
                    response.getWriter().write("{\"error\":\"Active Hospital membership required\"}");
                    return;
                }
            } else if (authentication != null
                    && authentication.getPrincipal() instanceof BearerTokenFilter.AuthPrincipal principal
                    && "SUPER_ADMIN".equals(principal.role())
                    && !isPlatformOrPublicEndpoint(request)) {
                response.setStatus(HttpStatus.FORBIDDEN.value());
                response.setContentType("application/json");
                response.getWriter().write("{\"error\":\"Platform administrators cannot access Hospital business data\"}");
                return;
            }
            chain.doFilter(request, response);
        } finally {
            contextHolder.bind(null);
        }
    }

    private boolean isPlatformOrPublicEndpoint(HttpServletRequest request) {
        String path = request.getRequestURI();
        return path.startsWith(request.getContextPath() + "/api/v1/platform/")
                || path.equals(request.getContextPath() + "/api/auth/me")
                || path.equals(request.getContextPath() + "/api/sync/status")
                || (HttpMethod.GET.matches(request.getMethod())
                    && (path.equals(request.getContextPath() + "/api/v1/hospitals")
                        || path.startsWith(request.getContextPath() + "/api/v1/hospitals/lookup/")
                        || path.equals(request.getContextPath() + "/api/v1/organizations")
                        || path.startsWith(request.getContextPath() + "/api/v1/organizations/")))
                || (HttpMethod.POST.matches(request.getMethod())
                    && (path.equals(request.getContextPath() + "/api/v1/hospital-registrations")
                        || path.startsWith(request.getContextPath() + "/api/v1/hospital-registrations/")
                        || path.equals(request.getContextPath() + "/api/v1/organizations")
                        || path.equals(request.getContextPath() + "/api/v1/platform-access/verify")));
    }
}
