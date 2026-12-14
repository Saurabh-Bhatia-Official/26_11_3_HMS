import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';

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

    // 1. Validate the form first.
    if (_isPastAppointmentSlot()) {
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Dr. ${doctor.name} already has an appointment '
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

    // 7. Prepare appointment.
    final apt = AppointmentModel(
      id: existing?.id ?? 0,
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
        await db.hmsDao.updateAppointment(
          apt,
          hospitalKey: hospitalKey,
        );
      } else {
        await db.hmsDao.insertAppointment(
          apt,
          hospitalKey: hospitalKey,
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

    final int? selectedDoctorId = doctors.any(
      (doctor) => doctor.id == _selectedDoctorId,
    )
        ? _selectedDoctorId
        : doctors.isNotEmpty
            ? doctors.first.id
            : null;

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
                            return DropdownMenuItem<String>(
                              value: '${p.name} (${p.uhid})',
                              child: Text(
                                  '${p.name} (${p.uhid}) - ${p.phone ?? "-"}'),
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
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _selectedDate.isBefore(
                                    DateTime.now().subtract(
                                      Duration(
                                        hours: DateTime.now().hour,
                                        minutes: DateTime.now().minute,
                                        seconds: DateTime.now().second,
                                        milliseconds:
                                            DateTime.now().millisecond,
                                        microseconds:
                                            DateTime.now().microsecond,
                                      ),
                                    ),
                                  )
                                      ? DateTime.now()
                                      : _selectedDate,
                                  firstDate: DateTime.now(),
                                  lastDate: DateTime.now()
                                      .add(const Duration(days: 60)),
                                );
                                if (picked != null) {
                                  setState(() => _selectedDate = picked);
                                }
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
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

                      Text(
                        'Available Time Slots',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const Gap(12),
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
                                  !staffAsync.hasError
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
