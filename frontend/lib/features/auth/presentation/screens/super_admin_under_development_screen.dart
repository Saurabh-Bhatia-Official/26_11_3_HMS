import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/router/app_routes.dart';

/// Shared, responsive "SUPER_ADMIN – UNDER DEVELOPMENT" presentation used both
/// directly from the Login Type chooser and as the strict landing route for any
/// authenticated `SUPER_ADMIN` session (preventing access to hospital clinical
/// or financial data).
class SuperAdminUnderDevelopmentContent extends StatelessWidget {
  const SuperAdminUnderDevelopmentContent({
    super.key,
    required this.onReturnToLogin,
    this.buttonLabel = 'Return to Login',
    this.embedded = false,
  });

  final VoidCallback onReturnToLogin;
  final String buttonLabel;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    const plannedCapabilities = [
      (
        icon: Icons.domain_add_outlined,
        title: 'Hospital Registration Management',
        description:
            'Review incoming hospital onboarding requests and registration lifecycle.',
      ),
      (
        icon: Icons.fact_check_outlined,
        title: 'Hospital Approval & Rejection',
        description:
            'Approve or reject hospital registrations through platform-level APIs.',
      ),
      (
        icon: Icons.admin_panel_settings_outlined,
        title: 'Platform-Level Administration',
        description:
            'Monitor platform hospital status without accessing clinical or financial data.',
      ),
    ];

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // CareSync Branding
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Image.asset(
                'assets/images/caresync_logo.png',
                width: 32,
                height: 32,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Icon(
                  Icons.local_hospital_rounded,
                  size: 32,
                  color: colorScheme.primary,
                ),
              ),
            ),
            const Gap(12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CareSync HMS',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0E3B6C),
                  ),
                ),
                Text(
                  'Platform Administrator Portal',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
        const Gap(24),

        // Status Indicator Badge
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.amber.shade400),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.construction_rounded,
                  size: 16,
                  color: Colors.amber.shade900,
                ),
                const Gap(8),
                Text(
                  'IN DEVELOPMENT',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: Colors.amber.shade900,
                  ),
                ),
              ],
            ),
          ),
        ),
        const Gap(16),

        // Admin Icon & Heading
        Center(
          child: CircleAvatar(
            radius: 34,
            backgroundColor: const Color(0xFF0E3B6C).withValues(alpha: 0.1),
            child: const Icon(
              Icons.admin_panel_settings_rounded,
              size: 36,
              color: Color(0xFF0E3B6C),
            ),
          ),
        ),
        const Gap(16),
        Text(
          'SUPER_ADMIN – UNDER DEVELOPMENT',
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0E3B6C),
          ),
        ),
        const Gap(6),
        Text(
          'Role: Platform Administrator',
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const Gap(16),

        // Required Notice Message
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Text(
            'Platform Super Admin functionality is currently under development. '
            'Hospital registration management and platform administration features '
            'will be available in a future release.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
        ),
        const Gap(18),

        // Planned Platform Capabilities
        for (final item in plannedCapabilities) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(item.icon, size: 20, color: const Color(0xFF0E3B6C)),
                const Gap(12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      const Gap(2),
                      Text(
                        item.description,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Gap(10),
        ],

        // Strict Access Boundary Notice
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.blue.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.blue.shade200),
          ),
          child: Row(
            children: [
              Icon(Icons.shield_outlined,
                  size: 18, color: Colors.blue.shade800),
              const Gap(10),
              Expanded(
                child: Text(
                  'Platform Super Admin accounts do not have direct access to '
                  'hospital patient, clinical, or financial records. Individual '
                  'hospital owners should sign in via Normal Login as '
                  'HOSPITAL_SUPER_ADMIN.',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.blue.shade900,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Gap(22),

        // Return Action
        FilledButton.icon(
          onPressed: onReturnToLogin,
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
          label: Text(buttonLabel),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0E3B6C),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );

    if (embedded) return content;

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: content,
      ),
    );
  }
}

/// Full-page route destination for `SUPER_ADMIN` sessions. Kept strictly outside
/// [AppShell] so no hospital clinical or financial navigation is ever exposed.
class SuperAdminUnderDevelopmentScreen extends ConsumerWidget {
  const SuperAdminUnderDevelopmentScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isAuthenticated = ref.watch(sessionProvider).isAuthenticated;

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: SuperAdminUnderDevelopmentContent(
                buttonLabel: isAuthenticated
                    ? 'Sign Out & Return to Login'
                    : 'Return to Login',
                onReturnToLogin: () {
                  if (isAuthenticated) {
                    ref.read(sessionProvider.notifier).logout();
                  }
                  context.go(AppRoutes.login);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
