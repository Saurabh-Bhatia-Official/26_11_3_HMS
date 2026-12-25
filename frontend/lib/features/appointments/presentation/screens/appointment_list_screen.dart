import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/widgets/status_chip.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class AppointmentListScreen extends ConsumerStatefulWidget {
  const AppointmentListScreen({super.key});

  @override
  ConsumerState<AppointmentListScreen> createState() =>
      _AppointmentListScreenState();
}

class _AppointmentListScreenState extends ConsumerState<AppointmentListScreen> {
  DateTime _selectedDate = DateTime.now();
  String _doctorFilter = 'All Doctors';
  String _specializationFilter = 'All Specializations';

  @override
  void initState() {
    super.initState();
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() {
          _doctorFilter = 'All Doctors';
          _specializationFilter = 'All Specializations';
        });
      }
    });
  }

  String _doctorLabel(AppointmentModel item) {
    final doctorName = item.doctorName.trim();
    final department = item.department.trim();
    if (department.isEmpty ||
        doctorName.endsWith('($department)') ||
        doctorName.endsWith('— $department')) {
      return doctorName;
    }
    return '$doctorName — $department';
  }

  /// Only expose forward, operationally valid status changes.
  /// OPD creation itself performs the In Consultation workflow transition.
  List<String> _nextAppointmentStatuses(AppointmentModel item) {
    final status = item.status
        .trim()
        .toLowerCase()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ');
    return switch (status) {
      'scheduled' => const ['Confirmed', 'Cancelled'],
      'confirmed' => const ['Checked In', 'Cancelled'],
      // OPD creation owns the Checked In -> In Consultation transition.
      'in consultation' => const ['Completed'],
      _ => const [],
    };
  }

  Future<void> _updateStatus(AppointmentModel item, String newStatus) async {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    try {
      await db.hmsDao.updateAppointmentStatus(
        item.id,
        newStatus,
        hospitalKey: hospitalKey,
      );
    } catch (e) {
      if (!mounted ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update appointment status: $e')),
      );
      return;
    }
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    ref.invalidate(appointmentsListProvider);
    ref.invalidate(dashboardStatsProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Appointment #${item.tokenNo} saved locally as $newStatus. It will sync when the connection is available.',
          ),
          backgroundColor: Colors.teal.shade800,
        ),
      );
    }
  }

  void _confirmDeleteAppointment(AppointmentModel item) {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cancel Appointment #${item.tokenNo}?'),
        content: Text(
          'Are you sure you want to cancel and remove appointment #${item.tokenNo} for ${item.patientName} (${item.uhid}) with ${item.doctorName}?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Back')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () async {
              Navigator.pop(ctx);
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              final db = ref.read(appDatabaseProvider);
              await db.hmsDao.deleteAppointment(
                item.id,
                item.patientName,
                hospitalKey: hospitalKey,
              );
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              if ((ref.read(sessionProvider).user?.isHospitalScopedRemote ??
                      false) &&
                  !hospitalKey.startsWith('local_id:')) {
                await ref.read(hmsSyncServiceProvider).syncPending();
                if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                  return;
                }
              }
              ref.invalidate(appointmentsListProvider);
              ref.invalidate(dashboardStatsProvider);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                        'Appointment #${item.tokenNo} for ${item.patientName} cancelled and deleted.'),
                    backgroundColor: Colors.red.shade800,
                  ),
                );
              }
            },
            child: const Text('Cancel Appointment'),
          ),
        ],
      ),
    );
  }

  Future<void> _printAppointment(AppointmentModel item) async {
    try {
      final hospitalName =
          ref.read(hospitalNameProvider).value ?? 'CareSync Hospital';
      final pdf = pw.Document();

      pdf.addPage(
        pw.Page(
          margin: const pw.EdgeInsets.all(32),
          build: (context) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  hospitalName,
                  style: const pw.TextStyle(
                    fontSize: 20,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 6),
                pw.Text(
                  'APPOINTMENT TOKEN',
                  style: const pw.TextStyle(fontSize: 12),
                ),
                pw.Divider(),
                pw.SizedBox(height: 12),
                pw.Text(
                  'TOKEN #${item.tokenNo}',
                  style: const pw.TextStyle(
                    fontSize: 28,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 20),
                _printDetail('Patient Name', item.patientName),
                _printDetail('UHID', item.uhid),
                _printDetail('Doctor', item.doctorName),
                _printDetail('Department', item.department),
                _printDetail('Appointment Date', item.date),
                _printDetail('Time Slot', item.timeSlot),
                _printDetail('Visit Type', item.visitType),
                if (item.notes.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 12),
                  _printDetail('Booking Notes', item.notes),
                ],
                pw.Spacer(),
                pw.Divider(),
                pw.SizedBox(height: 8),
                pw.Text(
                  'Please arrive before your appointment time.',
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 5),
                pw.Text(
                  'Thank you for choosing CareSync.',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(onLayout: (format) async => pdf.save());

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Print preview opened for Token #${item.tokenNo}.'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to print token: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  pw.Widget _printDetail(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 6),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 120,
            child: pw.Text(
              label,
              style: const pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.Expanded(child: pw.Text(value)),
        ],
      ),
    );
  }

  Future<void> _startOpd(AppointmentModel item) async {
    final status = item.status
        .trim()
        .toLowerCase()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ');
    const opdEligibleStatuses = {'checked in', 'in consultation'};
    if (!opdEligibleStatuses.contains(status)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'OPD cannot start for an appointment with status "${item.status}".',
          ),
        ),
      );
      return;
    }

    final isResuming = status == 'in consultation';
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    try {
      final db = ref.read(appDatabaseProvider);
      final visitId = await db.hmsDao.startOpdForAppointment(
        item,
        hospitalKey: hospitalKey,
      );
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      final isRemoteUser = ref.read(sessionProvider).user?.isRemote ?? false;
      final isHospitalRemote =
          isRemoteUser && !hospitalKey.startsWith('local_id:');
      if (isHospitalRemote) {
        final visit =
            await db.hmsDao.getOpdVisitById(visitId, hospitalKey: hospitalKey);
        final patient = await db.patientsDao
            .findPatientByUhid(item.uhid, hospitalKey: hospitalKey);
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        if (visit == null || patient == null) {
          throw const BackendApiException(
              'The patient must be synced before this visit can be synced.');
        }
        final api = ref.read(backendApiClientProvider);
        final doctorPage = await api.get('/api/v1/doctors', query: {
          'active': 'true',
          'page': '0',
          'size': '100',
        });
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
          throw const TenantContextException(
              'Hospital context changed while syncing OPD start.');
        }
        final doctorItems = doctorPage is Map ? doctorPage['items'] : null;
        final doctorMatches = doctorItems is List
            ? doctorItems.whereType<Map>().where((d) {
                final map = Map<String, dynamic>.from(d);
                if (!TenantScope.snapshotMatchesHospitalKey(map, hospitalKey)) {
                  return false;
                }
                final nameMatches =
                    map['displayName']?.toString().trim().toLowerCase() ==
                        item.doctorName.trim().toLowerCase();
                if (!nameMatches) return false;
                final expectedDept = item.department.trim().toLowerCase();
                if (expectedDept.isEmpty) return true;
                final backendDept =
                    (map['departmentName']?.toString().trim().isNotEmpty == true
                            ? map['departmentName']
                            : map['specialization'])
                        ?.toString()
                        .trim()
                        .toLowerCase();
                return backendDept == expectedDept;
              }).toList()
            : <Map>[];
        if (doctorMatches.length != 1) {
          throw const BackendApiException(
            'The selected doctor cannot be matched uniquely to an active backend doctor profile.',
          );
        }
        final doctor = doctorMatches.single;
        final visitDay = DateTime.tryParse(item.date)?.toLocal();
        final appointments = await api.get('/api/v1/appointments', query: {
          'patientUuid': patient.uuid,
          'doctorUuid': doctor['id'].toString(),
          'page': '0',
          'size': '100',
        });
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
          throw const TenantContextException(
              'Hospital context changed while syncing OPD start.');
        }
        final appointmentItems =
            appointments is Map ? appointments['items'] : null;
        final matchingAppointments = appointmentItems is List
            ? appointmentItems.whereType<Map>().where((a) {
                final map = Map<String, dynamic>.from(a);
                if (!TenantScope.snapshotMatchesHospitalKey(map, hospitalKey)) {
                  return false;
                }
                final startsAt =
                    DateTime.tryParse(map['startsAt']?.toString() ?? '')
                        ?.toLocal();
                return startsAt != null &&
                    visitDay != null &&
                    startsAt.year == visitDay.year &&
                    startsAt.month == visitDay.month &&
                    startsAt.day == visitDay.day &&
                    map['status'] == 'CHECKED_IN';
              }).toList()
            : <Map>[];
        if (matchingAppointments.length > 1) {
          throw const BackendApiException(
            'More than one backend appointment matches this local visit; it was kept local to avoid linking the wrong record.',
          );
        }
        final appointmentUuid = matchingAppointments.length == 1
            ? matchingAppointments.single['appointmentUuid']?.toString()
            : null;
        await db.hmsDao.enqueueSyncOperation(
          operationId: visit.uuid,
          resourceType: 'visit',
          method: 'POST',
          path: '/api/v1/opd/visits',
          payloadJson: jsonEncode({
            'uuid': visit.uuid,
            if (appointmentUuid == null) 'patientUuid': patient.uuid,
            if (appointmentUuid == null) 'doctorUuid': doctor['id'],
            if (appointmentUuid == null)
              'departmentUuid': doctor['departmentId'],
            if (appointmentUuid != null) 'appointmentUuid': appointmentUuid,
            'visitDate':
                (visitDay ?? DateTime.now()).toIso8601String().substring(0, 10),
            'localVisitId': visitId,
          }),
          hospitalKey: hospitalKey,
        );
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        final errors = await ref.read(hmsSyncServiceProvider).syncPending();
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        if (errors.isNotEmpty) throw BackendApiException(errors.first);
      }
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      ref.invalidate(opdQueueProvider);
      ref.invalidate(appointmentsListProvider);
      ref.invalidate(dashboardStatsProvider);
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isResuming
                ? 'Resuming consultation for ${item.patientName}.'
                : 'OPD started for ${item.patientName}.',
          ),
        ),
      );

      if (isResuming) {
        context.go(AppRoutes.opdConsultationPath(visitId));
      } else {
        context.go(AppRoutes.opd);
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start OPD: $e')),
      );
    }
  }

  bool _matchesSelectedFilters(
    AppointmentModel appointment,
    List<StaffModel> doctorStaff,
  ) {
    final normalizedDoctorFilter = _doctorFilter.trim().toLowerCase();
    bool matchesDoctor = true;
    if (_doctorFilter != 'All Doctors') {
      final selectedDoctor = doctorStaff
          .where((d) => d.name.trim().toLowerCase() == normalizedDoctorFilter)
          .firstOrNull;
      final aptUuid = appointment.doctorUuid.trim();
      final docUuid = selectedDoctor?.uuid.trim() ?? '';
      if (aptUuid.isNotEmpty && docUuid.isNotEmpty && aptUuid == docUuid) {
        matchesDoctor = true;
      } else {
        matchesDoctor = appointment.doctorName.trim().toLowerCase() ==
            normalizedDoctorFilter;
      }
    }

    if (_specializationFilter == 'All Specializations') {
      return matchesDoctor;
    }
    final expectedDept = _specializationFilter.trim().toLowerCase();
    final rawAptDept = appointment.department.trim().toLowerCase();
    if (rawAptDept.isNotEmpty) {
      return matchesDoctor && rawAptDept == expectedDept;
    }
    // Remote appointments historically omitted department; fall back to the
    // matching doctor's department/specialization from staff records.
    final doctorMatch = doctorStaff.where((d) {
      final aptUuid = appointment.doctorUuid.trim();
      if (aptUuid.isNotEmpty && d.uuid.trim() == aptUuid) return true;
      return d.name.trim().toLowerCase() ==
          appointment.doctorName.trim().toLowerCase();
    }).firstOrNull;
    final resolvedDept = doctorMatch?.department.trim().toLowerCase() ?? '';
    return matchesDoctor && resolvedDept == expectedDept;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appointmentsAsync = ref.watch(appointmentsListProvider);
    final staffAsync = ref.watch(staffListProvider);

    final staffList = staffAsync.value ?? [];

    final doctorStaff = staffList
        .where((s) => s.role.toLowerCase().contains('doctor'))
        .toList();

    final specializationOptions = [
      'All Specializations',
      ...doctorStaff
          .map((s) => s.department.trim())
          .where((department) => department.isNotEmpty)
          .toSet()
          .toList()
        ..sort(),
    ];

    final availableDoctors = doctorStaff.where((doctor) {
      return _specializationFilter == 'All Specializations' ||
          doctor.department.trim() == _specializationFilter;
    }).toList();

    final doctorOptions = [
      'All Doctors',
      ...availableDoctors.map((doctor) => doctor.name).toSet(),
    ];

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Appointments & Doctor Queues'),
        actions: [
          FilledButton.icon(
            onPressed: () => context.go(AppRoutes.appointmentsNew),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Book Appointment'),
          ),
          const Gap(16),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // Filter Bar
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    // Date selector
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text(
                        'Date: ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}',
                      ),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime.now().subtract(
                            const Duration(days: 30),
                          ),
                          lastDate: DateTime.now().add(
                            const Duration(days: 90),
                          ),
                        );
                        if (picked != null) {
                          setState(() => _selectedDate = picked);
                        }
                      },
                    ),
                    const Gap(16),

                    // Doctor dropdown

