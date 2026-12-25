
package com.caresync.backend.security;

import java.util.List;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.authentication.UsernamePasswordAuthenticationFilter;
import org.springframework.security.web.header.writers.StaticHeadersWriter;
import org.springframework.web.cors.CorsConfiguration;
import org.springframework.web.cors.CorsConfigurationSource;
import org.springframework.web.cors.UrlBasedCorsConfigurationSource;

import com.caresync.backend.membership.service.MembershipService;
import com.caresync.backend.tenant.TenantContextFilter;
import com.caresync.backend.tenant.TenantContextHolder;

@Configuration
@EnableScheduling
public class SecurityConfiguration {

    @Bean
    CorsConfigurationSource corsConfigurationSource() {

        CorsConfiguration cors = new CorsConfiguration();

        // DEVELOPMENT ONLY:
        // Allow requests from any origin.
        // Origin patterns support credentials with wildcard matching.
        cors.setAllowedOriginPatterns(List.of("*"));

        // Allow all HTTP methods.
        cors.setAllowedMethods(List.of("*"));

        // Allow all request headers.
        cors.setAllowedHeaders(List.of("*"));

        // Preserve support for authenticated requests.
        cors.setAllowCredentials(true);

        UrlBasedCorsConfigurationSource source =
                new UrlBasedCorsConfigurationSource();

        source.registerCorsConfiguration("/**", cors);

        return source;
    }

    @Bean
    PasswordEncoder passwordEncoder() {
        return new BCryptPasswordEncoder(12);
    }

    @Bean
    JwtDecoder jwtDecoder(AccessTokenService accessTokens) {
        return accessTokens.decoder();
    }

    @Bean
    JwtEncoder jwtEncoder(AccessTokenService accessTokens) {
        return accessTokens.encoder();
    }

    @Bean
    UserDetailsService unusedFormAuthentication() {
        return username -> {
            throw new UsernameNotFoundException(
                    "Password authentication is handled by the auth service");
        };
    }

    @Bean
    SecurityFilterChain securityFilterChain(
            HttpSecurity http,
            JwtDecoder decoder,
            AuthService authService,
            MembershipService membershipService,
            TenantContextHolder tenantContextHolder,
            @Qualifier("corsConfigurationSource")
            CorsConfigurationSource corsSource) throws Exception {

        return http

                .csrf(csrf -> csrf.disable())

                .cors(cors -> cors.configurationSource(corsSource))

                .formLogin(form -> form.disable())

                .httpBasic(basic -> basic.disable())

                .sessionManagement(session ->
                        session.sessionCreationPolicy(SessionCreationPolicy.STATELESS))

                .authorizeHttpRequests(auth -> auth

                        // ==========================================
                        // 1. PUBLIC AUTHENTICATION ENDPOINTS
                        // ==========================================

                        .requestMatchers(
                                "/api/auth/login",
                                "/api/auth/hospital-login",
                                "/api/auth/hospital-id-login",
                                "/api/auth/refresh",
                                "/api/auth/logout",
                                "/actuator/health"
                        ).permitAll()

                        // ==========================================
                        // 2. PUBLIC HOSPITAL REGISTRATION
                        // ==========================================

                        .requestMatchers(
                                HttpMethod.POST,
                                "/api/v1/hospital-registrations",
                                "/api/v1/hospital-registrations/complete",
                                "/api/v1/hospital-registrations/hospital",
                                "/api/v1/hospital-registrations/*/super-admin",
                                "/api/v1/platform-access/verify"
                        ).permitAll()

                        .requestMatchers(
                                HttpMethod.GET,
                                "/api/v1/hospitals",
                                "/api/v1/hospitals/lookup/**",
                                "/api/v1/organizations",
                                "/api/v1/organizations/*"
                        ).permitAll()

                        .requestMatchers(HttpMethod.POST, "/api/v1/organizations")
                        .hasAnyAuthority(
                                SecurityRole.SUPER_ADMIN.authority(),
                                SecurityRole.HOSPITAL_SUPER_ADMIN.authority(),
                                SecurityRole.HOSPITAL_ADMIN.authority(),
                                SecurityRole.ADMIN.authority()
                        )

                        // ==========================================
                        // 3. AUTHENTICATED USER PROFILE & SYNC
                        // ==========================================

                        .requestMatchers("/api/auth/me", "/api/sync/status")
                        .hasAnyAuthority(SecurityRole.allAuthorities())

                        // ==========================================
                        // 4. PLATFORM ADMINISTRATION
                        // ==========================================

                        .requestMatchers("/api/v1/platform/**")
                        .hasAuthority(SecurityRole.SUPER_ADMIN.authority())

                        // ==========================================
                        // 5. VERSIONED API ENDPOINTS
                        // ==========================================

                        .requestMatchers("/api/v1/**")
                        .hasAnyAuthority(SecurityRole.operationalAuthorities())

                        // ==========================================
                        // 6. LEGACY PATIENT APIs
                        // ==========================================

                        .requestMatchers("/api/patients/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "DOCTOR",
                                "NURSE",
                                "RECEPTIONIST",
                                "LAB_TECHNICIAN",
                                "PHARMACIST",
                                "ACCOUNTS"
                        )

                        // ==========================================
                        // 7. VISITS
                        // ==========================================

                        .requestMatchers("/api/visits/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "DOCTOR",
                                "NURSE",
                                "RECEPTIONIST",
                                "ACCOUNTS"
                        )

                        // ==========================================
                        // 8. ADMISSIONS
                        // ==========================================

                        .requestMatchers("/api/admissions/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "DOCTOR",
                                "NURSE",
                                "RECEPTIONIST"
                        )

                        .requestMatchers(HttpMethod.POST, "/api/ipd/admissions")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR"
                        )

                        .requestMatchers(HttpMethod.GET,
                                "/api/ipd/admissions",
                                "/api/ipd/admissions/*")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR", "NURSE"
                        )

