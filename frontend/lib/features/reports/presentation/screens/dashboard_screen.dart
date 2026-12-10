import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/core/printing/hms_pdf_generator.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/widgets/hospital_identity_card.dart';
import 'package:hospital_management/core/widgets/kpi_card.dart';
import 'package:hospital_management/core/widgets/section_header.dart';
import 'package:hospital_management/core/widgets/status_chip.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';

class DashboardStats {
  const DashboardStats({
    required this.todayOpdPatients,
    required this.todayOpdVisits,
    required this.todayAppointments,
    required this.currentAdmissions,
    required this.todayRevenuePaise,
    required this.availableBeds,
    required this.totalBeds,
    required this.occupiedBeds,
    required this.bedOccupancyPercentage,
    required this.pendingLabOrders,
    required this.lowStockMedicines,
  });

  final int todayOpdPatients;
  final int todayOpdVisits;
  final int todayAppointments;
  final int currentAdmissions;
  final int todayRevenuePaise;
  final int availableBeds;
  final int totalBeds;
  final int occupiedBeds;
  final double bedOccupancyPercentage;
  final int pendingLabOrders;
  final int lowStockMedicines;

  double get bedOccupancyRate => totalBeds == 0 ? 0.0 : bedOccupancyPercentage;

  static const empty = DashboardStats(
    todayOpdPatients: 0,
    todayOpdVisits: 0,
    todayAppointments: 0,
    currentAdmissions: 0,
    todayRevenuePaise: 0,
    availableBeds: 0,
    totalBeds: 0,
    occupiedBeds: 0,
    bedOccupancyPercentage: 0,
    pendingLabOrders: 0,
    lowStockMedicines: 0,
  );
}

final dashboardStatsProvider = FutureProvider<DashboardStats>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true && !_canViewHospitalDashboard(user!.role)) {
    return DashboardStats.empty;
  }
  final db = ref.watch(appDatabaseProvider);
  final today = DateTime.now().toIso8601String().substring(0, 10);

  if (ref.watch(backendApiClientProvider).isConfigured &&
      (ref.watch(sessionProvider).user?.isHospitalScopedRemote ?? false)) {
    try {
      final remote =
          await HmsRemoteRepository(ref.read(backendApiClientProvider))
              .dashboardStats(date: today);
      final bedOcc = (remote['bedOccupancy'] as Map<String, dynamic>?) ?? {};
      final totalB = (bedOcc['totalBeds'] as num?)?.toInt() ?? 0;
      final occB = (bedOcc['occupiedBeds'] as num?)?.toInt() ?? 0;
      final availB =
          (bedOcc['availableBeds'] as num?)?.toInt() ?? (totalB - occB);
      final occPct = (bedOcc['occupancyPercentage'] as num?)?.toDouble() ??
          (totalB > 0 ? (occB / totalB) * 100.0 : 0.0);

      return DashboardStats(
        todayOpdPatients: (remote['todayOpdPatients'] as num?)?.toInt() ?? 0,
        todayOpdVisits: (remote['todayOpdVisits'] as num?)?.toInt() ?? 0,
        todayAppointments: (remote['todayAppointments'] as num?)?.toInt() ?? 0,
        currentAdmissions: (remote['currentAdmissions'] as num?)?.toInt() ?? 0,
        todayRevenuePaise: (remote['todayRevenuePaise'] as num?)?.toInt() ?? 0,
        availableBeds: availB,
        totalBeds: totalB,
        occupiedBeds: occB,
        bedOccupancyPercentage: occPct,
        pendingLabOrders: (remote['pendingLabTests'] as num?)?.toInt() ?? 0,
        lowStockMedicines: (remote['lowStockMedicines'] as num?)?.toInt() ?? 0,
      );
    } on BackendConnectionException {
      // Local dashboard totals remain available when the backend is offline.
    } catch (_) {
      // Fall through to local database
    }
  }

  final data = await db.hmsDao.getDashboardStats(targetDate: today);
  final totalB = (data['totalBeds'] as num?)?.toInt() ?? 0;
  final occB = (data['occupiedBeds'] as num?)?.toInt() ?? 0;
  final availB = (data['availableBeds'] as num?)?.toInt() ?? (totalB - occB);
  final occPct = (data['occupancyPercentage'] as num?)?.toDouble() ??
      (totalB > 0 ? (occB / totalB) * 100.0 : 0.0);

  return DashboardStats(
    todayOpdPatients: (data['todayOpdPatients'] as num?)?.toInt() ?? 0,
    todayOpdVisits: (data['todayOpdVisits'] as num?)?.toInt() ?? 0,
    todayAppointments: (data['todayAppointments'] as num?)?.toInt() ?? 0,
    currentAdmissions: (data['currentAdmissions'] as num?)?.toInt() ?? 0,
    todayRevenuePaise: (data['todayRevenuePaise'] as num?)?.toInt() ?? 0,
    availableBeds: availB,
    totalBeds: totalB,
    occupiedBeds: occB,
    bedOccupancyPercentage: occPct,
    pendingLabOrders: (data['pendingLabOrders'] as num?)?.toInt() ?? 0,
    lowStockMedicines: (data['lowStockMedicines'] as num?)?.toInt() ?? 0,
  );
});

