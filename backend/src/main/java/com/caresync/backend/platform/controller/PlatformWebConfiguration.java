package com.caresync.backend.platform.controller;

import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.InterceptorRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

@Configuration(proxyBeanMethods = false)
public class PlatformWebConfiguration implements WebMvcConfigurer {
    private final DeveloperAccessRateLimitInterceptor developerAccessRateLimit;

    public PlatformWebConfiguration(DeveloperAccessRateLimitInterceptor developerAccessRateLimit) {
        this.developerAccessRateLimit = developerAccessRateLimit;
    }

    @Override
    public void addInterceptors(InterceptorRegistry registry) {
        registry.addInterceptor(developerAccessRateLimit)
                .addPathPatterns("/api/v1/platform-access/verify");
    }
}
