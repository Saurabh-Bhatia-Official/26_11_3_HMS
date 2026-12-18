import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/features/staff/presentation/widgets/doctor_schedule_dialog.dart';
import 'package:uuid/uuid.dart';

class AppointmentFormScreen extends ConsumerStatefulWidget {
  const AppointmentFormScreen({
    super.key,
    this.appointment,
  });
  final AppointmentModel? appointment;

  @override
  ConsumerState<AppointmentFormScreen> createState() =>
      _AppointmentFormScreenState();
}

class _AppointmentFormScreenState extends ConsumerState<AppointmentFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _patientSearchController = TextEditingController();
  final _notesController = TextEditingController();

  List<StaffModel> _availableDoctors(List<StaffModel> staff) {
    return staff
        .where((member) => member.role.toLowerCase().contains('doctor'))
        .toList();
  }

  DateTime _selectedDate = DateTime.now();
  int? _selectedDoctorId;
  String _selectedSlot = '10:00 AM';
  String _visitType = 'Scheduled Consultation';
  String? _initialHospitalKey;

  int _availabilityEpoch = 0;
  String? _slotsLoadedKey;
  String? _resolvedDoctorUuid;
  String? _cachedDoctorsHospitalKey;
  List<StaffModel>? _cachedRemoteDoctors;
  List<Map<String, dynamic>> _serverSlots = const [];
  String? _selectedStartsAtIso;
  bool _slotsLoading = false;
  bool _slotsOfflineFallback = false;
  bool _allDaySlotsPassed = false;
  String? _slotsError;

  final List<String> _slots = [
    '09:00 AM',
    '09:20 AM',
    '09:40 AM',
    '10:00 AM',
    '10:20 AM',
    '10:40 AM',
    '11:00 AM',
    '11:20 AM',
    '11:40 AM',
    '02:00 PM',
    '02:20 PM',
    '02:40 PM',
  ];

  @override
  void initState() {
    super.initState();
    _initialHospitalKey = ref.read(activeHospitalKeyProvider);
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() {
          _selectedDoctorId = null;
          _availabilityEpoch++;
          _slotsLoadedKey = null;
          _resolvedDoctorUuid = null;
          _cachedDoctorsHospitalKey = null;
          _cachedRemoteDoctors = null;
          _serverSlots = const [];
          _selectedStartsAtIso = null;
          _slotsLoading = false;
          _slotsOfflineFallback = false;
          _allDaySlotsPassed = false;
          _slotsError = null;
          if (widget.appointment == null) {
            _patientSearchController.clear();
            _notesController.clear();
          }
        });
      }
    });
    final appointment = widget.appointment;
    if (appointment == null) return;

    _patientSearchController.text =
        appointment.uhid.trim().toUpperCase() == 'WALK-IN'
            ? appointment.patientName
            : '${appointment.patientName} (${appointment.uhid})';
    _notesController.text = appointment.notes;
    _selectedDate = _parseAppointmentDate(appointment.date) ?? DateTime.now();
    _selectedSlot = appointment.timeSlot;
    _visitType = appointment.visitType;
  }

  DateTime? _parseAppointmentDate(String value) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed;

    final parts = value.split('/');
    if (parts.length != 3) return null;
    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    if (day == null || month == null || year == null) return null;

    return DateTime(year, month, day);
  }

  int? _slotToMinutes(String value) {
    final match = RegExp(
      r'^\s*(\d{1,2}):(\d{2})\s*(AM|PM)\s*$',
      caseSensitive: false,
    ).firstMatch(value);

    if (match == null) return null;

    var hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    final period = match.group(3)!.toUpperCase();

    if (hour < 1 || hour > 12 || minute < 0 || minute > 59) {
      return null;
    }

    if (period == 'PM' && hour != 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;

    return hour * 60 + minute;
  }

  Future<bool> _isSlotAlreadyBooked({
    required AppDatabase db,
    required String hospitalKey,
    required String doctorName,
    required DateTime date,
    required String timeSlot,
    int excludeAppointmentId = 0,
  }) async {
    final rows = await db.customSelect(
      '''
      SELECT id, doctor_name, date, time_slot, status
      FROM appointments
      WHERE hospital_key = ?
      ''',
      variables: [Variable.withString(hospitalKey)],
    ).get();

    final selectedDate = DateTime(date.year, date.month, date.day);
    final selectedMinutes = _slotToMinutes(timeSlot);

    if (selectedMinutes == null) {
      throw FormatException('Invalid appointment time slot: $timeSlot');
    }

    for (final row in rows) {
      final data = row.data;

      final id = data['id'] as int;
      if (id == excludeAppointmentId) continue;

      final status = (data['status'] as String? ?? '').trim().toLowerCase();

      if (status == 'cancelled' || status == 'canceled') {
        continue;
      }

      final existingDoctor =
          (data['doctor_name'] as String? ?? '').trim().toLowerCase();

      if (existingDoctor != doctorName.trim().toLowerCase()) {
        continue;
      }

      final existingDate = _parseAppointmentDate(
        data['date'] as String? ?? '',
      );

      if (existingDate == null) continue;

      final normalizedExistingDate = DateTime(
        existingDate.year,
        existingDate.month,
        existingDate.day,
      );

      if (normalizedExistingDate != selectedDate) continue;

      final existingMinutes = _slotToMinutes(
        data['time_slot'] as String? ?? '',
      );

      if (existingMinutes == selectedMinutes) {
        return true;
      }
    }

    return false;
  }

  @override
  void dispose() {
    _patientSearchController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  bool _isRemoteModeActive(String? hospitalKey) {
    return ref.read(backendApiClientProvider).isConfigured &&
        (ref.read(sessionProvider).user?.isHospitalScopedRemote ?? false) &&
        hospitalKey != null &&
        !hospitalKey.startsWith('local_id:');
  }

  static String _formatIsoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String _availabilityRequestKey(String hospitalKey, StaffModel doctor) =>
      '$hospitalKey|${doctor.id}|${doctor.uuid}|${_formatIsoDate(_selectedDate)}';

  static String _formatTime24To12(String? rawTime) {
    if (rawTime == null || rawTime.trim().isEmpty) return '';
    final parts = rawTime.trim().split(':');
    final h24 = int.tryParse(parts[0]);
    final min = parts.length > 1 ? int.tryParse(parts[1]) : 0;
    if (h24 == null || min == null) return rawTime;
    final period = h24 >= 12 ? 'PM' : 'AM';
    final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
    return '${h12.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')} $period';
  }

  bool _canManageSchedules() {
    final role = (ref.read(sessionProvider).user?.role ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(' ', '_');
    return const {'HOSPITAL_SUPER_ADMIN', 'HOSPITAL_ADMIN', 'ADMIN'}
        .contains(role);
  }

  bool get _hasBookableSlot {
    final hospitalKey = ref.read(activeHospitalKeyProvider);
    if (!_isRemoteModeActive(hospitalKey) || _slotsOfflineFallback) {
      return true;
    }
    return !_slotsLoading &&
        _slotsError == null &&
        _resolvedDoctorUuid != null &&
        _selectedStartsAtIso != null &&
        _serverSlots.any((s) => s['startsAt'] == _selectedStartsAtIso);
  }

  Future<String?> _resolveDoctorUuid(
    StaffModel doctor,
    HmsRemoteRepository repo,
    String hospitalKey,
  ) async {
    final existingUuid = widget.appointment?.doctorUuid.trim() ?? '';
    if (existingUuid.isNotEmpty) return existingUuid;
    List<StaffModel> remoteDocs;
    if (_cachedDoctorsHospitalKey == hospitalKey &&
        _cachedRemoteDoctors != null) {
      remoteDocs = _cachedRemoteDoctors!;
    } else {
      remoteDocs = await repo.doctors();
      _cachedDoctorsHospitalKey = hospitalKey;
      _cachedRemoteDoctors = remoteDocs;
    }
    final staffId = doctor.effectiveServerId;
    if (staffId > 0) {
      final byStaffId =
          remoteDocs.where((d) => d.effectiveServerId == staffId).toList();
      if (byStaffId.length == 1) return byStaffId.single.uuid;
    }
    if (doctor.uuid.isNotEmpty) {
      final byUuid = remoteDocs.where((d) => d.uuid == doctor.uuid).toList();
      if (byUuid.length == 1) return byUuid.single.uuid;
    }
    final normalizedName = doctor.name.trim().toLowerCase();
    final byName = remoteDocs
        .where((d) => d.name.trim().toLowerCase() == normalizedName)
        .toList();
    if (byName.length == 1) return byName.single.uuid;
    return null;
  }

  Future<void> _loadRemoteAvailability(
    StaffModel doctor, {
    bool force = false,
  }) async {
    final hospitalKey = ref.read(activeHospitalKeyProvider);
    if (!_isRemoteModeActive(hospitalKey) || hospitalKey == null) return;
    final requestKey = _availabilityRequestKey(hospitalKey, doctor);
    if (!force && _slotsLoadedKey == requestKey) return;

    final epoch = ++_availabilityEpoch;
    final guard = TenantRequestGuard(hospitalKey);
    final repo = ref.read(hmsRemoteRepositoryProvider);
    setState(() {
      _slotsLoadedKey = requestKey;
      _slotsLoading = true;
      _slotsError = null;
      _slotsOfflineFallback = false;
      _allDaySlotsPassed = false;
      _serverSlots = const [];
      _selectedStartsAtIso = null;
      _resolvedDoctorUuid = null;
    });

    try {
      final doctorUuid = await _resolveDoctorUuid(doctor, repo, hospitalKey);
      if (!mounted ||
          epoch != _availabilityEpoch ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
      if (doctorUuid == null || doctorUuid.isEmpty) {
        setState(() {
          _slotsLoading = false;
          _resolvedDoctorUuid = null;
          _serverSlots = const [];
          _selectedStartsAtIso = null;
          _slotsError =
              'Selected doctor has no linked online Doctor Profile in this hospital.';
        });
        return;
      }

      final rawSlots = await repo.doctorAvailability(doctorUuid, _selectedDate);
      if (!mounted ||
          epoch != _availabilityEpoch ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }

      final nowUtc = DateTime.now().toUtc();
      final futureSlots = rawSlots.where((slot) {
        final startsAt = slot['startsAt']?.toString() ?? '';
        final parsed = DateTime.tryParse(startsAt);
        return parsed != null && parsed.toUtc().isAfter(nowUtc);
      }).toList();

      String? selectedIso;
      String? selectedLabel;
      final existingStartsAt = widget.appointment?.startsAt.trim() ?? '';
      if (existingStartsAt.isNotEmpty) {
        final match = futureSlots
            .where((s) => s['startsAt']?.toString() == existingStartsAt)
            .toList();
        if (match.isNotEmpty) {
          selectedIso = match.first['startsAt']?.toString();
          selectedLabel =
              _formatTime24To12(match.first['localStartTime']?.toString());
        }
      }
      if (selectedIso == null && futureSlots.isNotEmpty) {
        selectedIso = futureSlots.first['startsAt']?.toString();
        selectedLabel =
            _formatTime24To12(futureSlots.first['localStartTime']?.toString());
      }

      setState(() {
        _slotsLoading = false;
        _resolvedDoctorUuid = doctorUuid;
        _serverSlots = futureSlots;
        _allDaySlotsPassed = rawSlots.isNotEmpty && futureSlots.isEmpty;
        _selectedStartsAtIso = selectedIso;
        if (selectedLabel != null && selectedLabel.isNotEmpty) {
          _selectedSlot = selectedLabel;
        }
      });
    } on BackendConnectionException {
      if (!mounted ||
          epoch != _availabilityEpoch ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
      setState(() {
        _slotsLoading = false;
        _slotsOfflineFallback = true;
        _slotsError = null;
      });
    } on BackendApiException catch (e) {
      if (!mounted ||
          epoch != _availabilityEpoch ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
      setState(() {
        _slotsLoading = false;
        _slotsOfflineFallback = false;
        _serverSlots = const [];
        _selectedStartsAtIso = null;
        _slotsError = e.message;
      });
    } catch (_) {
      if (!mounted ||
          epoch != _availabilityEpoch ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
      setState(() {
        _slotsLoading = false;
        _slotsOfflineFallback = false;
        _serverSlots = const [];
        _selectedStartsAtIso = null;
        _slotsError = 'Could not load doctor availability from the server.';
      });
    }
  }

  Future<void> _openDoctorScheduleConfig(StaffModel doctor) async {
    final doctorUuid = _resolvedDoctorUuid;
    if (doctorUuid == null || doctorUuid.isEmpty) return;
    final repo = ref.read(hmsRemoteRepositoryProvider);
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => DoctorScheduleDialog(
        repository: repo,
        doctorUuid: doctorUuid,
        doctorName: doctor.name,
        canManage: _canManageSchedules(),
        initialDate: _selectedDate,
      ),
    );
    if (changed == true && mounted) {
      await _loadRemoteAvailability(doctor, force: true);
    }
  }

  bool _isPastAppointmentSlot() {
    final now = DateTime.now();

    final selectedDay = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
    );

    final today = DateTime(now.year, now.month, now.day);

    if (selectedDay.isBefore(today)) {
      return true;
    }

    final parts = _selectedSlot.split(' ');
    final timeParts = parts[0].split(':');

    int hour = int.parse(timeParts[0]);
    final minute = int.parse(timeParts[1]);
    final period = parts[1].toUpperCase();

    if (period == 'PM' && hour != 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;

    final selectedDateTime = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      hour,
      minute,
    );

    return !selectedDateTime.isAfter(now);
  }

  Future<void> _book() async {
    debugPrint('BOOK BUTTON CLICKED');

    final activeHospitalKey = ref.read(activeHospitalKeyProvider);
    final usingOnlineSlots =
        _isRemoteModeActive(activeHospitalKey) && !_slotsOfflineFallback;

    // 1. Validate the form and slot availability first.
    if (usingOnlineSlots) {
      if (!_hasBookableSlot) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No available Doctor Schedule slot is selected for this date.',
            ),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
      final parsedStart = DateTime.tryParse(_selectedStartsAtIso ?? '');
      if (parsedStart == null ||
          !parsedStart.toUtc().isAfter(DateTime.now().toUtc())) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Selected slot is no longer in the future. Please refresh slots.',
            ),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
    } else if (_isPastAppointmentSlot()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Cannot book an appointment for a past date or time slot.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (!(_formKey.currentState?.validate() ?? false)) {
      debugPrint('FORM VALIDATION FAILED');
      return;
    }

    debugPrint('FORM VALIDATION PASSED');

    // 2. Get available doctors.
    final doctors = _availableDoctors(
      ref.read(staffListProvider).value ?? [],
    );

    if (doctors.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No doctors available.')),
      );
      return;
    }

    final doctor = doctors.firstWhere(
      (member) => member.id == _selectedDoctorId,
      orElse: () => doctors.first,
    );

    // 3. Resolve and validate the active hospital.
    final hospitalKey = TenantScope.requireScopedHospitalKey(
      ref.read(activeHospitalKeyProvider),
    );

    final guard = TenantRequestGuard(hospitalKey);
    final existing = widget.appointment;

    if (existing != null &&
        _initialHospitalKey != null &&
        hospitalKey != _initialHospitalKey) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Active hospital changed while editing. '
            'Reopen the appointment before saving.',
          ),
        ),
      );
      return;
    }

    final db = ref.read(appDatabaseProvider);

    // 4. Check whether this doctor already has an appointment
    // at the selected date and time in this hospital.
    debugPrint('Checking appointment availability...');

    try {
      final slotAlreadyBooked = await _isSlotAlreadyBooked(
        db: db,
        hospitalKey: hospitalKey,
        doctorName: doctor.name,
        date: _selectedDate,
        timeSlot: _selectedSlot,
        excludeAppointmentId: existing?.id ?? 0,
      );

      if (!mounted) return;

      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }

      if (slotAlreadyBooked) {
        final doctorLabel = doctor.name.trimLeft().startsWith('Dr.')
            ? doctor.name.trim()
            : 'Dr. ${doctor.name}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$doctorLabel already has an appointment '
              'at $_selectedSlot on '
              '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}. '
              'Please select another time slot.',
            ),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
    } catch (e, stackTrace) {
      debugPrint('SLOT AVAILABILITY CHECK FAILED: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not verify appointment availability: $e'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    // 5. Generate token number.
    final countRes = await db.customSelect(
      'SELECT count(*) as count FROM appointments WHERE hospital_key = ?',
      variables: [Variable.withString(hospitalKey)],
    ).getSingle();

    if (!mounted) return;

    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
      return;
    }

    final token = existing?.tokenNo ??
        ((countRes.data['count'] as int) + 1).toString().padLeft(2, '0');

    // 6. Resolve patient details.
    final nameText = _patientSearchController.text.trim();

    String patientName = nameText;
    String uhid = 'WALK-IN';

    if (nameText.contains('(') && nameText.contains(')')) {
      patientName = nameText.split('(').first.trim();
      uhid = nameText.split('(').last.replaceAll(')', '').trim();
    }

    final String startsAtIso;
    if (usingOnlineSlots && _selectedStartsAtIso != null) {
      startsAtIso = _selectedStartsAtIso!;
    } else {
      final slotParts = _selectedSlot.split(' ');
      final hm = slotParts[0].split(':');
      var slotHour = int.tryParse(hm[0]) ?? 10;
      final slotMin = int.tryParse(hm[1]) ?? 0;
      final slotPeriod = slotParts.length > 1 ? slotParts[1].toUpperCase() : 'AM';
      if (slotPeriod == 'PM' && slotHour != 12) slotHour += 12;
      if (slotPeriod == 'AM' && slotHour == 12) slotHour = 0;
      final localStart = DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        slotHour,
        slotMin,
      );
      final tzOffset = localStart.timeZoneOffset;
      final sign = tzOffset.isNegative ? '-' : '+';
      final absMinutes = tzOffset.inMinutes.abs();
      final offsetStr =
          '$sign${(absMinutes ~/ 60).toString().padLeft(2, '0')}:${(absMinutes % 60).toString().padLeft(2, '0')}';
      startsAtIso =
          '${localStart.year.toString().padLeft(4, '0')}-${localStart.month.toString().padLeft(2, '0')}-${localStart.day.toString().padLeft(2, '0')}T'
          '${localStart.hour.toString().padLeft(2, '0')}:${localStart.minute.toString().padLeft(2, '0')}:00$offsetStr';
    }

    var patientUuid = existing?.patientUuid ?? '';
    if (patientUuid.isEmpty && uhid.isNotEmpty && uhid != 'WALK-IN') {
      final matchedPatient = await db.patientsDao
          .findPatientByUhid(uhid, hospitalKey: hospitalKey);
      patientUuid = matchedPatient?.uuid ?? '';
    }
    var doctorUuid = _resolvedDoctorUuid ?? existing?.doctorUuid ?? '';
    final remoteEnabled = _isRemoteModeActive(hospitalKey);
    if (doctorUuid.isEmpty && remoteEnabled) {
      try {
        doctorUuid = await _resolveDoctorUuid(
              doctor,
              ref.read(hmsRemoteRepositoryProvider),
              hospitalKey,
            ) ??
            '';
      } catch (_) {}
    }

    // 7. Prepare appointment.
    final apt = AppointmentModel(
      id: existing?.id ?? 0,
      uuid: existing?.uuid ?? const Uuid().v4(),
      patientUuid: patientUuid,
      doctorUuid: doctorUuid,
      startsAt: startsAtIso,
      tokenNo: token,
      patientName: patientName,
      uhid: uhid,
      doctorName: doctor.name,
      department: doctor.department,
      date: '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}',
      timeSlot: _selectedSlot,
      status: existing?.status ?? 'Scheduled',
      visitType: _visitType,
      notes: _notesController.text.trim(),
    );

    // 8. Save appointment.
    try {
      if (existing != null) {
        if (remoteEnabled && existing.uuid.isNotEmpty) {
          try {
            final remoteUpdated = await ref
                .read(hmsRemoteRepositoryProvider)
                .rescheduleAppointment(existing.uuid, startsAtIso);
            await db.hmsDao.upsertRemoteAppointmentsCache(
              [remoteUpdated.copyWith(tokenNo: token, department: doctor.department)],
              hospitalKey: hospitalKey,
            );
          } on BackendConnectionException {
            await db.hmsDao.updateAppointment(apt, hospitalKey: hospitalKey);
          }
        } else {
          await db.hmsDao.updateAppointment(
            apt,
            hospitalKey: hospitalKey,
            enqueueSync: remoteEnabled,
          );
        }
      } else if (remoteEnabled &&
          patientUuid.isNotEmpty &&
          doctorUuid.isNotEmpty) {
        var serverPatientId = await db.patientSyncDao.serverPatientId(
          patientUuid,
          hospitalKey: hospitalKey,
        );
        if (serverPatientId == null || serverPatientId <= 0) {
          final syncResult =
              await ref.read(patientSyncCoordinatorProvider).synchronize();
          if (!mounted) return;
          if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
            return;
          }
          ref.invalidate(patientListProvider);
          ref.invalidate(syncStatusNotifierProvider);
          serverPatientId = await db.patientSyncDao.serverPatientId(
            patientUuid,
            hospitalKey: hospitalKey,
          );
          if (serverPatientId == null || serverPatientId <= 0) {
            if (syncResult.networkUnavailable) {
              await db.hmsDao.insertAppointment(
                apt,
                hospitalKey: hospitalKey,
                enqueueSync: true,
              );
              if (!mounted) return;
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              ref.invalidate(appointmentsListProvider);
              ref.invalidate(dashboardStatsProvider);
              ref.invalidate(syncStatusNotifierProvider);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Offline: Appointment #$token saved locally and queued for sync for $patientName.',
                  ),
                  backgroundColor: Colors.orange.shade800,
                ),
              );
              context.go(AppRoutes.appointments);
              return;
            }
            throw StateError(
              syncResult.error ??
                  'Patient $patientName must be synchronized with the server before booking an online appointment.',
            );
          }
        }
        try {
          final remoteCreated =
              await ref.read(hmsRemoteRepositoryProvider).createAppointment({
            'doctorUuid': doctorUuid,
            'patientUuid': patientUuid,
            'startsAt': startsAtIso,
            'appointmentType': _visitType,
            'reason': _notesController.text.trim(),
            'notes': _notesController.text.trim(),
          });
          await db.hmsDao.upsertRemoteAppointmentsCache(
            [
              remoteCreated.copyWith(
                tokenNo: token,
                department: doctor.department,
              ),
            ],
            hospitalKey: hospitalKey,
          );
        } on BackendConnectionException {
          await db.hmsDao.insertAppointment(
            apt,
            hospitalKey: hospitalKey,
            enqueueSync: true,
          );
        }
      } else {
        await db.hmsDao.insertAppointment(
          apt,
          hospitalKey: hospitalKey,
          enqueueSync: remoteEnabled,
        );
      }

      if (!mounted) return;

      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
    } catch (e, stackTrace) {
      debugPrint('APPOINTMENT SAVE FAILED: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save appointment: $e'),
          backgroundColor: Colors.red,
        ),
      );
      if (usingOnlineSlots) {
        await _loadRemoteAvailability(doctor, force: true);
      }
      return;
    }

    // 9. Refresh appointment and dashboard data.
    ref.invalidate(appointmentsListProvider);
    ref.invalidate(dashboardStatsProvider);

    if (!mounted) return;

    // 10. Show success message.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          existing != null
              ? 'Appointment #$token updated successfully.'
              : 'Appointment confirmed for $patientName '
                  'at $_selectedSlot (Token #$token)',
        ),
        backgroundColor: Colors.green.shade700,
      ),
    );

    context.go(AppRoutes.appointments);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final staffAsync = ref.watch(staffListProvider);
    final patientsAsync = ref.watch(patientListProvider);

    final staffList = staffAsync.value ?? [];
    debugPrint('STAFF LOADING: ${staffAsync.isLoading}');
    debugPrint('STAFF ERROR: ${staffAsync.hasError}');
    if (staffAsync.hasError) {
      debugPrint('STAFF ERROR DETAILS: ${staffAsync.error}');
    }
    final patients = patientsAsync.value ?? [];

    final doctors = _availableDoctors(staffList);
    final activeHospitalKey = ref.watch(activeHospitalKeyProvider);
    final remoteMode = _isRemoteModeActive(activeHospitalKey);

    final int? selectedDoctorId = doctors.any(
      (doctor) => doctor.id == _selectedDoctorId,
    )
        ? _selectedDoctorId
        : doctors.isNotEmpty
            ? doctors.first.id
            : null;
    final StaffModel? selectedDoctor = selectedDoctorId == null
        ? null
        : doctors.firstWhere((doctor) => doctor.id == selectedDoctorId);

    if (remoteMode &&
        activeHospitalKey != null &&
        selectedDoctor != null &&
        !_slotsLoading &&
        _slotsLoadedKey != _availabilityRequestKey(activeHospitalKey, selectedDoctor)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _loadRemoteAvailability(selectedDoctor);
        }
      });
    }

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(
          widget.appointment == null
              ? 'Book Appointment / Token'
              : 'Edit Appointment #${widget.appointment!.tokenNo}',
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(AppRoutes.appointments),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Card(
              elevation: 1,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Appointment Details',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const Gap(24),

                      // Patient Selection from Database
                      if (patients.isNotEmpty) ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Select Registered Patient',
                            prefixIcon: Icon(Icons.person_search_outlined),
                          ),
                          items: patients.map((p) {
                            final displayUhid = p.serverUhid ?? p.uhid;
                            return DropdownMenuItem<String>(
                              value: '${p.name} ($displayUhid)',
                              child: Text(
                                  '${p.name} ($displayUhid) - ${p.phone ?? "-"}'),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _patientSearchController.text = val;
                              });
                            }
                          },
                        ),
                        const Gap(12),
                      ],

                      // Patient Search / Name
                      TextFormField(
                        controller: _patientSearchController,
                        decoration: const InputDecoration(
                          labelText: 'Patient Name & UHID *',
                          hintText: 'Select above or enter Name (UHID)',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Please specify a patient'
                            : null,
                      ),
                      const Gap(16),

                      // Doctor Selection
                      DropdownButtonFormField<int>(
                        key: ValueKey(
                            'apt_doctor_${ref.watch(activeHospitalKeyProvider) ?? 'none'}'),
                        initialValue: selectedDoctorId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Consulting Doctor *',
                          prefixIcon: Icon(Icons.medical_services_outlined),
                        ),
                        items: doctors.map((doctor) {
                          return DropdownMenuItem<int>(
                            value: doctor.id,
                            child:
                                Text('${doctor.name} (${doctor.department})'),
                          );
                        }).toList(),
                        validator: (value) =>
                            value == null ? 'Please select a doctor' : null,
                        onChanged: (value) {
                          setState(() {
                            _selectedDoctorId = value;
                            _availabilityEpoch++;
                            _slotsLoadedKey = null;
                            _serverSlots = const [];
                            _selectedStartsAtIso = null;
                            _resolvedDoctorUuid = null;
                            _slotsError = null;
                            _slotsOfflineFallback = false;
                            _allDaySlotsPassed = false;
                          });
                        },
                      ),
                      const Gap(16),

                      // Date Picker
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 16),
                                alignment: Alignment.centerLeft,
                              ),
                              icon: const Icon(Icons.calendar_today),
                              label: Text(
                                'Date: ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}',
                              ),
                              onPressed: () async {
                                final today = DateUtils.dateOnly(DateTime.now());
                                final normalizedSelected =
                                    DateUtils.dateOnly(_selectedDate);
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: normalizedSelected.isBefore(today)
                                      ? today
                                      : normalizedSelected,
                                  firstDate: today,
                                  lastDate: today.add(const Duration(days: 60)),
                                );
                                if (picked != null) {
                                  setState(() {
                                    _selectedDate = picked;
                                    _availabilityEpoch++;
                                    _slotsLoadedKey = null;
                                    _serverSlots = const [];
                                    _selectedStartsAtIso = null;
                                    _slotsError = null;
                                    _slotsOfflineFallback = false;
                                    _allDaySlotsPassed = false;
                                  });
                                }
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue: const [
                                'Scheduled Consultation',
                                'Walk-in Token',
                                'Follow-up Visit',
                              ].contains(_visitType)
                                  ? _visitType
                                  : 'Scheduled Consultation',
                              decoration: const InputDecoration(
                                labelText: 'Visit Type',
                                prefixIcon: Icon(Icons.category_outlined),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Scheduled Consultation',
                                  child: Text('Scheduled Consultation'),
                                ),
                                DropdownMenuItem(
                                  value: 'Walk-in Token',
                                  child: Text('Walk-in Token'),
                                ),
                                DropdownMenuItem(
                                  value: 'Follow-up Visit',
                                  child: Text('Follow-up Visit'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _visitType = v);
                              },
                            ),
                          ),
                        ],
                      ),
                      const Gap(24),

                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Available Time Slots',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (remoteMode && selectedDoctor != null)
                            TextButton.icon(
                              onPressed: _slotsLoading
                                  ? null
                                  : () => _loadRemoteAvailability(
                                        selectedDoctor,
                                        force: true,
                                      ),
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Refresh Slots'),
                            ),
                        ],
                      ),
                      const Gap(12),
                      if (remoteMode && !_slotsOfflineFallback) ...[
                        if (_slotsLoading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                Gap(12),
                                Text('Checking doctor schedule availability...'),
                              ],
                            ),
                          )
                        else if (_slotsError != null)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colorScheme.errorContainer
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: colorScheme.error.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _slotsError!,
                                  style: TextStyle(
                                    color: colorScheme.onErrorContainer,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                if (selectedDoctor != null) ...[
                                  const Gap(8),
                                  TextButton.icon(
                                    onPressed: () => _loadRemoteAvailability(
                                      selectedDoctor,
                                      force: true,
                                    ),
                                    icon: const Icon(Icons.refresh, size: 16),
                                    label: const Text('Retry'),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else if (_serverSlots.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.shade300),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.event_busy_outlined,
                                      color: Colors.amber.shade900,
                                      size: 20,
                                    ),
                                    const Gap(10),
                                    Expanded(
                                      child: Text(
                                        _allDaySlotsPassed
                                            ? '0 available slots remaining on ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year} for ${selectedDoctor?.name ?? 'this doctor'}. All scheduled slots for today have already passed.'
                                            : '0 available slots on ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year} for ${selectedDoctor?.name ?? 'this doctor'}. No active Doctor Schedule is configured for this day, or leave/exceptions cover this date.',
                                        style: TextStyle(
                                          color: Colors.amber.shade900,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (_canManageSchedules() &&
                                    selectedDoctor != null &&
                                    _resolvedDoctorUuid != null) ...[
                                  const Gap(10),
                                  OutlinedButton.icon(
                                    onPressed: () => _openDoctorScheduleConfig(
                                      selectedDoctor,
                                    ),
                                    icon: const Icon(
                                      Icons.calendar_month_outlined,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Configure Doctor Schedule',
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _serverSlots.map((slot) {
                              final startsAt =
                                  slot['startsAt']?.toString() ?? '';
                              final localStart =
                                  slot['localStartTime']?.toString() ?? '';
                              final label = _formatTime24To12(localStart);
                              final isSelected =
                                  _selectedStartsAtIso == startsAt;
                              return ChoiceChip(
                                label: Text(
                                  label.isNotEmpty ? label : localStart,
                                ),
                                selected: isSelected,
                                onSelected: (val) {
                                  if (val) {
                                    setState(() {
                                      _selectedStartsAtIso = startsAt;
                                      if (label.isNotEmpty) {
                                        _selectedSlot = label;
                                      }
                                    });
                                  }
                                },
                              );
                            }).toList(),
                          ),
                      ] else ...[
                        if (_slotsOfflineFallback)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              'Server unreachable: showing offline default slots (appointment will be queued for sync).',
                              style: TextStyle(
                                color: Colors.orange.shade800,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _slots.map((slot) {
                            final isSelected = _selectedSlot == slot;

                            final previousSlot = _selectedSlot;
                            _selectedSlot = slot;
                            final isPast = _isPastAppointmentSlot();
                            _selectedSlot = previousSlot;

                            return ChoiceChip(
                              label: Text(slot),
                              selected: isSelected,
                              onSelected: isPast
                                  ? null
                                  : (val) {
                                      if (val) {
                                        setState(() => _selectedSlot = slot);
                                      }
                                    },
                            );
                          }).toList(),
                        ),
                      ],
                      const Gap(20),

                      TextFormField(
                        controller: _notesController,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Chief Complaint / Booking Notes',
                          hintText:
                              'e.g. Chest pain for 2 days, previous ECG normal',
                          prefixIcon: Icon(Icons.notes),
                        ),
                      ),
                      const Gap(32),

                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: doctors.isNotEmpty &&
                                  !staffAsync.isLoading &&
                                  !staffAsync.hasError &&
                                  _hasBookableSlot
                              ? _book
                              : null,
                          icon: const Icon(Icons.check_circle_outline),
                          label: Text(
                            widget.appointment == null
                                ? 'Confirm Booking & Issue Token Slip'
                                : 'Save Appointment Changes',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
