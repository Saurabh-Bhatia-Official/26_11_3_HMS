import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/core/printing/hms_pdf_generator.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/widgets/status_chip.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';

class StaffListScreen extends ConsumerStatefulWidget {
  const StaffListScreen({super.key});

  @override
  ConsumerState<StaffListScreen> createState() => _StaffListScreenState();
}

class _StaffListScreenState extends ConsumerState<StaffListScreen> {
  String _roleFilter = 'All Roles';

  @override
  void initState() {
    super.initState();
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() => _roleFilter = 'All Roles');
      }
    });
  }

  void _confirmDeleteStaff(StaffModel staff) {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${staff.name}?'),
        content: Text(
          'Are you sure you want to remove ${staff.name} (${staff.role}) from the hospital staff directory?\n\nThis will remove them from doctor appointments and duty rosters.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () async {
              Navigator.pop(ctx);
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              final db = ref.read(appDatabaseProvider);
              final remoteEnabled =
                  ref.read(backendApiClientProvider).isConfigured &&
                      (ref.read(sessionProvider).user?.isHospitalScopedRemote ??
                          false) &&
                      !hospitalKey.startsWith('local_id:');
              final remoteId = staff.effectiveServerId;
              var queuedOffline = false;
              try {
                if (remoteEnabled && remoteId > 0) {
                  try {
                    await ref
                        .read(hmsRemoteRepositoryProvider)
                        .deleteStaff(remoteId);
                    await db.hmsDao.deleteStaff(
                      staff.id,
                      staff.name,
                      uuid: staff.uuid,
                      serverId: remoteId,
                      hospitalKey: hospitalKey,
                    );
                  } on BackendConnectionException {
                    queuedOffline = true;
                    await db.hmsDao.deleteStaff(
                      staff.id,
                      staff.name,
                      uuid: staff.uuid,
                      serverId: remoteId,
                      hospitalKey: hospitalKey,
                      enqueueSync: true,
                    );
                  }
                } else {
                  await db.hmsDao.deleteStaff(
                    staff.id,
                    staff.name,
                    uuid: staff.uuid,
                    serverId: remoteId > 0 ? remoteId : null,
                    hospitalKey: hospitalKey,
                  );
                }
                if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                  return;
                }
                ref.invalidate(staffListProvider);
                ref.invalidate(ipdDoctorMembershipsProvider);
                ref.invalidate(dashboardStatsProvider);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(queuedOffline
                          ? 'Staff record for ${staff.name} deleted locally (sync queued).'
                          : 'Staff record for ${staff.name} deleted.'),
                      backgroundColor: queuedOffline
                          ? Colors.orange.shade800
                          : Colors.red.shade800,
                    ),
                  );
                }
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Could not delete ${staff.name}: $e'),
                    backgroundColor: Colors.red.shade900,
                  ),
                );
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final staffAsync = ref.watch(staffListProvider);
    final checker = ref.watch(permissionCheckerProvider);

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Doctors & Hospital Staff Directory'),
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              final staffList = staffAsync.value ?? [];
              final hosp =
                  ref.read(hospitalNameProvider).value ?? 'CareSync Hospital';
              HmsPdfGenerator.printStaffDirectory(
                hospitalName: hosp,
                staff: staffList,
              );
            },
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Print Directory'),
          ),
          const Gap(8),
          if (checker.can(Modules.staff, AppActions.create)) ...[
            FilledButton.icon(
              onPressed: () => context.go(AppRoutes.doctorNew),
              icon: const Icon(Icons.medical_services_outlined, size: 18),
              label: const Text('Register Doctor'),
            ),
            const Gap(8),
            OutlinedButton.icon(
              onPressed: () => context.go(AppRoutes.staffNew),
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Add Staff'),
            ),
            const Gap(16),
          ],
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    const Icon(Icons.badge_outlined),
                    const Gap(8),
                    const Text('Role: ',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    DropdownButton<String>(
                      value: const [
                        'All Roles',
                        'Doctor',
                        'Nurse',
                        'Pharmacist',
                        'Lab Technician',
                        'Receptionist',
                        'Accounts',
                        'Administrator',
                      ].contains(_roleFilter)
                          ? _roleFilter
                          : 'All Roles',
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                            value: 'All Roles', child: Text('All Roles')),
                        DropdownMenuItem(
                            value: 'Doctor', child: Text('Doctors')),
                        DropdownMenuItem(value: 'Nurse', child: Text('Nurses')),
                        DropdownMenuItem(
                            value: 'Pharmacist', child: Text('Pharmacists')),
                        DropdownMenuItem(
                            value: 'Lab Technician',
                            child: Text('Lab Technicians')),
                        DropdownMenuItem(
                            value: 'Receptionist',
                            child: Text('Receptionists')),
                        DropdownMenuItem(
                            value: 'Accounts', child: Text('Accounts')),
                        DropdownMenuItem(
                            value: 'Administrator',
                            child: Text('Administrators')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _roleFilter = v);
                      },
                    ),
                    const Spacer(),
                    staffAsync.when(
                      data: (list) => Text(
                        'Total Staff: ${list.length}',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurfaceVariant),
                      ),
                      loading: () => const SizedBox.shrink(),
                      error: (_, __) => const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
            const Gap(16),
            Expanded(
              child: staffAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error loading staff: $e')),
                data: (staff) {
                  final filtered = _roleFilter == 'All Roles'
                      ? staff
                      : staff
                          .where((s) => s.role.contains(_roleFilter))
                          .toList();

                  if (filtered.isEmpty) {
                    return const Center(
                        child: Text('No staff members registered.'));
                  }

                  return Card(
                    elevation: 1,
                    clipBehavior: Clip.antiAlias,
                    child: ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        final isDoctor = item.role.contains('Doctor');

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 12),
                          onTap: () => context.go(AppRoutes.staffEdit(item.id),
                              extra: item),
                          leading: CircleAvatar(
                            radius: 22,
                            backgroundColor: isDoctor
                                ? Colors.blue.shade100
                                : colorScheme.primaryContainer,
                            child: Icon(
                              isDoctor
                                  ? Icons.medical_services_rounded
                                  : Icons.person,
                              color: isDoctor
                                  ? Colors.blue.shade900
                                  : colorScheme.onPrimaryContainer,
                            ),
                          ),
                          title: Row(
                            children: [
                              Text(item.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16)),
                              const Gap(8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.blue.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                  border:
                                      Border.all(color: Colors.blue.shade200),
                                ),
                                child: Text(item.role,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.blue.shade900)),
                              ),
                              const Gap(8),
                              Text('•  ${item.department}',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: colorScheme.onSurfaceVariant)),
                              const Gap(12),
                              StatusChip(label: item.status),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Row(
                              children: [
                                Text('Reg: ${item.regNo}'),
                                const Gap(16),
                                const Icon(Icons.phone,
                                    size: 14, color: Colors.grey),
                                const Gap(4),
                                Text(item.phone),
                                const Gap(16),
                                if (isDoctor) Text('Fee: ${item.feeFormatted}'),
                              ],
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (checker.can(Modules.staff, AppActions.edit))
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined),
                                  tooltip: 'Edit Profile',
                                  onPressed: () => context.go(
                                      AppRoutes.staffEdit(item.id),
                                      extra: item),
                                ),
                              if (checker.canAccessModule(Modules.appointments))
                                IconButton(
                                  icon:
                                      const Icon(Icons.calendar_month_outlined),
                                  tooltip: 'Schedules',
                                  onPressed: () =>
                                      context.go(AppRoutes.appointments),
                                ),
                              if (checker.can(Modules.staff, AppActions.delete))
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  tooltip: 'Delete Staff Member',
                                  onPressed: () => _confirmDeleteStaff(item),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
