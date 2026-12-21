import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/widgets/status_chip.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';

class IpdListScreen extends ConsumerStatefulWidget {
  const IpdListScreen({super.key});

  @override
  ConsumerState<IpdListScreen> createState() => _IpdListScreenState();
}

class _IpdListScreenState extends ConsumerState<IpdListScreen> {
  String _selectedWard = 'All Wards';
  String _selectedStatus = 'Active';

  @override
  void initState() {
    super.initState();
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() {
          _selectedWard = 'All Wards';
          _selectedStatus = 'Active';
        });
      }
    });
  }

  String _normalizeWard(String value) {
    final trimmed = value.trim().toLowerCase();
    return trimmed.endsWith(' ward')
        ? trimmed.substring(0, trimmed.length - 5).trim()
        : trimmed;
  }

  bool _matchesStatus(IpdAdmissionModel admission) {
    final status = admission.status.trim().toLowerCase();
    return switch (_selectedStatus) {
      'Active' => status == 'admitted',
      'Discharged' => status == 'discharged',
      'Cancelled' => status == 'cancelled',
      _ => true,
    };
  }

  Future<void> _dischargePatient(IpdAdmissionModel item) async {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    await db.hmsDao.quickDischargePatient(
      item.id,
      item.bedNo,
      admissionUuid: item.uuid,
      summary: item.diagnosis,
      hospitalKey: hospitalKey,
    );
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    if ((ref.read(sessionProvider).user?.isHospitalScopedRemote ?? false) &&
        !hospitalKey.startsWith('local_id:')) {
      await ref.read(hmsSyncServiceProvider).syncPending();
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    }
    ref.invalidate(ipdAdmissionsListProvider);
    ref.invalidate(bedsListProvider);
    ref.invalidate(dashboardStatsProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              '${item.patientName} discharged. Bed ${item.bedNo} marked for cleaning.'),
          backgroundColor: Colors.teal.shade800,
        ),
      );
    }
  }

  Future<void> _confirmCancelAdmission(IpdAdmissionModel item) async {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final user = ref.read(sessionProvider).user;
    final role = user?.role.toUpperCase() ?? '';
    if (!{'ADMIN', 'HOSPITAL_SUPER_ADMIN', 'HOSPITAL_ADMIN', 'DOCTOR'}
        .contains(role)) return;
    final reason = TextEditingController();
    final acceptedReason = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
                title: Text('Cancel Admission for ${item.patientName}?'),
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                          'The admission will remain in history with CANCELLED status. Cancellation is unavailable after nursing or treatment records exist.'),
                      const Gap(12),
                      TextField(
                          controller: reason,
                          maxLength: 4000,
                          maxLines: 3,
                          onChanged: (_) => refresh(() {}),
                          decoration: const InputDecoration(
                              labelText: 'Cancellation reason',
                              border: OutlineInputBorder())),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Back')),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade700),
                    onPressed: reason.text.trim().isEmpty
                        ? null
                        : () => Navigator.pop(ctx, reason.text.trim()),
                    child: const Text('Cancel Admission'),
                  ),
                ],
              )),
    );
    if (acceptedReason == null || acceptedReason.trim().isEmpty) {
      reason.dispose();
      return;
    }
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
      reason.dispose();
      return;
    }
    final isHospitalRemote =
        (user?.isRemote ?? false) && !hospitalKey.startsWith('local_id:');
    try {
      await ref.read(appDatabaseProvider).hmsDao.cancelIpdAdmission(
            admission: item,
            reason: acceptedReason,
            actor: role.toLowerCase(),
            remoteSession: isHospitalRemote,
            hospitalKey: hospitalKey,
          );
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      final syncErrors = isHospitalRemote
          ? await ref.read(hmsSyncServiceProvider).syncPending()
          : const <String>[];
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      ref.invalidate(ipdAdmissionsListProvider);
      ref.invalidate(bedsListProvider);
      ref.invalidate(dashboardStatsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(syncErrors.isEmpty
                ? 'Admission for ${item.patientName} cancelled.'
                : 'Cancellation saved locally; server sync is pending: ${syncErrors.first}'),
            backgroundColor: syncErrors.isEmpty
                ? Colors.teal.shade800
                : Colors.orange.shade800,
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(error.toString()),
              backgroundColor: Colors.red.shade800),
        );
      }
    } finally {
      reason.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final admissionsAsync = ref.watch(ipdAdmissionsListProvider);
    final bedsAsync = ref.watch(bedsListProvider);

    final admissions = admissionsAsync.value ?? [];
    final beds = bedsAsync.value ?? [];
    final wardSet = <String>{
      for (final a in admissions)
        if (a.ward.trim().isNotEmpty) a.ward.trim(),
      for (final b in beds)
        if (b.ward.trim().isNotEmpty) b.ward.trim(),
    };
    final sortedWards = wardSet.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final wardOptions = ['All Wards', ...sortedWards];

    final activeInpatientsCount = admissions
        .where((a) => a.status.trim().toLowerCase() == 'admitted')
        .length;

    final isCompactBar = MediaQuery.sizeOf(context).width < 680;
    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text(
          'Inpatient (IPD) Admissions & Wards',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: isCompactBar
            ? [
                IconButton(
                  tooltip: 'Refresh admissions',
                  icon: const Icon(Icons.refresh),
                  onPressed: () {
                    ref.invalidate(ipdAdmissionsListProvider);
                    ref.invalidate(bedsListProvider);
                  },
                ),
                IconButton(
                  tooltip: 'Bed Board',
                  icon: const Icon(Icons.bed_outlined),
                  onPressed: () => context.go(AppRoutes.beds),
                ),
                IconButton(
                  tooltip: 'Admit Patient',
                  icon: const Icon(Icons.add),
                  onPressed: () => context.go(AppRoutes.ipdAdmit),
                ),
              ]
            : [
                IconButton(
                  tooltip: 'Refresh admissions',
                  icon: const Icon(Icons.refresh),
                  onPressed: () {
                    ref.invalidate(ipdAdmissionsListProvider);
                    ref.invalidate(bedsListProvider);
                  },
                ),
                const Gap(4),
                OutlinedButton.icon(
                  onPressed: () => context.go(AppRoutes.beds),
                  icon: const Icon(Icons.bed_outlined, size: 18),
                  label: const Text('Bed Board'),
                ),
                const Gap(12),
                FilledButton.icon(
                  onPressed: () => context.go(AppRoutes.ipdAdmit),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Admit Patient'),
                ),
                const Gap(16),
              ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.apartment, size: 20),
                            const Gap(8),
                            const Text('Ward: ',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            DropdownButton<String>(
                              value: wardOptions.contains(_selectedWard)
                                  ? _selectedWard
                                  : 'All Wards',
                              underline: const SizedBox.shrink(),
                              items: wardOptions
                                  .map((w) => DropdownMenuItem(
                                      value: w, child: Text(w)))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _selectedWard = v);
                                }
                              },
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.filter_list, size: 20),
                            const Gap(8),
                            const Text('Status: ',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            DropdownButton<String>(
                              value: _selectedStatus,
                              underline: const SizedBox.shrink(),
                              items: const [
                                DropdownMenuItem(
                                    value: 'Active',
                                    child: Text('Active Inpatients')),
                                DropdownMenuItem(
                                    value: 'All', child: Text('All Records')),
                                DropdownMenuItem(
                                    value: 'Discharged',
                                    child: Text('Discharged')),
                                DropdownMenuItem(
                                    value: 'Cancelled',
                                    child: Text('Cancelled')),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _selectedStatus = v);
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                    admissionsAsync.when(
                      data: (list) => Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Total Inpatients: $activeInpatientsCount',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.primary),
                          ),
                          if (list.length != activeInpatientsCount)
                            Text(
                              '(${list.length} total records)',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: colorScheme.onSurfaceVariant),
                            ),
                        ],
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
              child: admissionsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) =>
                    Center(child: Text('Error loading IPD admissions: $e')),
                data: (admissions) {
                  final filtered = admissions.where((a) {
                    if (!_matchesStatus(a)) return false;
                    if (_selectedWard == 'All Wards') return true;
                    return _normalizeWard(a.ward) ==
                        _normalizeWard(_selectedWard);
                  }).toList();

                  if (filtered.isEmpty) {
                    final hasOtherRecords =
                        admissions.isNotEmpty && _selectedStatus == 'Active';
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.hotel_outlined,
                            size: 48,
                            color: colorScheme.outline,
                          ),
                          const Gap(12),
                          Text(
                            hasOtherRecords
                                ? 'No active inpatient admissions in this filter.'
                                : 'No active inpatient admissions.',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Gap(6),
                          Text(
                            hasOtherRecords
                                ? 'Switch Status filter to "All Records" to view discharged or cancelled stays.'
                                : 'Admit a patient to assign a bed from the Bed Board and track their stay.',
                            style: TextStyle(
                              color: colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const Gap(16),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              FilledButton.icon(
                                onPressed: () => context.go(AppRoutes.ipdAdmit),
                                icon: const Icon(Icons.person_add_alt_1,
                                    size: 18),
                                label: const Text('Admit Patient'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => context.go(AppRoutes.beds),
                                icon: const Icon(Icons.bed_outlined, size: 18),
                                label: const Text('Open Bed Board'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }

                  return ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Gap(10),
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      final canCancel =
                          item.status.toUpperCase() == 'ADMITTED' &&
                              {
                                'ADMIN',
                                'HOSPITAL_SUPER_ADMIN',
                                'HOSPITAL_ADMIN',
                                'DOCTOR',
                              }.contains(
                                (ref.watch(sessionProvider).user?.role ?? '')
                                    .toUpperCase(),
                              );
                      final bedLocation = [
                        if (item.ward.isNotEmpty) 'Ward: ${item.ward}',
                        if (item.roomNo.isNotEmpty) 'Room: ${item.roomNo}',
                        if (item.bedNo.isNotEmpty) 'Bed: ${item.bedNo}',
                      ].join(' • ');

                      return Card(
                        elevation: 0,
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: colorScheme.outlineVariant),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Header: Patient name, UHID, admission number, status
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 10,
                                runSpacing: 6,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      CircleAvatar(
                                        radius: 18,
                                        backgroundColor:
                                            colorScheme.primaryContainer,
                                        child: Icon(
                                          Icons.hotel_rounded,
                                          size: 18,
                                          color: colorScheme.onPrimaryContainer,
                                        ),
                                      ),
                                      Text(
                                        item.patientName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15.5,
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: colorScheme
                                              .surfaceContainerHighest,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          item.uhid,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                      if (item.admissionNumber.isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.blue.shade50,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                                color: Colors.blue.shade200),
                                          ),
                                          child: Text(
                                            item.admissionNumber,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.blue.shade900,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  StatusChip(label: item.status),
                                ],
                              ),
                              const Gap(10),

                              // Details: Admission date, doctor, ward, room, bed
                              Wrap(
                                spacing: 14,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    'Admitted: ${item.admitDate} (${item.days} day${item.days == 1 ? '' : 's'})',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  Text(
                                    'Doctor: ${item.doctorName.isNotEmpty ? item.doctorName : 'Unassigned'}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  if (bedLocation.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.blue.shade50,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        bedLocation,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.blue.shade900,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const Divider(height: 18),

                              // Financial summary + actions
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  Wrap(
                                    spacing: 16,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        'Advance: ${item.depositFormatted}',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.green.shade800,
                                        ),
                                      ),
                                      if (item.payableAmountPaise > 0) ...[
                                        Text(
                                          'Total Payable: ${item.payableFormatted}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          'Remaining: ${item.remainingBalanceFormatted}',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                item.remainingBalancePaise > 0
                                                    ? Colors.orange.shade900
                                                    : Colors.green.shade800,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (item.status.toUpperCase() ==
                                          'ADMITTED')
                                        OutlinedButton.icon(
                                          icon: const Icon(
                                              Icons.check_circle_outline,
                                              size: 16),
                                          label: const Text('Discharge'),
                                          onPressed: () =>
                                              _dischargePatient(item),
                                        ),
                                      FilledButton.tonal(
                                        onPressed: () =>
                                            context.go('/ipd/${item.id}'),
                                        child: const Text('View Stay & MAR'),
                                      ),
                                      if (canCancel)
                                        IconButton(
                                          icon: const Icon(
                                              Icons.cancel_outlined,
                                              color: Colors.red,
                                              size: 20),
                                          tooltip: 'Cancel Admission',
                                          onPressed: () =>
                                              _confirmCancelAdmission(item),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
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
