import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/cache/tenant_cache.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/widgets/hospital_identity_card.dart';
import 'package:hospital_management/data/remote/online_clinical_api.dart';

const _appointmentStatuses = [
  'SCHEDULED',
  'CONFIRMED',
  'CHECKED_IN',
  'IN_PROGRESS',
  'COMPLETED',
  'CANCELLED',
  'NO_SHOW',
];

final onlineHospitalDashboardStatsProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(onlineHospitalSessionProvider);
  final hospitalKey = ref.watch(activeHospitalKeyProvider);
  if (!session.isAuthenticated ||
      !TenantScope.isScopedHospitalKey(hospitalKey)) {
    throw const OnlineApiException(
        'Sign in to your Hospital account to view dashboard statistics.',
        statusCode: 401);
  }
  if (!_canReadDashboard(session.user?.role)) {
    throw const OnlineApiException(
        'Dashboard statistics are not available for this role.',
        statusCode: 403);
  }
  final scopedKey = hospitalKey!.trim();
  final guard = TenantLiveGuard(ref, scopedKey);

  final now = DateTime.now();
  final date = '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
  final stats =
      await ref.watch(onlineClinicalApiProvider).dashboardStats(date: date);
  guard.assertStillActive(
    'Discarded stale online dashboard statistics after hospital switch.',
  );
  ref.read(tenantCacheCoordinatorProvider).dataCache.putIfCurrent(
        expectedHospitalKey: scopedKey,
        currentHospitalKey: guard.readLatestHospitalKey(),
        key: 'online_hospital_dashboard:$date',
        value: stats,
      );
  return stats;
});

class OnlineHospitalDashboardScreen extends ConsumerWidget {
  const OnlineHospitalDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(onlineHospitalSessionProvider);
    final hospital = session.hospital;
    final user = session.user;
    final colors = Theme.of(context).colorScheme;
    final canReadDashboard = _canReadDashboard(user?.role);
    final dashboard = canReadDashboard
        ? ref.watch(onlineHospitalDashboardStatsProvider)
        : const AsyncData(<String, dynamic>{});