bool _canViewHospitalDashboard(String role) => const {
      'ADMIN',
      'HOSPITAL_ADMIN',
      'HOSPITAL_SUPER_ADMIN',
    }.contains(role.trim().toUpperCase().replaceAll(' ', '_'));

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(dashboardStatsProvider);
    final lowStockAsync = ref.watch(lowStockMedicinesProvider);
    final nearExpiryAsync = ref.watch(nearExpiryBatchesProvider);
    final bedsAsync = ref.watch(bedsListProvider);
    final queueAsync = ref.watch(opdQueueProvider);
    final checker = ref.watch(permissionCheckerProvider);
    final user = ref.watch(currentUserProvider);
    final activeHospital = ref.watch(activeHospitalProvider);
    final hospitalName = user?.hospitalName ??
        activeHospital?.name ??
        ref.watch(hospitalNameProvider).value ??
        'CareSync Hospital';
    final publicHospitalId = user?.publicHospitalId ??
        (user?.hospitalId?.toString()) ??
        activeHospital?.id.toString();
    final hospitalStatus =
        user?.hospitalStatus ?? activeHospital?.status ?? 'Active';
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: statsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) =>
            Center(child: Text('Error loading dashboard: $err')),
        data: (stats) {
          final revenueFormatted =
              '₹${(stats.todayRevenuePaise / 100).toStringAsFixed(0)}';

          return RefreshIndicator(
            onRefresh: () => ref.refresh(dashboardStatsProvider.future),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (publicHospitalId != null) ...[
                    HospitalIdentityCard(
                      hospitalName: hospitalName,
                      hospitalId: publicHospitalId,
                      status: hospitalStatus,
                      subtitle: user != null
                          ? 'Signed in as ${user.fullName} (${user.role})'
                          : null,
                      compact: true,
                    ),
                    const Gap(20),
                  ],
                  // ── Welcome Banner ─────────────────────────────────────────
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hospital Operations Overview',
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const Gap(4),
                          Text(
                            'Real-time status across OPD, IPD, Wards, Laboratory, and Billing',
                            style:
                                TextStyle(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 12,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () {
                              final stats = statsAsync.value;
                              final hosp =
                                  ref.read(hospitalNameProvider).value ??
                                      'CareSync Hospital';
                              if (stats != null) {
                                HmsPdfGenerator.printDashboardSummary(
                                  hospitalName: hosp,
                                  stats: {
                                    'todayVisits': stats.todayOpdVisits,
                                    'todayAppointments':
                                        stats.todayAppointments,
                                    'todayRevenuePaise':
                                        stats.todayRevenuePaise,
                                    'occupiedBeds': stats.occupiedBeds,
                                    'totalBeds': stats.totalBeds,
                                    'bedOccupancyPercentage':
                                        stats.bedOccupancyPercentage,
                                    'pendingLabTests': stats.pendingLabOrders,
                                  },
                                );
                              }
                            },
                            icon: const Icon(Icons.print_outlined, size: 18),
                            label: const Text('Print Operations Summary'),
                          ),
                          if (checker.can(Modules.patients, AppActions.create))
                            FilledButton.icon(
                              onPressed: () =>
                                  context.go(AppRoutes.patientsNew),
                              icon: const Icon(Icons.person_add_rounded,
                                  size: 18),
                              label: const Text('Register Patient'),
                            ),
                          if (checker.can(
                              Modules.appointments, AppActions.create))
                            OutlinedButton.icon(
                              onPressed: () =>
                                  context.go(AppRoutes.appointmentsNew),
                              icon:
                                  const Icon(Icons.add_task_rounded, size: 18),
                              label: const Text('Book Appointment'),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const Gap(24),

                  // ── KPI Cards Grid ─────────────────────────────────────────
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final crossAxisCount = constraints.maxWidth > 1200
                          ? 4
                          : constraints.maxWidth > 700
                              ? 2
                              : 1;

                      return GridView(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                          mainAxisExtent: 160,
                        ),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          KpiCard(
                            label: "Today's OPD Patients",
                            value: stats.todayOpdPatients.toString(),
                            icon: Icons.people_outline_rounded,
                            color: Colors.blue.shade700,
                            subtitle: (queueAsync.value?.length ?? 0) > 0
                                ? '${queueAsync.value!.length} in active queue'
                                : 'Queue completed',
                            onTap: () => context.go(AppRoutes.opd),
                          ),
                          KpiCard(
                            label: "Today's Revenue",
                            value: revenueFormatted,
                            icon: Icons.currency_rupee_rounded,
                            color: Colors.green.shade700,
                            subtitle: 'Billing & pharmacy combined',
                            onTap: () => context.go(AppRoutes.billing),
                          ),
                          KpiCard(
                            label: 'Bed Occupancy',
                            value:
                                '${stats.bedOccupancyRate.toStringAsFixed(0)}%',
                            icon: Icons.hotel_rounded,
                            color: Colors.indigo.shade600,
                            subtitle:
                                '${stats.occupiedBeds} of ${stats.totalBeds} beds occupied (${stats.availableBeds} available)',
                            onTap: () => context.go(AppRoutes.beds),
                          ),
                          KpiCard(
                            label: 'Pending Lab Tests',
                            value: stats.pendingLabOrders.toString(),
                            icon: Icons.biotech_rounded,
                            color: Colors.amber.shade800,
                            subtitle: stats.pendingLabOrders > 0
                                ? '${stats.pendingLabOrders} tests awaiting results'
                                : 'All lab reports processed',
                            onTap: () => context.go(AppRoutes.lab),
                          ),
                        ],
                      );
                    },
                  ),
                  const Gap(32),

                  // ── Today's Queue & Activity ───────────────────────────────
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Left: Live Queue
                      Expanded(
                        flex: 3,
                        child: Card(
                          elevation: 1,
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SectionHeader(
                                  title: "Today's OPD Queue",
                                  trailing: TextButton(
                                    onPressed: () => context.go(AppRoutes.opd),
                                    child: const Text('View All Queue'),
                                  ),
                                ),
                                const Gap(12),
                                _buildQueueList(context, ref),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const Gap(20),

                      // Right: Alerts & Shortcuts
                      Expanded(
                        flex: 2,
                        child: Column(
                          children: [
                            Card(
                              elevation: 1,
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SectionHeader(title: 'Active Alerts'),
                                    const Gap(16),
                                    _buildAlertItem(
                                      icon: Icons.warning_amber_rounded,
                                      color: (lowStockAsync.value?.isNotEmpty ??
                                              false)
                                          ? Colors.red.shade700
                                          : Colors.teal.shade700,
                                      title: (lowStockAsync.value?.isNotEmpty ??
                                              false)
                                          ? '${lowStockAsync.value!.length} Medicines Low in Stock'
                                          : 'Formulary Stock Optimal',
                                      subtitle: (lowStockAsync
                                                  .value?.isNotEmpty ??
                                              false)
                                          ? lowStockAsync.value!
                                              .take(3)
                                              .map((m) => m.name)
                                              .join(', ')
                                          : 'All medicines above reorder threshold',
                                      actionLabel: 'Inventory',
                                      onTap: () =>
                                          context.go(AppRoutes.pharmacy),
                                    ),
                                    const Divider(height: 24),
                                    _buildAlertItem(
                                      icon: Icons.access_time_rounded,
                                      color:
                                          (nearExpiryAsync.value?.isNotEmpty ??
                                                  false)
                                              ? Colors.orange.shade700
                                              : Colors.teal.shade700,
                                      title: (nearExpiryAsync
                                                  .value?.isNotEmpty ??
                                              false)
                                          ? '${nearExpiryAsync.value!.length} Batches Near Expiry (< 90 days)'
                                          : 'Zero Expired Batches',
                                      subtitle: (nearExpiryAsync
                                                  .value?.isNotEmpty ??
                                              false)
                                          ? nearExpiryAsync.value!
                                              .take(2)
                                              .map((b) =>
                                                  '${b.medicineName} (${b.batchNo})')
                                              .join(', ')
                                          : 'All batches within safe expiry threshold',
                                      actionLabel: 'Batches',
                                      onTap: () =>
                                          context.go(AppRoutes.pharmacy),
                                    ),
                                    const Divider(height: 24),
                                    () {
                                      final cleaningBeds = (bedsAsync.value ??
                                              [])
                                          .where((b) => b.status == 'Cleaning')
                                          .toList();
                                      return _buildAlertItem(
                                        icon: Icons.bed_outlined,
                                        color: cleaningBeds.isNotEmpty
                                            ? Colors.blue.shade700
                                            : Colors.green.shade700,
                                        title: cleaningBeds.isNotEmpty
                                            ? '${cleaningBeds.length} Inpatient Bed(s) Need Cleaning'
                                            : 'All Inpatient Beds Sanitized',
                                        subtitle: cleaningBeds.isNotEmpty
                                            ? 'Beds: ${cleaningBeds.map((b) => b.bedNo).join(", ")}'
                                            : 'Clean and ready for admissions',
                                        actionLabel: 'Beds',
                                        onTap: () => context.go(AppRoutes.beds),
                                      );
                                    }(),
                                  ],
                                ),
                              ),
                            ),
                            const Gap(20),
                            Card(
                              elevation: 1,
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SectionHeader(title: 'Quick Actions'),
                                    const Gap(16),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        if (checker.can(Modules.patients,
                                            AppActions.create))
                                          ActionChip(
                                            avatar: const Icon(Icons.person_add,
                                                size: 16),
                                            label: const Text('New Patient'),
                                            onPressed: () => context
                                                .go(AppRoutes.patientsNew),
                                          ),
                                        if (checker.can(
                                            Modules.ipd, AppActions.create))
                                          ActionChip(
                                            avatar: const Icon(Icons.hotel,
                                                size: 16),
                                            label: const Text('Admit Patient'),
                                            onPressed: () =>
                                                context.go(AppRoutes.ipdAdmit),
                                          ),
                                        if (checker
                                            .canAccessModule(Modules.pharmacy))
                                          ActionChip(
                                            avatar: const Icon(Icons.medication,
                                                size: 16),
                                            label: const Text('Dispense Rx'),
                                            onPressed: () =>
                                                context.go(AppRoutes.pharmacy),
                                          ),
                                        if (checker.can(
                                            Modules.billing, AppActions.create))
                                          ActionChip(
                                            avatar: const Icon(Icons.receipt,
                                                size: 16),
                                            label: const Text('New Invoice'),
                                            onPressed: () =>
                                                context.go(AppRoutes.billing),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildQueueList(BuildContext context, WidgetRef ref) {
    final queueAsync = ref.watch(opdQueueProvider);

    return queueAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (e, _) => Center(child: Text('Error loading queue: $e')),
      data: (queue) {
        if (queue.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No active patients in OPD queue.'),
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: queue.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final item = queue[index];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                child: Text(
                  '#${item.tokenNo}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              title: Text(item.patientName,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${item.doctorName} • ${item.department}'),
              trailing: StatusChip(label: item.status),
              onTap: () => context.go(AppRoutes.opd),
            );
          },
        );
      },
    );
  }

  Widget _buildAlertItem({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onTap,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 22),
        const Gap(12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13)),
              const Gap(2),
              Text(subtitle,
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
            ],
          ),
        ),
        TextButton(
          onPressed: onTap,
          child: Text(actionLabel, style: const TextStyle(fontSize: 12)),
        ),
      ],
    );
  }
}