                        .requestMatchers(HttpMethod.POST,
                                "/api/ipd/admissions/*/transfers")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR", "NURSE"
                        )

                        .requestMatchers(HttpMethod.POST,
                                "/api/ipd/admissions/*/nursing-notes")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR", "NURSE"
                        )

                        .requestMatchers(HttpMethod.POST,
                                "/api/ipd/admissions/*/treatments")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR", "NURSE"
                        )

                        .requestMatchers(HttpMethod.POST,
                                "/api/ipd/admissions/*/discharge")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR"
                        )

                        .requestMatchers(HttpMethod.POST,
                                "/api/ipd/admissions/*/cancel")
                        .hasAnyRole(
                                "ADMIN", "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN", "DOCTOR"
                        )

                        .requestMatchers("/api/ipd/**").denyAll()

                        // ==========================================
                        // 9. PRESCRIPTIONS
                        // ==========================================

                        .requestMatchers("/api/prescriptions/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "DOCTOR"
                        )

                        // ==========================================
                        // 10. STAFF
                        // ==========================================

                        .requestMatchers("/api/staff/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN"
                        )

                        // ==========================================
                        // 11. BILLING
                        // ==========================================

                        .requestMatchers("/api/billing/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "ACCOUNTS"
                        )

                        // ==========================================
                        // 12. PHARMACY
                        // ==========================================

                        .requestMatchers("/api/pharmacy/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "PHARMACIST"
                        )

                        // ==========================================
                        // 13. LABORATORY TEST APIs
                        // ==========================================

                        .requestMatchers(HttpMethod.GET, "/api/lab/tests/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "LAB_TECHNICIAN",
                                "DOCTOR"
                        )

                        .requestMatchers("/api/lab/tests/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "LAB_TECHNICIAN"
                        )

                        // ==========================================
                        // 14. LABORATORY ORDER APIs
                        // ==========================================

                        .requestMatchers(HttpMethod.GET, "/api/lab/orders/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "LAB_TECHNICIAN",
                                "DOCTOR"
                        )

                        .requestMatchers(HttpMethod.POST, "/api/lab/orders")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "DOCTOR"
                        )

                        .requestMatchers("/api/lab/orders/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "LAB_TECHNICIAN"
                        )

                        // ==========================================
                        // 15. REPORTS
                        // ==========================================

                        .requestMatchers("/api/reports/dashboard/stats")
                        .hasAnyRole(
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "ADMIN"
                        )

                        .requestMatchers("/api/reports/**")
                        .hasAnyRole(
                                "ADMIN",
                                "HOSPITAL_SUPER_ADMIN",
                                "HOSPITAL_ADMIN",
                                "ACCOUNTS"
                        )

                        // ==========================================
                        // 16. DENY UNCONFIGURED ENDPOINTS
                        // ==========================================

                        .anyRequest().denyAll()
                )

                // ==========================================
                // SECURITY HEADERS
                // ==========================================

                .headers(headers -> headers
                        .frameOptions(frame -> frame.deny())
                        .addHeaderWriter(
                                new StaticHeadersWriter(
                                        "Content-Security-Policy",
                                        "default-src 'none'; frame-ancestors 'none'; base-uri 'none'"))
                        .addHeaderWriter(
                                new StaticHeadersWriter(
                                        "Referrer-Policy",
                                        "no-referrer"))
                        .addHeaderWriter(
                                new StaticHeadersWriter(
                                        "Permissions-Policy",
                                        "camera=(), microphone=(), geolocation=()"))
                )

                // ==========================================
                // JWT AUTHENTICATION FILTER
                // ==========================================

                .addFilterBefore(
                        new BearerTokenFilter(decoder, authService),
                        UsernamePasswordAuthenticationFilter.class)

                // ==========================================
                // TENANT CONTEXT FILTER
                // ==========================================

                .addFilterAfter(
                        new TenantContextFilter(
                                membershipService,
                                tenantContextHolder),
                        BearerTokenFilter.class)

                // ==========================================
                // EXCEPTION HANDLING
                // ==========================================

                .exceptionHandling(errors -> errors

                        .authenticationEntryPoint(
                                (request, response, exception) -> {
                                    response.setStatus(401);
                                    response.setContentType("application/json");
                                    response.getWriter().write(
                                            "{\"error\":\"Unauthorized\"}");
                                })

                        .accessDeniedHandler(
                                (request, response, exception) -> {
                                    response.setStatus(403);
                                    response.setContentType("application/json");
                                    response.getWriter().write(
                                            "{\"error\":\"Forbidden\"}");
                                })
                )

                .build();
    }
}