    return Scaffold(
      appBar: AppBar(
        title: Text(hospital?.name ?? 'Hospital dashboard'),
        actions: [
          IconButton(
            tooltip: 'Refresh dashboard and server session',
            onPressed: session.isLoading
                ? null
                : () {
                    ref.invalidate(onlineHospitalDashboardStatsProvider);
                    ref.read(onlineHospitalSessionProvider.notifier).refresh();
                  },
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: () async {
              final serverRevoked = await ref
                  .read(onlineHospitalSessionProvider.notifier)
                  .logout();
              if (!context.mounted) return;
              context.go(AppRoutes.login);
              if (!serverRevoked) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text(
                          'Signed out locally; the server could not confirm token revocation.')),
                );
              }
            },
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: session.isLoading || session.isRestoring
                  ? const Center(child: CircularProgressIndicator())
                  : hospital == null || user == null
                      ? _buildError(context, ref, session.error, colors)
                      : _buildHospitalContent(
                          context,
                          ref,
                          hospital,
                          user,
                          colors,
                          dashboard,
                          canReadDashboard),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHospitalContent(
      BuildContext context,
      WidgetRef ref,
      OnlineHospitalProfile hospital,
      OnlineHospitalUser user,
      ColorScheme colors,
      AsyncValue<Map<String, dynamic>> dashboard,
      bool canReadDashboard) {
    return ListView(
      children: [
        _hospitalProfileCard(context, hospital, user),
        const SizedBox(height: 16),
        if (canReadDashboard) ...[
          Text('Hospital overview',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          dashboard.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => _dashboardError(context, ref, error, colors),
            data: (stats) => _dashboardContent(context, stats, colors),
          ),
        ] else ...[
          const SizedBox(height: 20),
          const Text('Dashboard statistics are not available for this role.'),
        ],
        if (_canOpenClinicalWorkspace(user.role)) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => context.go(AppRoutes.onlineClinical),
            icon: const Icon(Icons.cloud_queue),
            label: const Text('Open online clinical workspace'),
          ),
        ],
      ],
    );
  }

  Widget _hospitalProfileCard(BuildContext context,
      OnlineHospitalProfile hospital, OnlineHospitalUser user) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HospitalIdentityCard(
          hospitalName: hospital.name,
          hospitalId: hospital.hospitalId,
          status: 'APPROVED',
          subtitle: '${hospital.type} · ${hospital.code}',
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Signed in as: ${user.fullName} (${user.username})'),
                Text('Role: ${user.role}'),
                if (hospital.address?.isNotEmpty == true)
                  Text('Address: ${hospital.address}'),
                if (hospital.email?.isNotEmpty == true)
                  Text('Email: ${hospital.email}'),
                if (hospital.phone?.isNotEmpty == true)
                  Text('Phone: ${hospital.phone}'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _dashboardContent(
      BuildContext context, Map<String, dynamic> stats, ColorScheme colors) {
    final recent = _recentAppointments(stats['recentAppointments']);
    final statusSummary = _statusSummary(stats['appointmentStatusSummary']);
    final hasRecords =
        _dashboardCountKeys.any((key) => _count(stats[key]) > 0) ||
            recent.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= 620 ? 3 : 2;
          const spacing = 12.0;
          final width =
              (constraints.maxWidth - spacing * (columns - 1)) / columns;
          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              _metricCard(
                  context, width, 'Total patients', stats['totalPatients']),
              _metricCard(
                  context, width, 'Total doctors', stats['totalDoctors']),
              _metricCard(context, width, 'Total staff', stats['totalStaff']),
              _metricCard(context, width, 'Total appointments',
                  stats['totalAppointments']),
              _metricCard(context, width, "Today's appointments",
                  stats['todayAppointments']),
              _metricCard(context, width, 'Pending appointments',
                  stats['pendingAppointments']),
            ],
          );
        }),
        if (!hasRecords) ...[
          const SizedBox(height: 16),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No hospital dashboard records are available yet.'),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text('Recent appointments',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: recent.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No recent appointments.'),
                )
              : Column(
                  children: [
                    for (var i = 0; i < recent.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _recentAppointmentTile(context, recent[i]),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 20),
        Text('Appointment status summary',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              for (var i = 0; i < _appointmentStatuses.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  dense: true,
                  title: Text(_statusLabel(_appointmentStatuses[i])),
                  trailing: Text('${statusSummary[_appointmentStatuses[i]]}'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _metricCard(
      BuildContext context, double width, String label, dynamic value) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 8),
              Text('${_count(value)}',
                  style: Theme.of(context).textTheme.headlineMedium),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recentAppointmentTile(
      BuildContext context, Map<String, dynamic> appointment) {
    final startsAt =
        DateTime.tryParse(appointment['startsAt']?.toString() ?? '');
    final dateLabel = startsAt == null
        ? 'Date unavailable'
        : '${MaterialLocalizations.of(context).formatShortDate(startsAt.toLocal())} · '
            '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(startsAt.toLocal()))}';
    final status = appointment['status']?.toString() ?? 'UNKNOWN';
    return ListTile(
      leading: const Icon(Icons.event_note_outlined),
      title: Text(appointment['patientName']?.toString() ?? 'Patient'),
      subtitle: Text(
          '${appointment['doctorName']?.toString() ?? 'Doctor'} · $dateLabel'),
      trailing: Text(_statusLabel(status)),
    );
  }

  Widget _dashboardError(
      BuildContext context, WidgetRef ref, Object error, ColorScheme colors) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Dashboard data could not be loaded.',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(error.toString(), style: TextStyle(color: colors.error)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () =>
                  ref.invalidate(onlineHospitalDashboardStatsProvider),
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(
      BuildContext context, WidgetRef ref, String? error, ColorScheme colors) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.cloud_off_outlined, color: colors.error, size: 48),
        const SizedBox(height: 12),
        Text(error ?? 'The Hospital profile could not be loaded.',
            textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () =>
              ref.read(onlineHospitalSessionProvider.notifier).refresh(),
          child: const Text('Try again'),
        ),
        TextButton(
          onPressed: () =>
              ref.read(onlineHospitalSessionProvider.notifier).logout(),
          child: const Text('Sign out'),
        ),
      ],
    );
  }
}

bool _canReadDashboard(String? role) => const {
      'ADMIN',
      'HOSPITAL_ADMIN',
      'HOSPITAL_SUPER_ADMIN',
    }.contains(role?.trim().toUpperCase().replaceAll(' ', '_'));

bool _canOpenClinicalWorkspace(String role) => const {'DOCTOR', 'RECEPTIONIST'}
    .contains(role.trim().toUpperCase().replaceAll(' ', '_'));

const _dashboardCountKeys = [
  'totalPatients',
  'totalDoctors',
  'totalStaff',
  'totalAppointments',
  'todayAppointments',
  'pendingAppointments',
];

int _count(dynamic value) => value is num ? value.toInt() : 0;

List<Map<String, dynamic>> _recentAppointments(dynamic value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList(growable: false);
}

Map<String, int> _statusSummary(dynamic value) {
  final source = value is Map ? value : const <String, dynamic>{};
  return {
    for (final status in _appointmentStatuses) status: _count(source[status]),
  };
}

String _statusLabel(String status) => status
    .split('_')
    .map((part) =>
        part.isEmpty ? part : '${part[0]}${part.substring(1).toLowerCase()}')
    .join(' ');