// Doctor dropdown
                    DropdownButton<String>(
                      value: doctorOptions.contains(_doctorFilter)
                          ? _doctorFilter
                          : 'All Doctors',
                      underline: const SizedBox.shrink(),
                      hint: const Text('Select Doctor'),
                      items: doctorOptions.map((doctor) {
                        return DropdownMenuItem(
                          value: doctor,
                          child: Text(doctor),
                        );
                      }).toList(),
                      onChanged: (value) {
                        if (value == null) return;

                        setState(() {
                          _doctorFilter = value;
                          if (value == 'All Doctors') {
                            _specializationFilter = 'All Specializations';
                          }
                        });
                      },
                    ),

                    const Gap(16),

// Specialization dropdown
                    DropdownButton<String>(
                      value:
                          specializationOptions.contains(_specializationFilter)
                              ? _specializationFilter
                              : 'All Specializations',
                      underline: const SizedBox.shrink(),
                      hint: const Text('Select Specialization'),
                      items: specializationOptions.map((specialization) {
                        return DropdownMenuItem(
                          value: specialization,
                          child: Text(specialization),
                        );
                      }).toList(),
                      onChanged: (value) {
                        if (value == null) return;

                        setState(() {
                          _specializationFilter = value;

                          if (_doctorFilter != 'All Doctors') {
                            final doctorStillMatches = doctorStaff.any(
                              (doctor) =>
                                  doctor.name == _doctorFilter &&
                                  (value == 'All Specializations' ||
                                      doctor.department.trim() == value),
                            );

                            if (!doctorStillMatches) {
                              _doctorFilter = 'All Doctors';
                            }
                          }
                        });
                      },
                    ),

                    const Spacer(),

                    // Summary counts
                    appointmentsAsync.when(
                      data: (list) {
                        final filtered = list
                            .where((appointment) => _matchesSelectedFilters(
                                  appointment,
                                  doctorStaff,
                                ))
                            .toList();
                        return Text(
                          'Total: ${filtered.length} Slots Booked',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        );
                      },
                      loading: () => const SizedBox.shrink(),
                      error: (_, __) => const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
            const Gap(16),

            // Appointments Table
            Expanded(
              child: appointmentsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) =>
                    Center(child: Text('Error loading appointments: $e')),
                data: (appointments) {
                  final filtered = appointments
                      .where((appointment) => _matchesSelectedFilters(
                            appointment,
                            doctorStaff,
                          ))
                      .toList();

                  if (filtered.isEmpty) {
                    return const Center(
                      child: Text('No appointments booked for this filter.'),
                    );
                  }

                  return Card(
                    elevation: 1,
                    clipBehavior: Clip.antiAlias,
                    child: ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 8,
                          ),
                          leading: CircleAvatar(
                            radius: 20,
                            backgroundColor: colorScheme.primaryContainer,
                            child: Text(
                              '#${item.tokenNo}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          title: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                item.patientName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                item.uhid,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              StatusChip(label: item.status),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.access_time,
                                      size: 14,
                                      color: Colors.grey,
                                    ),
                                    const Gap(4),
                                    Text(item.timeSlot),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.person_pin,
                                      size: 14,
                                      color: Colors.grey,
                                    ),
                                    const Gap(4),
                                    Text(_doctorLabel(item)),
                                  ],
                                ),
                                Text('Type: ${item.visitType}'),
                              ],
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                tooltip: 'Edit Appointment',
                                onPressed: () {
                                  context.go(
                                    AppRoutes.appointmentsNew,
                                    extra: item,
                                  );
                                },
                              ),
                              PopupMenuButton<String>(
                                tooltip: 'Update Appointment Status',
                                icon: const Icon(Icons.edit_note, size: 20),
                                onSelected: (status) =>
                                    _updateStatus(item, status),
                                itemBuilder: (ctx) =>
                                    _nextAppointmentStatuses(item)
                                        .map(
                                          (s) => PopupMenuItem(
                                            value: s,
                                            child: Text(s),
                                          ),
                                        )
                                        .toList(),
                                enabled:
                                    _nextAppointmentStatuses(item).isNotEmpty,
                              ),
                              IconButton(
                                icon: const Icon(Icons.print_outlined),
                                tooltip: 'Print Token Slip',
                                onPressed: () => _printAppointment(item),
                              ),
                              const Gap(4),
                              FilledButton.tonal(
                                // Cancelled appointments must never enter OPD.
                                onPressed: const {
                                  'checked in',
                                  'checked-in',
                                  'checked_in',
                                  'in consultation',
                                }.contains(
                                  item.status.trim().toLowerCase(),
                                )
                                    ? () => _startOpd(item)
                                    : null,
                                child: Text(
                                  item.status.trim().toLowerCase() ==
                                          'in consultation'
                                      ? 'Resume OPD'
                                      : 'Start OPD',
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.red,
                                  size: 20,
                                ),
                                tooltip: 'Cancel / Delete Appointment',
                                onPressed: () =>
                                    _confirmDeleteAppointment(item),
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
