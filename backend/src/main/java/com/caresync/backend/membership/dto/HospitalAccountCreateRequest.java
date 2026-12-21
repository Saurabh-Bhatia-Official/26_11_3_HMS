package com.caresync.backend.membership.dto;

import com.caresync.backend.membership.entity.MembershipRole;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

/** Credentials and role for one hospital-scoped account. Password is never returned. */
public record HospitalAccountCreateRequest(
        @NotBlank @Size(max = 64) String username,
        @NotBlank @Size(max = 72) String password,
        @NotBlank @Size(max = 160) String fullName,
        @NotNull MembershipRole role) {
}
