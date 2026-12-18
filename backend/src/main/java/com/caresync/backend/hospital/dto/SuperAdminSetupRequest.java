package com.caresync.backend.hospital.dto;

import java.util.List;

import com.caresync.backend.membership.entity.MembershipRole;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

/** One-time setup request for the initial Hospital Super Admin and optional starter role accounts. */
public record SuperAdminSetupRequest(
        @NotBlank @Size(max = 128) String setupToken,
        @NotBlank @Pattern(regexp = "[A-Za-z0-9._-]{3,64}") String adminUsername,
        @NotBlank @Size(min = 12, max = 72) String adminPassword,
        @NotBlank @Size(max = 160) String adminFullName,
        @Size(min = 4, max = 4) List<@Valid InitialRoleAccount> roleAccounts) {

    public SuperAdminSetupRequest {
        roleAccounts = roleAccounts == null ? List.of() : List.copyOf(roleAccounts);
    }

    public record InitialRoleAccount(
            @NotBlank @Pattern(regexp = "[A-Za-z0-9._-]{3,64}") String username,
            @NotBlank @Size(min = 12, max = 72) String password,
            @NotNull MembershipRole role) {
        @Override public String toString() { return "InitialRoleAccount[credentials=<redacted>, role=" + role + "]"; }
    }

    @Override public String toString() {
        return "SuperAdminSetupRequest[credentials=<redacted>, roleAccountCount=" + roleAccounts.size() + "]";
    }
}
