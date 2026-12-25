package com.caresync.backend.platform.controller;

import com.caresync.backend.hospital.service.PublicHospitalRegistrationRateLimiter;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.springframework.web.servlet.HandlerInterceptor;

import java.io.IOException;
import java.time.Clock;
import java.time.Duration;

/**
 * Per-IP rate limiter for Stage 1 Developer Access Verification.
 * Uses request.getRemoteAddr() directly (does NOT trust arbitrary X-Forwarded-For headers).
 * Complements the existing 5-failure / 15-minute account-level lockout.
 */
@Component
public class DeveloperAccessRateLimitInterceptor implements HandlerInterceptor {
    private static final String ERROR_BODY =
            "{\"error\":\"Too many developer verification requests. Try again later.\",\"errorCode\":\"DEV_ACCESS_RATE_LIMITED\"}";
    private static final String VERIFY_PATH = "/api/v1/platform-access/verify";

    private final PublicHospitalRegistrationRateLimiter limiter;

    public DeveloperAccessRateLimitInterceptor(
            @Value("${caresync.dev-access.rate-limit.max-attempts:10}") int maxRequests,
            @Value("${caresync.dev-access.rate-limit.window:PT15M}") Duration window) {
        this.limiter = new PublicHospitalRegistrationRateLimiter(maxRequests, window, Clock.systemUTC(), 10_000);
    }

    @Override
    public boolean preHandle(HttpServletRequest request, HttpServletResponse response, Object handler)
            throws IOException {
        if (!"POST".equalsIgnoreCase(request.getMethod()) || !VERIFY_PATH.equals(request.getServletPath())) {
            return true;
        }
        // Intentionally ignore spoofable X-Forwarded-For unless configured behind a trusted proxy.
        if (limiter.tryAcquire(request.getRemoteAddr())) {
            return true;
        }
        response.setStatus(429);
        response.setContentType("application/json");
        response.setCharacterEncoding("UTF-8");
        response.getWriter().write(ERROR_BODY);
        return false;
    }
}
