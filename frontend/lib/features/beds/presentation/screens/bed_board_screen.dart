import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/core/printing/hms_pdf_generator.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/repositories/facility_repository.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/features/beds/presentation/widgets/ward_management_dialog.dart';

class BedBoardScreen extends ConsumerStatefulWidget {
  const BedBoardScreen({super.key});

  @override
  ConsumerState<BedBoardScreen> createState() => _BedBoardScreenState();
}

class _BedBoardScreenState extends ConsumerState<BedBoardScreen> {
  String _selectedWard = 'All Wards';

  @override
  void initState() {
    super.initState();
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() => _selectedWard = 'All Wards');
      }
    });
  }

  Future<void> _updateBedStatusForHospital(
    String bedNo,
    String newStatus,
    String message, {
    int? serverBedId,
    int? roomId,
    String? roomNo,
  }) async {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    final remoteEnabled = ref.read(backendApiClientProvider).isConfigured &&
        (ref.read(sessionProvider).user?.isHospitalScopedRemote ?? false) &&
        !hospitalKey.startsWith('local_id:');

    if (remoteEnabled && serverBedId != null && serverBedId > 0) {
      try {
        final updated = await ref
            .read(hmsRemoteRepositoryProvider)
            .updateBedStatus(serverBedId, newStatus);
        await db.hmsDao.upsertRemoteBedsCache(
          [updated],
          hospitalKey: hospitalKey,
        );
      } on BackendConnectionException {
        await db.hmsDao.updateBedStatus(
          bedNo,
          newStatus,
          serverBedId: serverBedId,
          roomId: roomId,
          roomNo: roomNo,
          hospitalKey: hospitalKey,
        );
      }
    } else {
      await db.hmsDao.updateBedStatus(
        bedNo,
        newStatus,
        serverBedId: serverBedId,
        roomId: roomId,
        roomNo: roomNo,
        hospitalKey: hospitalKey,
      );
      if (remoteEnabled) {
        await ref.read(hmsSyncServiceProvider).syncPending();
      }
    }
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    ref.invalidate(bedsListProvider);
    ref.invalidate(dashboardStatsProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Color _colorForStatus(String status) {
    switch (status.toLowerCase()) {
      case 'available':
        return Colors.green.shade600;
      case 'occupied':
        return Colors.red.shade700;
      case 'cleaning':
        return Colors.orange.shade700;
      case 'maintenance':
        return Colors.grey.shade600;
      default:
        return Colors.blue.shade600;
    }
  }

  void _showBedActionsDialog(BedModel bed) {
    final statusColor = _colorForStatus(bed.status);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.hotel, color: statusColor),
            ),
            const Gap(12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Bed ${bed.bedNo}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 18)),
                Text(
                    '${bed.ward} • ${bed.roomNo.isNotEmpty ? bed.roomNo : 'Room not set'} • ${bed.type}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Current Status: ${bed.status}',
                style:
                    TextStyle(fontWeight: FontWeight.bold, color: statusColor)),
            Text('Tariff: ₹${(bed.tariffPaise / 100).toStringAsFixed(0)} / day',
                style: const TextStyle(fontSize: 12)),
            const Divider(height: 24),
            if (bed.status == 'Occupied') ...[
              Text('Occupied By: ${bed.patientName ?? "Patient"}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('UHID: ${bed.uhid ?? "-"}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
              const Gap(16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    context.go(AppRoutes.ipd);
                  },
                  icon:
                      const Icon(Icons.medical_information_outlined, size: 18),
                  label: const Text('View Inpatient Chart'),
                ),
              ),
              const Gap(8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.orange.shade800),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _updateBedStatusForHospital(
                      bed.bedNo,
                      'Cleaning',
                      'Bed ${bed.bedNo} sent for cleaning.',
                      serverBedId: bed.effectiveServerId,
                      roomId: bed.roomId,
                      roomNo: bed.roomNo,
                    );
                  },
                  icon: const Icon(Icons.cleaning_services, size: 18),
                  label: const Text('Discharge & Send for Cleaning'),
                ),
              ),
            ] else if (bed.status == 'Available') ...[
              const Text(
                  'This bed is clean, sanitized, and ready for patient intake.'),
              const Gap(16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    context.go(AppRoutes.ipdAdmit);
                  },
                  icon: const Icon(Icons.person_add_alt_1, size: 18),
                  label: const Text('Admit Inpatient Here'),
                ),
              ),
              const Gap(8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _updateBedStatusForHospital(
                      bed.bedNo,
                      'Cleaning',
                      'Bed ${bed.bedNo} marked for cleaning.',
                      serverBedId: bed.effectiveServerId,
                      roomId: bed.roomId,
                      roomNo: bed.roomNo,
                    );
                  },
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('Mark for Cleaning'),
                ),
              ),
              const Gap(8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _updateBedStatusForHospital(
                      bed.bedNo,
                      'Maintenance',
                      'Bed ${bed.bedNo} marked for maintenance.',
                      serverBedId: bed.effectiveServerId,
                      roomId: bed.roomId,
                      roomNo: bed.roomNo,
                    );
                  },
                  icon: const Icon(Icons.build_outlined, size: 18),
                  label: const Text('Mark for Maintenance'),
                ),
              ),
            ] else if (bed.status == 'Cleaning') ...[
              const Text(
                  'Housekeeping is currently cleaning and sanitizing this bed.'),
              const Gap(16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.green.shade700),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _updateBedStatusForHospital(
                      bed.bedNo,
                      'Available',
                      'Bed ${bed.bedNo} is now Available!',
                      serverBedId: bed.effectiveServerId,
                      roomId: bed.roomId,
                      roomNo: bed.roomNo,
                    );
                  },
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('Sanitization Done — Mark Ready'),
                ),
              ),
            ] else ...[
              const Text('This bed is currently undergoing maintenance.'),
              const Gap(16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.green.shade700),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _updateBedStatusForHospital(
                      bed.bedNo,
                      'Available',
                      'Bed ${bed.bedNo} restored to Available!',
                      serverBedId: bed.effectiveServerId,
                      roomId: bed.roomId,
                      roomNo: bed.roomNo,
                    );
                  },
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('Maintenance Complete — Mark Available'),
                ),
              ),
            ],
            const Divider(height: 24),
            Row(
              children: [
                if (ref
                    .read(permissionCheckerProvider)
                    .can(Modules.beds, AppActions.edit)) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showAddEditBedDialog(bed: bed);
                      },
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit Bed'),
                    ),
                  ),
                  const Gap(8),
                ],
                if (ref
                    .read(permissionCheckerProvider)
                    .can(Modules.beds, AppActions.delete))
                  Expanded(
                    child: OutlinedButton.icon(
                      style:
                          OutlinedButton.styleFrom(foregroundColor: Colors.red),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: const Text('Delete Bed'),
                            content: Text(
                                'Are you sure you want to remove Bed ${bed.bedNo} from ${bed.ward} Ward?'),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(c, false),
                                  child: const Text('Cancel')),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red),
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('Delete'),
                              ),
                            ],
                          ),
                        );
                        if (confirm == true) {
                          final hospitalKey =
                              TenantScope.requireScopedHospitalKey(
                                  ref.read(activeHospitalKeyProvider));
                          final guard = TenantRequestGuard(hospitalKey);
                          final db = ref.read(appDatabaseProvider);
                          await db.hmsDao.deleteBed(
                            bed.id,
                            bed.bedNo,
                            hospitalKey: hospitalKey,
                          );
                          if (!guard.isStillActive(
                              ref.read(activeHospitalKeyProvider))) {
                            return;
                          }
                          ref.invalidate(bedsListProvider);
                          ref.invalidate(dashboardStatsProvider);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text('Bed ${bed.bedNo} deleted.')),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('Delete Bed'),
                    ),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<List<WardModel>> _loadActiveWardsForBedDialog(
    String hospitalKey,
  ) async {
    final guard = TenantRequestGuard(hospitalKey);
    final wards = await ref.read(facilityRepositoryProvider).listWards();
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
      throw const BackendApiException(
        'The active hospital changed while wards were loading. Please try again.',
      );
    }
    return wards.where((ward) => ward.isActive).toList(growable: false);
  }

  Future<List<RoomModel>> _loadActiveRoomsForBedDialog(
    String hospitalKey,
    int wardId,
  ) async {
    final guard = TenantRequestGuard(hospitalKey);
    final rooms =
        await ref.read(facilityRepositoryProvider).listRooms(wardId: wardId);
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
      throw const BackendApiException(
        'The active hospital changed while rooms were loading. Please try again.',
      );
    }
    return rooms.where((room) => room.active).toList(growable: false);
  }

  void _showAddEditBedDialog({BedModel? bed}) {
    final isEditing = bed != null;
    final bedNoController = TextEditingController(text: bed?.bedNo ?? '');
    final wardController = TextEditingController(text: bed?.ward ?? '');
    final typeController = TextEditingController(text: bed?.type ?? 'General');
    final tariffController = TextEditingController(
      text: bed != null ? (bed.tariffPaise / 100).toStringAsFixed(0) : '800',
    );
    String status = bed?.status ?? 'Available';
    int? selectedWardId = bed != null && bed.wardId > 0 ? bed.wardId : null;
    int? selectedRoomId = bed != null && bed.roomId > 0 ? bed.roomId : null;
    final formKey = GlobalKey<FormState>();
    final dialogHospitalKey = TenantScope.requireScopedHospitalKey(
      ref.read(activeHospitalKeyProvider),
    );
    Future<List<WardModel>> wardsFuture =
        _loadActiveWardsForBedDialog(dialogHospitalKey);
    Future<List<RoomModel>>? roomsFuture = selectedWardId == null
        ? null
        : _loadActiveRoomsForBedDialog(dialogHospitalKey, selectedWardId!);

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text(
            isEditing ? 'Edit Bed ${bed.bedNo}' : 'Add New Hospital Bed',
          ),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: bedNoController,
                    decoration: const InputDecoration(
                      labelText: 'Bed Identifier / Number *',
                      hintText: 'e.g. ICU-01, B-101',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Bed number is required'
                        : null,
                  ),
                  const Gap(12),
                  FutureBuilder<List<WardModel>>(
                    future: wardsFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                              Gap(12),
                              Text('Loading hospital wards...'),
                            ],
                          ),
                        );
                      }

                      if (snapshot.hasError) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Unable to load wards. ${snapshot.error}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () => setModalState(() {
                                  wardsFuture = _loadActiveWardsForBedDialog(
                                      dialogHospitalKey);
                                }),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('Retry'),
                              ),
                            ),
                          ],
                        );
                      }

                      final wards = snapshot.data ?? const <WardModel>[];
                      if (wards.isEmpty) {
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'No active wards available. Please create a ward first.',
                          ),
                        );
                      }

                      final matchingWard = wards.where(
                        (ward) =>
                            ward.id == selectedWardId ||
                            (selectedWardId == null &&
                                ward.name.toLowerCase() ==
                                    wardController.text.trim().toLowerCase()),
                      );
                      final currentWardId =
                          matchingWard.isEmpty ? null : matchingWard.first.id;

                      return DropdownButtonFormField<int>(
                        initialValue: currentWardId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Ward Name *',
                        ),
                        hint: const Text('Select Ward'),
                        items: wards
                            .map(
                              (ward) => DropdownMenuItem<int>(
                                value: ward.id,
                                child: Text(ward.name),
                              ),
                            )
                            .toList(growable: false),
                        validator: (value) => value == null
                            ? 'Please select an active ward'
                            : null,
                        onChanged: (wardId) {
                          if (wardId == null) return;
                          final ward = wards.firstWhere(
                            (item) => item.id == wardId,
                          );
                          setModalState(() {
                            selectedWardId = ward.id;
                            selectedRoomId = null;
                            wardController.text = ward.name;
                            roomsFuture = _loadActiveRoomsForBedDialog(
                              dialogHospitalKey,
                              ward.id,
                            );
                          });
                        },
                      );
                    },
                  ),
                  const Gap(12),
                  FutureBuilder<List<RoomModel>>(
                    future: roomsFuture,
                    builder: (context, snapshot) {
                      if (selectedWardId == null) {
                        return const InputDecorator(
                          decoration: InputDecoration(labelText: 'Room *'),
                          child: Text('Select a ward first'),
                        );
                      }
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                              Gap(12),
                              Text('Loading rooms...'),
                            ],
                          ),
                        );
                      }
                      if (snapshot.hasError) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Unable to load rooms. ${snapshot.error}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () => setModalState(() {
                                  roomsFuture = _loadActiveRoomsForBedDialog(
                                    dialogHospitalKey,
                                    selectedWardId!,
                                  );
                                }),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('Retry'),
                              ),
                            ),
                          ],
                        );
                      }
                      final rooms = snapshot.data ?? const <RoomModel>[];
                      if (rooms.isEmpty) {
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'No active rooms available in this ward. Please create a room first.',
                          ),
                        );
                      }
                      final validRoomId =
                          rooms.any((room) => room.id == selectedRoomId)
                              ? selectedRoomId
                              : null;
                      return DropdownButtonFormField<int>(
                        initialValue: validRoomId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Room *'),
                        hint: const Text('Select Room'),
                        items: rooms
                            .map((room) => DropdownMenuItem<int>(
                                  value: room.id,
                                  child: Text(
                                    '${room.roomNumber}${room.floor.isNotEmpty ? ' • Floor ${room.floor}' : ''}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(growable: false),
                        validator: (value) => value == null
                            ? 'Please select an active room'
                            : null,
                        onChanged: (roomId) {
                          setModalState(() => selectedRoomId = roomId);
                        },
                      );
                    },
                  ),
                  const Gap(12),
                  DropdownButtonFormField<String>(
                    initialValue: const [
                      'General',
                      'ICU',
                      'Private AC',
                      'Semi-Private',
                      'Emergency',
                      'Pediatric'
                    ].contains(typeController.text)
                        ? typeController.text
                        : 'General',
                    decoration: const InputDecoration(labelText: 'Bed Type'),
                    items: const [
                      DropdownMenuItem(
                          value: 'General', child: Text('General')),
                      DropdownMenuItem(
                          value: 'ICU', child: Text('ICU / Critical Care')),
                      DropdownMenuItem(
                          value: 'Private AC', child: Text('Private AC')),
                      DropdownMenuItem(
                          value: 'Semi-Private', child: Text('Semi-Private')),
                      DropdownMenuItem(
                          value: 'Emergency',
                          child: Text('Emergency / Trauma')),
                      DropdownMenuItem(
                          value: 'Pediatric', child: Text('Pediatric')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setModalState(() => typeController.text = value);
                      }
                    },
                  ),
                  const Gap(12),
                  TextFormField(
                    controller: tariffController,
                    decoration: const InputDecoration(
                      labelText: 'Daily Tariff (₹) *',
                      hintText: 'e.g. 1200',
                    ),
                    keyboardType: TextInputType.number,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Tariff is required';
                      }
                      final tariff = double.tryParse(value.trim());
                      if (tariff == null || tariff < 0) {
                        return 'Enter a valid non-negative amount';
                      }
                      return null;
                    },
                  ),
                  const Gap(12),
                  DropdownButtonFormField<String>(
                    initialValue: status,
                    decoration:
                        const InputDecoration(labelText: 'Initial Status'),
                    items: const [
                      DropdownMenuItem(
                          value: 'Available', child: Text('Available')),
                      DropdownMenuItem(
                          value: 'Cleaning', child: Text('Cleaning')),
                      DropdownMenuItem(
                          value: 'Maintenance', child: Text('Maintenance')),
                    ],
                    onChanged: (value) {
                      if (value != null) setModalState(() => status = value);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                late final List<WardModel> wards;
                try {
                  wards = await wardsFuture;
                } catch (error) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text('Unable to load active wards: $error')),
                    );
                  }
                  return;
                }
                final hospitalGuard = TenantRequestGuard(dialogHospitalKey);
                if (!hospitalGuard.isStillActive(
                  ref.read(activeHospitalKeyProvider),
                )) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                            'The active hospital changed. Reopen the bed form and try again.'),
                      ),
                    );
                  }
                  return;
                }
                final selectedWard = wards.where(
                  (ward) =>
                      ward.id == selectedWardId ||
                      (selectedWardId == null &&
                          ward.name.toLowerCase() ==
                              wardController.text.trim().toLowerCase()),
                );
                if (selectedWard.isEmpty) {
                  setModalState(() => selectedWardId = null);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Please select an active ward.'),
                    ),
                  );
                  return;
                }

                final ward = selectedWard.first;
                if (roomsFuture == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Please select a room.')),
                  );
                  return;
                }
                late final List<RoomModel> rooms;
                try {
                  rooms = await roomsFuture!;
                } catch (error) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Unable to load rooms: $error')),
                    );
                  }
                  return;
                }
                final matchingRooms = rooms.where(
                  (room) => room.id == selectedRoomId && room.wardId == ward.id,
                );
                if (matchingRooms.isEmpty) {
                  setModalState(() => selectedRoomId = null);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text(
                            'Please select an active room in the selected ward.')),
                  );
                  return;
                }
                final room = matchingRooms.first;
                final hospitalKey = dialogHospitalKey;
                final guard = TenantRequestGuard(hospitalKey);
                Navigator.pop(dialogCtx);

                final db = ref.read(appDatabaseProvider);
                final tariffPaise =
                    ((double.tryParse(tariffController.text.trim()) ?? 0) * 100)
                        .round();
                final remoteEnabled = ref
                        .read(backendApiClientProvider)
                        .isConfigured &&
                    (ref.read(sessionProvider).user?.isHospitalScopedRemote ??
                        false) &&
                    !hospitalKey.startsWith('local_id:');

                try {
                  if (isEditing) {
                    final updatedBed = bed.copyWith(
                      bedNo: bedNoController.text.trim(),
                      ward: ward.name,
                      wardId: ward.id,
                      roomId: room.id,
                      roomNo: room.roomNumber,
                      floor: int.tryParse(room.floor) ?? 0,
                      type: typeController.text.trim(),
                      tariffPaise: tariffPaise,
                      status: status,
                    );
                    final serverId = updatedBed.effectiveServerId;
                    final serverRoomId = room.serverId;
                    if (remoteEnabled &&
                        serverId > 0 &&
                        serverRoomId != null &&
                        serverRoomId > 0) {
                      try {
                        final remote = await ref
                            .read(hmsRemoteRepositoryProvider)
                            .updateBed(serverId, {
                          'roomId': serverRoomId,
                          'bedNo': updatedBed.bedNo,
                          'bedType': updatedBed.type,
                          'dailyTariffPaise': tariffPaise,
                          'status': status.trim().toUpperCase(),
                        });
                        await db.hmsDao.upsertRemoteBedsCache(
                          [remote],
                          hospitalKey: hospitalKey,
                        );
                      } on BackendConnectionException {
                        await db.hmsDao.updateBed(
                          updatedBed,
                          hospitalKey: hospitalKey,
                          enqueueSync: true,
                        );
                      }
                    } else {
                      await db.hmsDao.updateBed(
                        updatedBed,
                        hospitalKey: hospitalKey,
                        enqueueSync: remoteEnabled,
                      );
                    }
                    if (!guard
                        .isStillActive(ref.read(activeHospitalKeyProvider))) {
                      return;
                    }
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text('Bed ${updatedBed.bedNo} updated.')),
                      );
                    }
                  } else {
                    final newBed = BedModel(
                      id: 0,
                      bedNo: bedNoController.text.trim(),
                      ward: ward.name,
                      wardId: ward.id,
                      roomId: room.id,
                      roomNo: room.roomNumber,
                      floor: int.tryParse(room.floor) ?? 0,
                      type: typeController.text.trim(),
                      tariffPaise: tariffPaise,
                      status: status,
                    );
                    final serverRoomId = room.serverId;
                    if (remoteEnabled &&
                        serverRoomId != null &&
                        serverRoomId > 0) {
                      try {
                        final remote = await ref
                            .read(hmsRemoteRepositoryProvider)
                            .createBed({
                          'roomId': serverRoomId,
                          'bedNo': newBed.bedNo,
                          'bedType': newBed.type,
                          'dailyTariffPaise': tariffPaise,
                          'status': status.trim().toUpperCase(),
                        });
                        await db.hmsDao.upsertRemoteBedsCache(
                          [remote],
                          hospitalKey: hospitalKey,
                        );
                      } on BackendConnectionException {
                        await db.hmsDao.insertBed(
                          newBed,
                          hospitalKey: hospitalKey,
                          enqueueSync: true,
                        );
                      }
                    } else {
                      await db.hmsDao.insertBed(
                        newBed,
                        hospitalKey: hospitalKey,
                        enqueueSync: remoteEnabled,
                      );
                    }
                    if (!guard
                        .isStillActive(ref.read(activeHospitalKeyProvider))) {
                      return;
                    }
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Bed ${newBed.bedNo} added to ${newBed.ward} Ward.',
                          ),
                        ),
                      );
                    }
                  }
                  ref.invalidate(bedsListProvider);
                  ref.invalidate(dashboardStatsProvider);
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Could not save bed: $e'),
                        backgroundColor: Colors.red.shade800,
                      ),
                    );
                  }
                }
              },
              icon: Icon(isEditing ? Icons.check : Icons.add, size: 16),
              label: Text(isEditing ? 'Save Changes' : 'Create Bed'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bedsAsync = ref.watch(bedsListProvider);
    final checker = ref.watch(permissionCheckerProvider);
    final allBeds = bedsAsync.value ?? [];
    final wardOptions = [
      'All Wards',
      ...allBeds.map((b) => b.ward).toSet(),
    ];

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Bed & Ward Management (Bed Board)'),
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              final hosp =
                  ref.read(hospitalNameProvider).value ?? 'CareSync Hospital';
              HmsPdfGenerator.printBedCensus(
                hospitalName: hosp,
                beds: allBeds,
              );
            },
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Print Bed Census'),
          ),
          const Gap(8),
          if (checker.can(Modules.beds, AppActions.create) ||
              checker.can(Modules.beds, AppActions.edit)) ...[
            OutlinedButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const WardManagementDialog(),
              ),
              icon: const Icon(Icons.apartment_outlined, size: 18),
              label: const Text('Manage Wards & Rooms'),
            ),
            const Gap(8),
          ],
          if (checker.can(Modules.beds, AppActions.create)) ...[
            OutlinedButton.icon(
              onPressed: () => _showAddEditBedDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add Bed'),
            ),
            const Gap(8),
          ],
          if (checker.can(Modules.ipd, AppActions.create)) ...[
            FilledButton.icon(
              onPressed: () => context.go(AppRoutes.ipdAdmit),
              icon: const Icon(Icons.person_add, size: 18),
              label: const Text('Admit to Bed'),
            ),
            const Gap(16),
          ],
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Filter & Stats Card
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
                    const Icon(Icons.hotel_outlined),
                    const Gap(8),
                    const Text('Ward: ',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    DropdownButton<String>(
                      value: wardOptions.contains(_selectedWard)
                          ? _selectedWard
                          : 'All Wards',
                      underline: const SizedBox.shrink(),
                      items: wardOptions
                          .map(
                              (w) => DropdownMenuItem(value: w, child: Text(w)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedWard = v);
                      },
                    ),
                    const Spacer(),
                    // Legend
                    _buildLegendItem('Available', Colors.green.shade600),
                    const Gap(12),
                    _buildLegendItem('Occupied', Colors.red.shade700),
                    const Gap(12),
                    _buildLegendItem('Cleaning', Colors.orange.shade700),
                    const Gap(12),
                    _buildLegendItem('Maintenance', Colors.grey.shade600),
                  ],
                ),
              ),
            ),
            const Gap(20),

            // Visual Grid of Beds
            Expanded(
              child: bedsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error loading beds: $e')),
                data: (beds) {
                  final filtered = _selectedWard == 'All Wards'
                      ? beds
                      : beds.where((b) => b.ward == _selectedWard).toList();

                  if (filtered.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.hotel_outlined,
                              size: 64, color: colorScheme.outline),
                          const Gap(16),
                          Text(
                            _selectedWard == 'All Wards'
                                ? 'No beds configured yet'
                                : 'No beds in $_selectedWard',
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          const Gap(8),
                          Text(
                            'Click "Add Bed" to create wards and assign hospital beds.',
                            style:
                                TextStyle(color: colorScheme.onSurfaceVariant),
                          ),
                          const Gap(16),
                          FilledButton.icon(
                            onPressed: () => _showAddEditBedDialog(),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add Bed'),
                          ),
                        ],
                      ),
                    );
                  }

                  return GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 240,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                      mainAxisExtent: 145,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final bed = filtered[index];
                      final statusColor = _colorForStatus(bed.status);

                      return Card(
                        elevation: 1.5,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                              color: statusColor.withValues(alpha: 0.4),
                              width: 1.5),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _showBedActionsDialog(bed),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: SingleChildScrollView(
                              physics: const ClampingScrollPhysics(),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        bed.bedNo,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: statusColor.withValues(
                                              alpha: 0.15),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          bed.status,
                                          style: TextStyle(
                                            color: statusColor,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Gap(4),
                                  Text(
                                    '${bed.ward} • ${bed.roomNo.isNotEmpty ? bed.roomNo : 'Room not set'} • ${bed.type}',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: colorScheme.onSurfaceVariant),
                                  ),
                                  const Gap(12),
                                  if (bed.patientName != null) ...[
                                    Text(
                                      bed.patientName!,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      bed.uhid ?? '',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: colorScheme.onSurfaceVariant),
                                    ),
                                  ] else ...[
                                    Text(
                                      'Tariff: ₹${(bed.tariffPaise / 100).toStringAsFixed(0)}/day',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey.shade600),
                                    ),
                                  ],
                                ],
                              ),
                            ),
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

  Widget _buildLegendItem(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const Gap(4),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
