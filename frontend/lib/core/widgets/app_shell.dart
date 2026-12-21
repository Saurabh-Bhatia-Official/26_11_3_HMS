import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/auto_lock_service.dart';
import 'package:hospital_management/core/auth/hospital_switch_auth.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart'
    as hms_providers;
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/theme/theme_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/features/patients/patients_provider.dart';

class NavDestination {
  const NavDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.route,
    required this.module,
  });
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String route;
  final String module;
}

const List<NavDestination> kNavDestinations = [
  NavDestination(
    label: 'Dashboard',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard_rounded,
    route: AppRoutes.dashboard,
    module: Modules.dashboard,
  ),
  NavDestination(
    label: 'Patients',
    icon: Icons.people_outline_rounded,
    selectedIcon: Icons.people_rounded,
    route: AppRoutes.patients,
    module: Modules.patients,
  ),
  NavDestination(
    label: 'Appointments',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month_rounded,
    route: AppRoutes.appointments,
    module: Modules.appointments,
  ),
  NavDestination(
    label: 'OPD Care',
    icon: Icons.local_hospital_outlined,
    selectedIcon: Icons.local_hospital_rounded,
    route: AppRoutes.opd,
    module: Modules.opd,
  ),
  NavDestination(
    label: 'IPD / Wards',
    icon: Icons.hotel_outlined,
    selectedIcon: Icons.hotel_rounded,
    route: AppRoutes.ipd,
    module: Modules.ipd,
  ),
  NavDestination(
    label: 'Bed Board',
    icon: Icons.single_bed_outlined,
    selectedIcon: Icons.single_bed_rounded,
    route: AppRoutes.beds,
    module: Modules.beds,
  ),
  NavDestination(
    label: 'Laboratory',
    icon: Icons.biotech_outlined,
    selectedIcon: Icons.biotech_rounded,
    route: AppRoutes.lab,
    module: Modules.lab,
  ),
  NavDestination(
    label: 'Pharmacy',
    icon: Icons.medication_outlined,
    selectedIcon: Icons.medication_rounded,
    route: AppRoutes.pharmacy,
    module: Modules.pharmacy,
  ),
  NavDestination(
    label: 'Billing',
    icon: Icons.receipt_long_outlined,
    selectedIcon: Icons.receipt_long_rounded,
    route: AppRoutes.billing,
    module: Modules.billing,
  ),
  NavDestination(
    label: 'Staff',
    icon: Icons.badge_outlined,
    selectedIcon: Icons.badge_rounded,
    route: AppRoutes.staff,
    module: Modules.staff,
  ),
  NavDestination(
    label: 'Reports',
    icon: Icons.bar_chart_outlined,
    selectedIcon: Icons.bar_chart_rounded,
    route: AppRoutes.reports,
    module: Modules.reports,
  ),
  NavDestination(
    label: 'Audit Log',
    icon: Icons.history_outlined,
    selectedIcon: Icons.history_rounded,
    route: AppRoutes.audit,
    module: Modules.audit,
  ),
  NavDestination(
    label: 'Hospitals',
    icon: Icons.domain_outlined,
    selectedIcon: Icons.domain_rounded,
    route: AppRoutes.hospitals,
    module: Modules.hospitals,
  ),
  NavDestination(
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
    route: AppRoutes.settings,
    module: Modules.settings,
  ),
];

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _getSelectedIndex(String location, List<NavDestination> destinations) {
    for (int i = 0; i < destinations.length; i++) {
      if (location.startsWith(destinations[i].route)) {
        return i;
      }
    }
    return 0;
  }

  void _showQuickSearchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        String query = '';
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final repo = ref.read(patientRepositoryProvider);
            return AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.search, size: 22),
                  Gap(8),
                  Text('Quick Patient Lookup'),
                ],
              ),
              content: SizedBox(
                width: 500,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Enter patient name, UHID, or phone…',
                        prefixIcon: Icon(Icons.person_search),
                      ),
                      onChanged: (val) {
                        setDialogState(() => query = val.trim());
                      },
                    ),
                    const Gap(12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 300),
                      child: FutureBuilder(
                        future: repo.search(query, limit: 10),
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Center(
                                child: Padding(
                                    padding: EdgeInsets.all(16),
                                    child: CircularProgressIndicator()));
                          }
                          final list = snapshot.data ?? [];
                          if (list.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(query.isEmpty
                                  ? 'Type to search patient directory'
                                  : 'No patients found matching "$query"'),
                            );
                          }
                          return ListView.separated(
                            shrinkWrap: true,
                            itemCount: list.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, idx) {
                              final p = list[idx];
                              return ListTile(
                                leading: CircleAvatar(
                                  child:
                                      Text(p.name.isNotEmpty ? p.name[0] : 'P'),
                                ),
                                title: Text(p.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                                subtitle: Text(
                                    '${p.uhid} • ${p.gender ?? ""} ${p.age}y • ${p.phone ?? ""}'),
                                trailing: const Icon(Icons.arrow_forward_ios,
                                    size: 14),
                                onTap: () {
                                  Navigator.pop(dialogContext);
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    context.go('/patients/${p.id}');
                                  });
                                },
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Close'),
                ),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                    context.go(AppRoutes.patientsNew);
                  },
                  icon: const Icon(Icons.person_add, size: 16),
                  label: const Text('Register New Patient'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddHospitalDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final typeCtrl = TextEditingController(text: 'Multispeciality Hospital');
    final addressCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final taxCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.add_business_rounded, color: Colors.blue),
            Gap(10),
            Text('Register New Hospital / Branch'),
          ],
        ),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Hospital Name *',
                      hintText: 'e.g. CareSync City Hospital'),
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Hospital name is required'
                      : null,
                ),
                const Gap(10),
                TextFormField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Branch Code *',
                      hintText: 'e.g. CS-CITY, CS-NORTH'),
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Branch code is required'
                      : null,
                ),
                const Gap(10),
                DropdownButtonFormField<String>(
                  initialValue: const [
                    'Multispeciality Hospital',
                    'Trauma & Emergency Center',
                    'General Hospital',
                    'Diagnostic Clinic',
                    'Day Surgery Center',
                  ].contains(typeCtrl.text)
                      ? typeCtrl.text
                      : 'Multispeciality Hospital',
                  decoration: const InputDecoration(labelText: 'Facility Type'),
                  items: const [
                    DropdownMenuItem(
                        value: 'Multispeciality Hospital',
                        child: Text('Multispeciality Hospital')),
                    DropdownMenuItem(
                        value: 'Trauma & Emergency Center',
                        child: Text('Trauma & Emergency Center')),
                    DropdownMenuItem(
                        value: 'General Hospital',
                        child: Text('General Hospital')),
                    DropdownMenuItem(
                        value: 'Diagnostic Clinic',
                        child: Text('Diagnostic Clinic')),
                    DropdownMenuItem(
                        value: 'Day Surgery Center',
                        child: Text('Day Surgery Center')),
                  ],
                  onChanged: (v) {
                    if (v != null) typeCtrl.text = v;
                  },
                ),
                const Gap(10),
                TextFormField(
                  controller: addressCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Address', hintText: 'Street, City, State'),
                ),
                const Gap(10),
                TextFormField(
                  controller: phoneCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Phone', hintText: '+91 98765 43210'),
                ),
                const Gap(10),
                TextFormField(
                  controller: emailCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Email', hintText: 'branch@caresync.health'),
                ),
                const Gap(10),
                TextFormField(
                  controller: taxCtrl,
                  decoration: const InputDecoration(
                      labelText: 'GSTIN / Tax ID',
                      hintText: 'e.g. GSTIN27AABCT3518Q1Z5'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(ctx);

              final code = codeCtrl.text.trim().toUpperCase();
              final name = nameCtrl.text.trim();
              final newHospital = HospitalModel(
                id: 0,
                uuid: 'hosp-${DateTime.now().millisecondsSinceEpoch}',
                name: name,
                code: code,
                type: typeCtrl.text.trim(),
                address: addressCtrl.text.trim(),
                phone: phoneCtrl.text.trim(),
                email: emailCtrl.text.trim(),
                taxId: taxCtrl.text.trim(),
                status: 'Active',
              );

              final db = ref.read(appDatabaseProvider);
              await db.hmsDao.createHospitalWithDefaultStaff(
                hospital: newHospital,
                superAdminUsername: '${code.toLowerCase()}_superadmin',
                superAdminFullName: '$name Super Administrator',
                superAdminEmail: emailCtrl.text.trim().isNotEmpty
                    ? emailCtrl.text.trim()
                    : 'superadmin@${code.toLowerCase()}.health',
                superAdminPassword: 'SuperAdmin@1234',
                adminUsername: '${code.toLowerCase()}_admin',
                adminPassword: 'Admin@1234',
                doctorUsername: '${code.toLowerCase()}_doctor',
                doctorPassword: 'Doctor@1234',
                nurseUsername: '${code.toLowerCase()}_nurse',
                nursePassword: 'Nurse@1234',
                staffUsername: '${code.toLowerCase()}_staff',
                staffPassword: 'Staff@1234',
              );
              ref.invalidate(allHospitalsProvider);

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                        'Hospital "$name" registered with Super Admin, Admin, Doctor, Nurse & Staff accounts!'),
                    backgroundColor: Colors.teal.shade800,
                  ),
                );
              }
            },
            icon: const Icon(Icons.check, size: 16),
            label: const Text('Create Hospital'),
          ),
        ],
      ),
    );
  }

  void _showSyncDialog(
      BuildContext context, WidgetRef ref, SyncStatusInfo status) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.cloud_sync_rounded, color: Colors.blue),
            Gap(10),
            Text('PostgreSQL Cloud Synchronization'),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.withValues(alpha: 0.2)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.storage_rounded, size: 20, color: Colors.blue),
                    Gap(10),
                    Expanded(
                      child: Text(
                        'Local SQLite (Drift) ⇄ Cloud PostgreSQL\nAutomatic Two-Way Synchronization (Active)',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              const Gap(16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Sync Mode:'),
                  Text(
                    status.isConfigured
                        ? 'Automatic Two-Way (12s + on-save)'
                        : 'Offline Local SQLite (Auto-sync when online)',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 12),
                  ),
                ],
              ),
              if (status.backendPrimaryDb != null) ...[
                const Gap(8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Backend DB Mirror:'),
                    Text(
                      status.backendPeerConnected
                          ? '${status.backendPrimaryDb} ⇄ ${status.backendPeerDb}'
                          : '${status.backendPrimaryDb} (peer ${status.backendPeerDb ?? "none"})',
                      style: const TextStyle(
                          fontWeight: FontWeight.w500, fontSize: 12),
                    ),
                  ],
                ),
              ],
              const Gap(8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Pending Local Mutations:'),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: status.pendingCount > 0
                          ? Colors.amber.shade100
                          : Colors.green.shade100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${status.pendingCount} records',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: status.pendingCount > 0
                            ? Colors.amber.shade900
                            : Colors.green.shade900,
                      ),
                    ),
                  ),
                ],
              ),
              const Gap(8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Failed Sync Operations:'),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: status.failedCount > 0
                          ? Colors.red.shade100
                          : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${status.failedCount} records',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: status.failedCount > 0
                            ? Colors.red.shade900
                            : Colors.grey.shade700,
                      ),
                    ),
                  ),
                ],
              ),
              const Gap(8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Last Synchronized:'),
                  Text(
                    status.lastSyncedAt != null &&
                            status.lastSyncedAt!.isNotEmpty
                        ? status.lastSyncedAt!
                            .replaceFirst('T', ' ')
                            .substring(0, 19)
                        : 'Never',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ],
              ),
              if (status.lastError != null && status.lastError!.isNotEmpty) ...[
                const Gap(12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.error_outline,
                          size: 18, color: Colors.red),
                      const Gap(8),
                      Expanded(
                        child: Text(
                          status.lastError!,
                          style: TextStyle(
                              fontSize: 12, color: Colors.red.shade800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (status.isConfigured)
            FilledButton.icon(
              onPressed: status.isSyncing
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      final errors = await ref
                          .read(syncStatusNotifierProvider.notifier)
                          .triggerSync();
                      ref.invalidate(patientListProvider);
                      ref.invalidate(hms_providers.staffListProvider);
                      ref.invalidate(hms_providers.bedsListProvider);
                      ref.invalidate(hms_providers.appointmentsListProvider);
                      ref.invalidate(hms_providers.opdQueueProvider);
                      ref.invalidate(hms_providers.ipdAdmissionsListProvider);
                      ref.invalidate(hms_providers.labOrdersListProvider);
                      ref.invalidate(hms_providers.medicinesListProvider);
                      ref.invalidate(hms_providers.invoicesListProvider);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(errors.isEmpty
                                ? 'Synchronization completed successfully.'
                                : errors.first),
                            backgroundColor: errors.isEmpty
                                ? Colors.green.shade700
                                : Colors.orange.shade800,
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: const Text('Sync Now'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    final checker = ref.watch(permissionCheckerProvider);
    final user = ref.watch(currentUserProvider);
    final visibleDestinations = kNavDestinations
        .where((d) => user?.isRemote == true
            ? remoteRoleCanAccessModule(user!.role, d.module)
            : checker.canAccessModule(d.module))
        .toList();
    final effectiveDestinations = visibleDestinations.isEmpty
        ? kNavDestinations.where((d) => d.module == Modules.dashboard).toList()
        : visibleDestinations;
    final selectedIndex = _getSelectedIndex(location, effectiveDestinations);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final showExtendedRail = screenWidth >= 1100;
    final showRail = screenWidth >= 800;
    final isCompactTopBar = screenWidth < 720;
    final isDesktop = showExtendedRail;
    final colorScheme = Theme.of(context).colorScheme;
    final hospitalName = ref.watch(hospitalNameProvider).value ?? 'CareSync';
    final themeMode = ref.watch(themeModeProvider);

    return AutoLockActivityDetector(
      child: Scaffold(
        appBar: AppBar(
          elevation: 0.5,
          titleSpacing: 16,
          title: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/images/caresync_logo.png',
                  width: 32,
                  height: 32,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.local_hospital_rounded,
                      size: 20,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
              const Gap(10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hospitalName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (!isCompactTopBar)
                      Text(
                        (user?.publicHospitalId != null &&
                                user!.publicHospitalId!.isNotEmpty)
                            ? 'CareSync • Hospital ID: ${user.publicHospitalId}'
                            : 'CareSync • Connecting Care. Simplifying Healthcare.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  ],
                ),
              ),
              if (user?.publicHospitalId != null &&
                  user!.publicHospitalId!.isNotEmpty) ...[
                const Gap(8),
                Tooltip(
                  message: 'Copy 12-digit Hospital ID',
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.copy_rounded,
                        size: 16, color: colorScheme.primary),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: user.publicHospitalId!));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Hospital ID copied to clipboard.'),
                          behavior: SnackBarBehavior.floating,
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
          actions: [
            // Super Admin Multi-Hospital Switcher
            // if (user?.role.toLowerCase().contains('super') ?? false)
            //   Consumer(
            //     builder: (context, ref, _) {
            //       final activeHosp = ref.watch(activeHospitalProvider);
            //       final allHospAsync = ref.watch(allHospitalsProvider);
            //       final hospitals = allHospAsync.value ?? [];

            //       return PopupMenuButton<String>(
            //         tooltip: 'Active Hospital (Super Admin Multi-Hospital)',
            //         offset: const Offset(0, 48),
            //         child: Container(
            //           margin: const EdgeInsets.symmetric(
            //               horizontal: 4, vertical: 8),
            //           padding: const EdgeInsets.symmetric(
            //               horizontal: 10, vertical: 6),
            //           decoration: BoxDecoration(
            //             color: colorScheme.secondaryContainer
            //                 .withValues(alpha: 0.7),
            //             borderRadius: BorderRadius.circular(8),
            //             border: Border.all(
            //                 color:
            //                     colorScheme.secondary.withValues(alpha: 0.3)),
            //           ),
            //           child: Row(
            //             mainAxisSize: MainAxisSize.min,
            //             children: [
            //               Icon(Icons.domain_rounded,
            //                   size: 16,
            //                   color: colorScheme.onSecondaryContainer),
            //               const Gap(6),
            //               ConstrainedBox(
            //                 constraints: const BoxConstraints(maxWidth: 160),
            //                 child: Text(
            //                   activeHosp?.name ?? hospitalName,
            //                   style: TextStyle(
            //                     fontSize: 12,
            //                     fontWeight: FontWeight.bold,
            //                     color: colorScheme.onSecondaryContainer,
            //                   ),
            //                   overflow: TextOverflow.ellipsis,
            //                 ),
            //               ),
            //               const Gap(4),
            //               Icon(Icons.arrow_drop_down,
            //                   size: 18,
            //                   color: colorScheme.onSecondaryContainer),
            //             ],
            //           ),
            //         ),
            //         itemBuilder: (ctx) => [
            //           const PopupMenuItem<String>(
            //             enabled: false,
            //             child: Text(
            //               'SUPER ADMIN • MULTI-HOSPITAL',
            //               style: TextStyle(
            //                   fontSize: 10,
            //                   fontWeight: FontWeight.bold,
            //                   color: Colors.grey),
            //             ),
            //           ),
            //           const PopupMenuDivider(),
            //           for (final h in hospitals)
            //             PopupMenuItem<String>(
            //               value: 'switch_${h.id}',
            //               child: Row(
            //                 children: [
            //                   Icon(
            //                     h.id == activeHosp?.id
            //                         ? Icons.check_circle
            //                         : Icons.business_outlined,
            //                     size: 16,
            //                     color: h.id == activeHosp?.id
            //                         ? Colors.green
            //                         : Colors.grey,
            //                   ),
            //                   const Gap(8),
            //                   Expanded(
            //                     child: Text(
            //                       '${h.name} (${h.code})',
            //                       style: TextStyle(
            //                         fontWeight: h.id == activeHosp?.id
            //                             ? FontWeight.bold
            //                             : FontWeight.normal,
            //                         fontSize: 13,
            //                       ),
            //                     ),
            //                   ),
            //                 ],
            //               ),
            //             ),
            //           const PopupMenuDivider(),
            //           const PopupMenuItem<String>(
            //             value: 'add_hospital',
            //             child: Row(
            //               children: [
            //                 Icon(Icons.add_business_outlined,
            //                     size: 16, color: Colors.blue),
            //                 Gap(8),
            //                 Text('Add New Hospital / Branch',
            //                     style: TextStyle(
            //                         color: Colors.blue,
            //                         fontWeight: FontWeight.bold)),
            //               ],
            //             ),
            //           ),
            //         ],
            //         onSelected: (val) async {
            //           if (val == 'add_hospital') {
            //             _showAddHospitalDialog(context);
            //           } else if (val.startsWith('switch_')) {
            //             final id =
            //                 int.tryParse(val.replaceFirst('switch_', ''));
            //             if (id != null) {
            //               final target =
            //                   hospitals.firstWhere((h) => h.id == id);
            //               final switched = await authenticateAndSwitchHospital(
            //                 context: context,
            //                 ref: ref,
            //                 hospital: target,
            //               );
            //               if (switched && context.mounted) {
            //                 ScaffoldMessenger.of(context).showSnackBar(
            //                   SnackBar(
            //                     content: Text(
            //                         'Switched to ${target.name} (${target.code})'),
            //                     duration: const Duration(seconds: 2),
            //                   ),
            //                 );
            //               }
            //             }
            //           }
            //         },
            //       );
            //     },
            //   ),

            // Quick Search Dialog
            IconButton(
              icon: const Icon(Icons.search_rounded),
              tooltip: 'Quick Patient Search (UHID / Name)',
              onPressed: () => _showQuickSearchDialog(context),
            ),

            // Global Quick Actions Menu (Role-Based Enabled/Disabled)
            if (checker.can(Modules.patients, AppActions.create) ||
                checker.can(Modules.appointments, AppActions.create) ||
                checker.can(Modules.ipd, AppActions.create) ||
                checker.canAccessModule(Modules.opd) ||
                checker.canAccessModule(Modules.pharmacy) ||
                checker.can(Modules.staff, AppActions.create) ||
                checker.can(Modules.billing, AppActions.create))
              PopupMenuButton<String>(
                tooltip: 'Quick Actions',
                offset: const Offset(0, 48),
                icon: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add, size: 16, color: colorScheme.onPrimary),
                      const Gap(4),
                      Text(
                        'Quick New',
                        style: TextStyle(
                          color: colorScheme.onPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                itemBuilder: (context) => [
                  if (checker.can(Modules.patients, AppActions.create))
                    const PopupMenuItem(
                      value: 'patient',
                      child: Row(
                        children: [
                          Icon(Icons.person_add_outlined, size: 18),
                          Gap(10),
                          Text('Register Patient'),
                        ],
                      ),
                    ),
                  if (checker.can(Modules.appointments, AppActions.create))
                    const PopupMenuItem(
                      value: 'appointment',
                      child: Row(
                        children: [
                          Icon(Icons.calendar_month_outlined, size: 18),
                          Gap(10),
                          Text('Book Appointment'),
                        ],
                      ),
                    ),
                  if (checker.can(Modules.ipd, AppActions.create))
                    const PopupMenuItem(
                      value: 'ipd',
                      child: Row(
                        children: [
                          Icon(Icons.hotel_outlined, size: 18),
                          Gap(10),
                          Text('Admit to Ward / IPD'),
                        ],
                      ),
                    ),
                  if (checker.canAccessModule(Modules.opd))
                    const PopupMenuItem(
                      value: 'opd',
                      child: Row(
                        children: [
                          Icon(Icons.local_hospital_outlined, size: 18),
                          Gap(10),
                          Text('OPD Queue & Vitals'),
                        ],
                      ),
                    ),
                  if (checker.canAccessModule(Modules.pharmacy))
                    const PopupMenuItem(
                      value: 'pharmacy',
                      child: Row(
                        children: [
                          Icon(Icons.medication_outlined, size: 18),
                          Gap(10),
                          Text('Pharmacy & Add Medicine'),
                        ],
                      ),
                    ),
                  if (checker.can(Modules.staff, AppActions.create))
                    const PopupMenuItem(
                      value: 'staff',
                      child: Row(
                        children: [
                          Icon(Icons.person_add_alt_1_outlined, size: 18),
                          Gap(10),
                          Text('Add Staff / Doctor'),
                        ],
                      ),
                    ),
                  if (checker.canAccessModule(Modules.lab))
                    const PopupMenuItem(
                      value: 'lab',
                      child: Row(
                        children: [
                          Icon(Icons.biotech_outlined, size: 18),
                          Gap(10),
                          Text('Order Lab Test'),
                        ],
                      ),
                    ),
                  if (checker.can(Modules.billing, AppActions.create))
                    const PopupMenuItem(
                      value: 'billing',
                      child: Row(
                        children: [
                          Icon(Icons.receipt_long_outlined, size: 18),
                          Gap(10),
                          Text('Generate Invoice / Bill'),
                        ],
                      ),
                    ),
                ],
                onSelected: (val) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    switch (val) {
                      case 'patient':
                        context.go(AppRoutes.patientsNew);
                        break;
                      case 'appointment':
                        context.go(AppRoutes.appointmentsNew);
                        break;
                      case 'ipd':
                        context.go(AppRoutes.ipdAdmit);
                        break;
                      case 'opd':
                        context.go(AppRoutes.opd);
                        break;
                      case 'lab':
                        context.go(AppRoutes.lab);
                        break;
                      case 'pharmacy':
                        context.go(AppRoutes.pharmacy);
                        break;
                      case 'staff':
                        context.go(AppRoutes.staffNew);
                        break;
                      case 'billing':
                        context.go(AppRoutes.billing);
                        break;
                    }
                  });
                },
              ),
            const Gap(4),

            // Offline-to-Online PostgreSQL Sync Status Widget
            Consumer(
              builder: (context, ref, _) {
                final syncStatusAsync = ref.watch(syncStatusNotifierProvider);
                final status = syncStatusAsync.value;
                if (status == null) return const SizedBox.shrink();

                Color badgeColor = Colors.green;
                IconData badgeIcon = Icons.cloud_done_rounded;
                String tooltipText = 'Online & Synchronized';

                if (status.isSyncing) {
                  badgeColor = Colors.blue;
                  badgeIcon = Icons.sync_rounded;
                  tooltipText = 'Auto-syncing SQLite ⇄ PostgreSQL...';
                } else if (status.hasIssues) {
                  badgeColor = Colors.redAccent;
                  badgeIcon = Icons.sync_problem_rounded;
                  tooltipText = status.failedCount > 0
                      ? '${status.failedCount} sync operation(s) need attention'
                      : (status.lastError ?? 'Synchronization needs attention');
                } else if (status.pendingCount > 0) {
                  badgeColor = Colors.amber.shade700;
                  badgeIcon = Icons.cloud_upload_rounded;
                  tooltipText =
                      '${status.pendingCount} pending record(s) — Auto-sync queued';
                } else if (!status.isConfigured) {
                  badgeColor = Colors.grey;
                  badgeIcon = Icons.cloud_off_rounded;
                  tooltipText = 'Offline Mode (Local SQLite)';
                } else {
                  tooltipText = 'Auto-Synced (SQLite ⇄ PostgreSQL)';
                }

                return Tooltip(
                  message: tooltipText,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _showSyncDialog(context, ref, status),
                    child: Container(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 10),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: badgeColor.withValues(alpha: 0.4)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (status.isSyncing)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: badgeColor,
                              ),
                            )
                          else
                            Icon(badgeIcon, size: 16, color: badgeColor),
                          if (!isCompactTopBar) ...[
                            const Gap(6),
                            Text(
                              status.isSyncing
                                  ? 'Syncing...'
                                  : status.hasIssues
                                      ? (status.failedCount > 0
                                          ? '${status.failedCount} Failed'
                                          : 'Sync Issue')
                                      : status.pendingCount > 0
                                          ? '${status.pendingCount} Pending'
                                          : 'Synced',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: badgeColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),

            // Dark / Light Mode Toggle
            IconButton(
              icon: Icon(
                themeMode == ThemeMode.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
              ),
              tooltip: themeMode == ThemeMode.dark ? 'Light mode' : 'Dark mode',
              onPressed: () {
                ref.read(themeModeProvider.notifier).setThemeMode(
                      themeMode == ThemeMode.dark
                          ? ThemeMode.light
                          : ThemeMode.dark,
                    );
              },
            ),

            // Quick Lock
            IconButton(
              icon: const Icon(Icons.lock_outline_rounded),
              tooltip: 'Lock Session',
              onPressed: () {
                ref.read(sessionProvider.notifier).lock();
                context.go(AppRoutes.lock);
              },
            ),

            // User Info & Menu
            PopupMenuButton<String>(
              tooltip: 'User menu',
              offset: const Offset(0, 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: colorScheme.primary,
                      child: Text(
                        (user?.username ?? 'U')[0].toUpperCase(),
                        style: TextStyle(
                          color: colorScheme.onPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const Gap(8),
                    if (isDesktop) ...[
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            user?.fullName ?? user?.username ?? 'Staff',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            user?.role ?? 'Role',
                            style: TextStyle(
                              fontSize: 11,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const Gap(4),
                      const Icon(Icons.arrow_drop_down, size: 18),
                    ],
                  ],
                ),
              ),
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'profile',
                  child: Row(
                    children: [
                      const Icon(Icons.badge_outlined, size: 18),
                      const Gap(10),
                      Flexible(
                        child: Text(
                          'Signed in as ${user?.username ?? ""} • ${user?.role ?? "Staff"}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'lock',
                  child: Row(
                    children: [
                      Icon(Icons.lock_clock_outlined, size: 18),
                      Gap(10),
                      Text('Lock Screen'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'logout',
                  child: Row(
                    children: [
                      Icon(Icons.logout, size: 18, color: colorScheme.error),
                      const Gap(10),
                      Text('Sign Out',
                          style: TextStyle(color: colorScheme.error)),
                    ],
                  ),
                ),
              ],
              onSelected: (value) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (value == 'logout') {
                    ref.read(sessionProvider.notifier).logout();
                    context.go(AppRoutes.login);
                  } else if (value == 'lock') {
                    ref.read(sessionProvider.notifier).lock();
                    context.go(AppRoutes.lock);
                  }
                });
              },
            ),
            const Gap(8),
          ],
        ),
        drawer: showRail
            ? null
            : Drawer(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    DrawerHeader(
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/images/caresync_logo.png',
                              width: 48,
                              height: 48,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Icon(
                                Icons.local_hospital_rounded,
                                size: 40,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const Gap(8),
                          Text(
                            hospitalName,
                            style: TextStyle(
                              color: colorScheme.onPrimaryContainer,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'CareSync • Connecting Care. Simplifying Healthcare.',
                            style: TextStyle(
                              color: colorScheme.onPrimaryContainer
                                  .withValues(alpha: 0.8),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (int i = 0; i < effectiveDestinations.length; i++)
                      ListTile(
                        leading: Icon(
                          i == selectedIndex
                              ? effectiveDestinations[i].selectedIcon
                              : effectiveDestinations[i].icon,
                          color:
                              i == selectedIndex ? colorScheme.primary : null,
                        ),
                        title: Text(
                          effectiveDestinations[i].label,
                          style: TextStyle(
                            fontWeight: i == selectedIndex
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color:
                                i == selectedIndex ? colorScheme.primary : null,
                          ),
                        ),
                        selected: i == selectedIndex,
                        onTap: () {
                          Navigator.pop(context);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            context.go(effectiveDestinations[i].route);
                          });
                        },
                      ),
                  ],
                ),
              ),
        body: Row(
          children: [
            if (showRail)
              Builder(
                builder: (context) {
                  final isLight =
                      Theme.of(context).brightness == Brightness.light;
                  return NavigationRail(
                    selectedIndex: selectedIndex,
                    extended: showExtendedRail,
                    minExtendedWidth: 210,
                    minWidth: 72,
                    labelType: showExtendedRail
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.none,
                    backgroundColor: isLight ? const Color(0xFF0E3B6C) : null,
                    indicatorColor: isLight ? const Color(0xFF1B5599) : null,
                    selectedIconTheme: isLight
                        ? const IconThemeData(color: Colors.white)
                        : null,
                    unselectedIconTheme: isLight
                        ? const IconThemeData(color: Color(0xFFDCE8F7))
                        : null,
                    selectedLabelTextStyle: isLight
                        ? const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          )
                        : null,
                    unselectedLabelTextStyle: isLight
                        ? const TextStyle(
                            color: Color(0xFFDCE8F7),
                            fontWeight: FontWeight.w500,
                          )
                        : null,
                    leading: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: showExtendedRail
                          ? SizedBox(
                              width: 186,
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: isLight
                                          ? const Color(0xFF1B5599)
                                          : Theme.of(context)
                                              .colorScheme
                                              .primaryContainer,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(
                                      Icons.health_and_safety_rounded,
                                      size: 20,
                                      color: isLight
                                          ? Colors.white
                                          : Theme.of(context)
                                              .colorScheme
                                              .onPrimaryContainer,
                                    ),
                                  ),
                                  const Gap(10),
                                  Expanded(
                                    child: Text(
                                      'CareSync HMS',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isLight
                                            ? Colors.white
                                            : Theme.of(context)
                                                .colorScheme
                                                .onSurface,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: isLight
                                    ? const Color(0xFF1B5599)
                                    : Theme.of(context)
                                        .colorScheme
                                        .primaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.health_and_safety_rounded,
                                size: 20,
                                color: isLight
                                    ? Colors.white
                                    : Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer,
                              ),
                            ),
                    ),
                    destinations: [
                      for (final item in effectiveDestinations)
                        NavigationRailDestination(
                          icon: Tooltip(
                            message: item.label,
                            child: Icon(item.icon),
                          ),
                          selectedIcon: Tooltip(
                            message: item.label,
                            child: Icon(item.selectedIcon),
                          ),
                          label: Text(item.label),
                        ),
                    ],
                    onDestinationSelected: (index) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        context.go(effectiveDestinations[index].route);
                      });
                    },
                  );
                },
              ),
            if (showRail) const VerticalDivider(thickness: 1, width: 1),
            Expanded(child: widget.child),
          ],
        ),
      ),
    );
  }
}
