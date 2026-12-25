package com.caresync.backend.security;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public final class AuthDtos {
    private AuthDtos() {}
    public record LoginRequest(@NotBlank @Size(max = 64) String username,
                               @NotBlank @Size(max = 256) String password) {
        public boolean isValid() {
            return username != null && !username.isBlank() && username.length() <= 64
                    && password != null && !password.isBlank() && password.length() <= 256;
        }
        @Override public String toString() { return "LoginRequest[credentials=<redacted>]"; }
    }
    public record HospitalLoginRequest(@NotBlank @Size(max = 64) String username,
                                       @NotBlank @Size(max = 256) String password,
                                       // Legacy clients may still send this field. It is deliberately ignored.
                                       @Size(max = 32) String hospitalId) {
        public boolean isValid() {
            return username != null && !username.isBlank() && username.length() <= 64
                    && password != null && !password.isBlank() && password.length() <= 256;
        }
        @Override public String toString() { return "HospitalLoginRequest[credentials=<redacted>]"; }
    }
    public record HospitalIdLoginRequest(@Size(max = 32) String hospitalId,
                                         @NotBlank @Size(max = 64) String username,
                                         @NotBlank @Size(max = 256) String password,
                                         @Size(max = 32) String loginType) {
        public boolean isSuperAdminLogin() {
            return loginType != null && "SUPER_ADMIN".equalsIgnoreCase(loginType.trim());
        }
        public boolean isValid() {
            if (username == null || username.isBlank() || username.length() > 64
                    || password == null || password.isBlank() || password.length() > 256) {
                return false;
            }
            String normalizedType = loginType == null || loginType.isBlank()
                    ? "USER"
                    : loginType.trim().toUpperCase(java.util.Locale.ROOT);
            if (!"USER".equals(normalizedType) && !"SUPER_ADMIN".equals(normalizedType)) {
                return false;
            }
            if ("USER".equals(normalizedType)) {
                String trimmedHospitalId = hospitalId == null ? "" : hospitalId.trim();
                return trimmedHospitalId.matches("[0-9]{12}");
            }
            // Platform SUPER_ADMIN login authenticates with username and password only.
            return true;
        }
        @Override public String toString() { return "HospitalIdLoginRequest[credentials=<redacted>]"; }
    }
    public record RefreshRequest(@NotBlank @Size(max = 128) String refreshToken) {
        public boolean isValid() { return refreshToken != null && !refreshToken.isBlank() && refreshToken.length() <= 128; }
        @Override public String toString() { return "RefreshRequest[refreshToken=<redacted>]"; }
    }
    public record LogoutRequest(@NotBlank @Size(max = 128) String refreshToken) {
        public boolean isValid() { return refreshToken != null && !refreshToken.isBlank() && refreshToken.length() <= 128; }
        @Override public String toString() { return "LogoutRequest[refreshToken=<redacted>]"; }
    }
    public record TokenResponse(String accessToken, String refreshToken, String tokenType,
                                long expiresIn, UserResponse user) {
        @Override public String toString() {
            return "TokenResponse[accessToken=<redacted>, refreshToken=<redacted>, tokenType=" + tokenType
                    + ", expiresIn=" + expiresIn + ", user=" + user + "]";
        }
    }
    public record UserResponse(long id, String username, String fullName, String role, Long hospitalId,
                               java.util.UUID hospitalUuid) {
        public UserResponse(long id, String username, String fullName, String role, Long hospitalId) {
            this(id, username, fullName, role, hospitalId, null);
        }
        @Override public String toString() { return "UserResponse[identity=<redacted>]"; }
    }
    public record ErrorResponse(String error) {}
}
