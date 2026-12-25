package com.caresync.backend.security;

import static org.junit.jupiter.api.Assertions.assertEquals;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import org.springframework.security.crypto.password.PasswordEncoder;

import com.caresync.backend.platform.repository.PlatformAuditLogRepository;

class AuthAccountBootstrapTests {

    @Test
    void blankConfigurationNeverSeedsDemoAccounts() {
        AuthAccountRepository accounts = mock(AuthAccountRepository.class);
        PlatformAuditLogRepository auditLogs =
                mock(PlatformAuditLogRepository.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);

        when(accounts.existsByRoleAndHospitalIdIsNull("SUPER_ADMIN"))
                .thenReturn(false);

        AuthAccountBootstrap bootstrap = new AuthAccountBootstrap(
                accounts, auditLogs, encoder,
                "", "", "Platform Administrator", "", false
        );

        bootstrap.run();

        verify(accounts, never()).saveAndFlush(any(AuthAccount.class));
        verify(auditLogs, never()).save(any());
    }

    @Test
    void explicitBootstrapCreatesOnlyConfiguredPlatformAccount() {
        AuthAccountRepository accounts = mock(AuthAccountRepository.class);
        PlatformAuditLogRepository auditLogs =
                mock(PlatformAuditLogRepository.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);

        when(accounts.existsByRoleAndHospitalIdIsNull("SUPER_ADMIN"))
                .thenReturn(false);
        when(accounts.existsByUsername("configured-platform-user"))
                .thenReturn(false);
        when(encoder.encode("configured-secret-value"))
                .thenReturn("encoded-value");

        AuthAccount savedAccount = mock(AuthAccount.class);
        when(accounts.saveAndFlush(any(AuthAccount.class)))
                .thenReturn(savedAccount);
        when(savedAccount.getId()).thenReturn(1L);

        AuthAccountBootstrap bootstrap = new AuthAccountBootstrap(
                accounts, auditLogs, encoder,
                "configured-platform-user",
                "configured-secret-value",
                "Configured Platform Admin",
                "", true
        );

        bootstrap.run();

        ArgumentCaptor<AuthAccount> captor =
        ArgumentCaptor.forClass(AuthAccount.class);

        verify(accounts).saveAndFlush(captor.capture());

        assertEquals(
                "Configured Platform Admin",
                captor.getValue().getFullName()
        );
        verify(auditLogs).save(any());
    }

    @Test
    void hospitalBootstrapWithoutMembershipFlowFailsClosed() {
        AuthAccountRepository accounts = mock(AuthAccountRepository.class);
        PlatformAuditLogRepository auditLogs =
                mock(PlatformAuditLogRepository.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);

        when(accounts.existsByRoleAndHospitalIdIsNull("SUPER_ADMIN"))
                .thenReturn(false);

        AuthAccountBootstrap bootstrap = new AuthAccountBootstrap(
                accounts, auditLogs, encoder,
                "configured-user",
                "configured-secret-value",
                "Hospital Admin",
                "123456789012",
                true
        );

        org.junit.jupiter.api.Assertions.assertThrows(
                IllegalStateException.class,
                bootstrap::run
        );

        verify(accounts, never()).saveAndFlush(any(AuthAccount.class));
        verify(auditLogs, never()).save(any());
    }
}