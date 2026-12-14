package com.caresync.backend.security;

import org.junit.jupiter.api.Test;
import org.springframework.security.crypto.password.PasswordEncoder;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class AuthAccountBootstrapTests {
    @Test
    void blankConfigurationNeverSeedsDemoAccounts() {
        AuthAccountRepository accounts = mock(AuthAccountRepository.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);
        when(accounts.count()).thenReturn(0L);

        new AuthAccountBootstrap(accounts, encoder, "", "", "Platform Administrator", "", false).run();

        verify(accounts, never()).save(any(AuthAccount.class));
    }

    @Test
    void explicitBootstrapCreatesOnlyConfiguredPlatformAccount() {
        AuthAccountRepository accounts = mock(AuthAccountRepository.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);
        when(accounts.count()).thenReturn(0L);
        when(encoder.encode("configured-secret-value")).thenReturn("encoded-value");

        new AuthAccountBootstrap(accounts, encoder, "configured-platform-user", "configured-secret-value",
                "Configured Platform Admin", "", true).run();

        verify(accounts).save(any(AuthAccount.class));
    }

    @Test
    void hospitalBootstrapWithoutMembershipFlowFailsClosed() {
        AuthAccountRepository accounts = mock(AuthAccountRepository.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);
        when(accounts.count()).thenReturn(0L);

        org.junit.jupiter.api.Assertions.assertThrows(IllegalStateException.class,
                () -> new AuthAccountBootstrap(accounts, encoder, "configured-user", "configured-secret-value",
                        "Hospital Admin", "123456789012", true).run());
        verify(accounts, never()).save(any(AuthAccount.class));
    }
}
