import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/printing/hms_pdf_generator.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/data/remote/opd_remote_api_client.dart';

class OpdConsultationScreen extends ConsumerStatefulWidget {
  const OpdConsultationScreen({super.key, required this.visitId});

  final String visitId;

  @override
  ConsumerState<OpdConsultationScreen> createState() =>
      _OpdConsultationScreenState();
}

class _OpdConsultationScreenState extends ConsumerState<OpdConsultationScreen> {
  bool _initialized = false;
  final _vitalsFormKey = GlobalKey<FormState>();

  String _patientName = '';
  String _uhid = '';
  String _doctorName = '';
  String _department = '';
  String _ageGender = '';
  String _tokenNo = '';
  String _visitStatus = '';
  String? _selectedTemplate;
  List<String> _patientAllergies = const [];
  bool _allergiesLoaded = false;

  final _complaintController = TextEditingController();
  final _historyController = TextEditingController();
  final _examController = TextEditingController();
  final _diagnosisController = TextEditingController();
  final _adviceController = TextEditingController();

  // Inline Rx composer controllers
  final _rxNameController = TextEditingController();
  final _rxDosageController = TextEditingController(text: '1 Tablet');
  final _rxFrequencyController =
      TextEditingController(text: 'TDS (after food)');
  final _rxDurationController = TextEditingController(text: '5 days');
  final _rxInstructionsController = TextEditingController();

  // Vitals controllers
  final _bpSysController = TextEditingController();
  final _bpDiaController = TextEditingController();
  final _pulseController = TextEditingController();
  final _tempController = TextEditingController();
  final _spo2Controller = TextEditingController();
  final _weightController = TextEditingController();
  final _heightController = TextEditingController();

  // Prescriptions list
  final List<Map<String, String>> _medications = [];

  String? _loadedHospitalKey;

  @override
  void initState() {
    super.initState();
    _loadedHospitalKey = ref.read(activeHospitalKeyProvider);
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() {
          _loadedHospitalKey = next;
          _initialized = false;
          _patientName = '';
          _uhid = '';
          _doctorName = '';
          _department = '';
          _ageGender = '';
          _tokenNo = '';
          _visitStatus = '';
          _selectedTemplate = null;
          _patientAllergies = const [];
          _allergiesLoaded = false;
          _complaintController.clear();
          _historyController.clear();
          _examController.clear();
          _diagnosisController.clear();
          _adviceController.clear();
          _rxNameController.clear();
          _rxInstructionsController.clear();
          _bpSysController.clear();
          _bpDiaController.clear();
          _pulseController.clear();
          _tempController.clear();
          _spo2Controller.clear();
          _weightController.clear();
          _heightController.clear();
          _medications.clear();
        });
      }
    });
  }

  void _initFromVisit(OpdVisitModel? v) {
    if (v != null) {
      _patientName = v.patientName;
      _uhid = v.uhid;
      _doctorName = v.doctorName;
      _department = v.department;
      _ageGender = v.ageGender;
      _tokenNo = v.tokenNo;
      _visitStatus = v.status;

      if (v.complaint.isNotEmpty) _complaintController.text = v.complaint;
      if (v.history.isNotEmpty) _historyController.text = v.history;
      if (v.examination.isNotEmpty) _examController.text = v.examination;
      if (v.diagnosis.isNotEmpty) _diagnosisController.text = v.diagnosis;
      if (v.advice.isNotEmpty) _adviceController.text = v.advice;

      if (v.bpSys.isNotEmpty) _bpSysController.text = v.bpSys;
      if (v.bpDia.isNotEmpty) _bpDiaController.text = v.bpDia;
      if (v.pulse.isNotEmpty) _pulseController.text = v.pulse;
      if (v.temp.isNotEmpty) _tempController.text = v.temp;
      if (v.spo2.isNotEmpty) _spo2Controller.text = v.spo2;
      if (v.weight.isNotEmpty) _weightController.text = v.weight;
      if (v.height.isNotEmpty) _heightController.text = v.height;

      _medications.clear();
      if (v.medications.isNotEmpty) {
        _medications.addAll(v.medications);
      }
    }
    _initialized = true;
    _loadPatientAllergies();
  }

  Future<void> _loadPatientAllergies() async {
    if (_allergiesLoaded || _uhid.trim().isEmpty) return;
    _allergiesLoaded = true;
    final hospitalKey = ref.read(activeHospitalKeyProvider);
    if (!TenantScope.isScopedHospitalKey(hospitalKey)) return;
    final guard = TenantRequestGuard(hospitalKey);
    try {
      final db = ref.read(appDatabaseProvider);
      final patient = await db.patientsDao
          .findPatientByUhid(_uhid.trim(), hospitalKey: hospitalKey);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider)) ||
          patient == null) {
        return;
      }
      final rows = await db.patientsDao
          .getAllergiesForPatient(patient.id, hospitalKey: hospitalKey);
      if (!mounted ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }
      setState(() {
        _patientAllergies = rows
            .map((a) => a.reaction?.isNotEmpty == true
                ? '${a.allergen} (${a.reaction})'
                : a.allergen)
            .toList(growable: false);
      });
    } catch (_) {
      // Keep the allergy verification prompt visible even if lookup fails.
    }
  }

  void _autofillNormalVitals() {
    setState(() {
      _bpSysController.text = '120';
      _bpDiaController.text = '80';
      _pulseController.text = '72';
      _tempController.text = '98.6';
      _spo2Controller.text = '99';
      _weightController.text = '70';
      _heightController.text = '170';
    });
  }

  void _applyDiagnosisTemplate(String templateName) {
    setState(() {
      _selectedTemplate = templateName;
      switch (templateName) {
        case 'Viral Fever':
          _complaintController.text =
              'Fever with chills and body ache for 2 days.';
          _historyController.text =
              'No prior chronic conditions. Non-diabetic.';
          _examController.text =
              'Throat congested, chest clear, temperature 100.4°F.';
          _diagnosisController.text = 'B34.9 - Viral infection, unspecified';
          _adviceController.text =
              'Adequate oral hydration, rest, light diet. Return if high fever persists > 3 days.';
          _addMedicineIfNotPresent('Tab. Paracetamol 650mg', '1 Tablet',
              'Thrice daily (TDS)', '3 days', 'Take after food');
          _addMedicineIfNotPresent('Tab. Pantoprazole 40mg', '1 Tablet',
              'Once daily (OD)', '5 days', 'Take before breakfast');
          break;
        case 'Acute URI / Cold':
          _complaintController.text =
              'Runny nose, nasal congestion, sneezing, mild sore throat.';
          _historyController.text = 'Seasonal cold episode.';
          _examController.text =
              'Mild pharyngeal erythema. Bilateral air entry normal.';
          _diagnosisController.text =
              'J06.9 - Acute upper respiratory infection';
          _adviceController.text =
              'Steam inhalation, warm saline gargles, avoid cold beverages.';
          _addMedicineIfNotPresent('Tab. Cetirizine 10mg', '1 Tablet',
              'Once daily at bedtime', '5 days', 'Take at night');
          _addMedicineIfNotPresent('Tab. Paracetamol 650mg', '1 Tablet',
              'SOS (if bodyache/fever)', '3 days', 'Take after food');
          break;
        case 'Hypertension':
          _complaintController.text =
              'Routine hypertensive follow-up, mild occipital heaviness.';
          _historyController.text = 'Known hypertensive on medical therapy.';
          _examController.text = 'S1 S2 normal. No pedal edema. Chest clear.';
          _diagnosisController.text = 'I10 - Essential (primary) hypertension';
          _adviceController.text =
              'Low salt diet, 30 min daily walking, maintain BP diary.';
          _addMedicineIfNotPresent('Tab. Telmisartan 40mg', '1 Tablet',
              'Once daily (OD)', '30 days', 'Take morning after breakfast');
          break;
        case 'Gastroenteritis':
          _complaintController.text =
              'Watery stools 4-5 episodes since morning, nausea.';
          _historyController.text =
              'History of outside food consumption yesterday.';
          _examController.text =
              'Abdomen soft, mild peri-umbilical tenderness, bowel sounds hyperactive.';
          _diagnosisController.text =
              'A09 - Infectious gastroenteritis and colitis';
          _adviceController.text =
              'ORS frequent sips, curd, boiled potato. Avoid spicy/greasy food.';
          _addMedicineIfNotPresent('ORS Sachet', '1 Sachet in 1L water',
              'Frequent sips', '2 days', 'Drink throughout day');
          _addMedicineIfNotPresent('Tab. Pantoprazole 40mg', '1 Tablet',
              'Once daily (OD)', '5 days', 'Take before breakfast');
          break;
      }
    });
  }

  void _addMedicineIfNotPresent(String name, String dosage, String frequency,
      String duration, String instructions) {
    if (!_medications.any((m) => m['name'] == name)) {
      _medications.add({
        'name': name,
        'dosage': dosage,
        'frequency': frequency,
        'duration': duration,
        'instructions': instructions,
      });
    }
  }

  Future<void> _showMedicineDialog({int? editIndex}) async {
    final existing = editIndex != null
        ? Map<String, String>.from(_medications[editIndex])
        : <String, String>{};

    final nameController = TextEditingController(text: existing['name'] ?? '');
    final dosageController =
        TextEditingController(text: existing['dosage'] ?? '');
    final frequencyController =
        TextEditingController(text: existing['frequency'] ?? '');
    final durationController =
        TextEditingController(text: existing['duration'] ?? '');
    final instructionsController =
        TextEditingController(text: existing['instructions'] ?? '');
    final formKey = GlobalKey<FormState>();

    try {
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            editIndex == null ? 'Add Custom Medicine' : 'Edit Medicine',
          ),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _medicineInput('Medicine Name', nameController,
                        required: true),
                    _medicineInput('Dosage', dosageController, required: true),
                    _medicineInput('Frequency', frequencyController,
                        required: true),
                    _medicineInput('Duration', durationController,
                        required: true),
                    _medicineInput('Instructions', instructionsController,
                        maxLines: 2),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!(formKey.currentState?.validate() ?? false)) return;
                Navigator.pop(dialogContext, <String, String>{
                  'name': nameController.text.trim(),
                  'dosage': dosageController.text.trim(),
                  'frequency': frequencyController.text.trim(),
                  'duration': durationController.text.trim(),
                  'instructions': instructionsController.text.trim(),
                });
              },
              child: const Text('Save Medicine'),
            ),
          ],
        ),
      );

      if (!mounted || result == null) return;

      setState(() {
        if (editIndex != null && editIndex < _medications.length) {
          _medications[editIndex] = result;
        } else {
          _medications.add(result);
        }
      });
    } finally {
      nameController.dispose();
      dosageController.dispose();
      frequencyController.dispose();
      durationController.dispose();
      instructionsController.dispose();
    }
  }

  Widget _medicineInput(
    String label,
    TextEditingController controller, {
    bool required = false,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        validator: required
            ? (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter $label';
                }
                return null;
              }
            : null,
      ),
    );
  }

  @override
  void dispose() {
    _complaintController.dispose();
    _historyController.dispose();
    _examController.dispose();
    _diagnosisController.dispose();
    _adviceController.dispose();
    _bpSysController.dispose();
    _bpDiaController.dispose();
    _pulseController.dispose();
    _tempController.dispose();
    _spo2Controller.dispose();
    _weightController.dispose();
    _heightController.dispose();
    _rxNameController.dispose();
    _rxDosageController.dispose();
    _rxFrequencyController.dispose();
    _rxDurationController.dispose();
    _rxInstructionsController.dispose();
    super.dispose();
  }

  void _addInlineMedicine() {
    final name = _rxNameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a medicine name to add.')),
      );
      return;
    }
    setState(() {
      _medications.add({
        'name': name,
        'dosage': _rxDosageController.text.trim().isNotEmpty
            ? _rxDosageController.text.trim()
            : '1 Tablet',
        'frequency': _rxFrequencyController.text.trim().isNotEmpty
            ? _rxFrequencyController.text.trim()
            : 'OD',
        'duration': _rxDurationController.text.trim().isNotEmpty
            ? _rxDurationController.text.trim()
            : '5 days',
        'instructions': _rxInstructionsController.text.trim(),
      });
      _rxNameController.clear();
      _rxInstructionsController.clear();
    });
  }

  (String, Color) get _bmiStatus {
    final b = _bmi;
    if (b <= 0) return ('Enter W/H', Colors.grey.shade600);
    if (b < 18.5) return ('Underweight', Colors.orange.shade800);
    if (b < 25.0) return ('Normal', Colors.green.shade700);
    if (b < 30.0) return ('Overweight', Colors.orange.shade800);
    return ('Obese', Colors.red.shade700);
  }

  double get _bmi {
    final w = double.tryParse(_weightController.text) ?? 0;
    final h = (double.tryParse(_heightController.text) ?? 0) / 100;
    if (w <= 0 || h <= 0) return 0;
    return w / (h * h);
  }

  String? _validateBpPair(bool isSystolic) {
    final sysText = _bpSysController.text.trim();
    final diaText = _bpDiaController.text.trim();

    if (sysText.isEmpty && diaText.isEmpty) return null;

    if (sysText.isEmpty || diaText.isEmpty) {
      return 'Enter both BP values';
    }

    final sys = double.tryParse(sysText);
    final dia = double.tryParse(diaText);

    if (sys == null || dia == null) return null;

    if (sys <= dia) {
      return isSystolic
          ? 'Must be higher than diastolic'
          : 'Must be lower than systolic';
    }

    return null;
  }

  Future<void> _finishConsultation({bool asDraft = false}) async {
    if (!(_vitalsFormKey.currentState?.validate() ?? false)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please correct the patient vital entries.'),
        ),
      );
      return;
    }
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    if (_loadedHospitalKey != null && _loadedHospitalKey != hospitalKey) {
      return;
    }
    final db = ref.read(appDatabaseProvider);
    final visitId = int.tryParse(widget.visitId) ?? 1;

    final existingVisit =
        await db.hmsDao.getOpdVisitById(visitId, hospitalKey: hospitalKey);
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    if (existingVisit == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('OPD visit not found in active hospital.'),
          ),
        );
      }
      return;
    }

    final targetStatus = asDraft
        ? (existingVisit.status.isNotEmpty
            ? existingVisit.status
            : 'In Consultation')
        : 'Completed';

    final updated = OpdVisitModel(
      id: visitId,
      tokenNo: _tokenNo,
      patientName: _patientName,
      uhid: _uhid,
      doctorName: _doctorName,
      department: _department,
      ageGender: _ageGender,
      status: targetStatus,
      complaint: _complaintController.text.trim(),
      history: _historyController.text.trim(),
      examination: _examController.text.trim(),
      diagnosis: _diagnosisController.text.trim(),
      advice: _adviceController.text.trim(),
      bpSys: _bpSysController.text.trim(),
      bpDia: _bpDiaController.text.trim(),
      pulse: _pulseController.text.trim(),
      temp: _tempController.text.trim(),
      spo2: _spo2Controller.text.trim(),
      weight: _weightController.text.trim(),
      height: _heightController.text.trim(),
      medications: _medications,
    );

    await db.hmsDao.updateOpdVisit(updated, hospitalKey: hospitalKey);
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    final currentUser = ref.read(sessionProvider).user;
    final isRemoteUser = currentUser?.isRemote ?? false;
    final isDoctorRole = (currentUser?.backendRole ?? currentUser?.role ?? '')
            .trim()
            .toUpperCase()
            .replaceAll(' ', '_') ==
        'DOCTOR';
    final previousStatusNormalized = existingVisit.status
        .trim()
        .toUpperCase()
        .replaceAll(' ', '_')
        .replaceAll('-', '_');
    if (isRemoteUser && !hospitalKey.startsWith('local_id:')) {
      final visit =
          await db.hmsDao.getOpdVisitById(visitId, hospitalKey: hospitalKey);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      if (visit != null) {
        final revision = DateTime.now().toUtc().microsecondsSinceEpoch;
        // Only a DOCTOR may author an OPD consultation on the backend;
        // avoid queuing unauthorized mutations that would permanently 403.
        if (isDoctorRole) {
          final consultation = <String, dynamic>{
            'complaint': updated.complaint,
            'history': updated.history,
            'examination': updated.examination,
            'diagnosis': updated.diagnosis,
            'advice': updated.advice,
            'medications': updated.medications,
          };
          await db.hmsDao.enqueueSyncOperation(
            operationId: '${visit.uuid}-consultation-$revision',
            resourceType: 'consultation',
            method: 'PUT',
            path: '/api/v1/opd/visits/by-uuid/${visit.uuid}/consultation',
            payloadJson: jsonEncode(consultation),
            hospitalKey: hospitalKey,
          );
        }
        final temperatureC =
            OpdRemoteApiClient.fahrenheitToCelsius(updated.temp);
        final vitals = <String, dynamic>{
          'bpSystolic': int.tryParse(updated.bpSys),
          'bpDiastolic': int.tryParse(updated.bpDia),
          'pulse': int.tryParse(updated.pulse),
          'temperatureC': temperatureC,
          'spo2': int.tryParse(updated.spo2),
          'weightKg': double.tryParse(updated.weight),
          'heightCm': double.tryParse(updated.height),
        };
        if (vitals.values.any((value) => value != null)) {
          await db.hmsDao.enqueueSyncOperation(
            operationId: '${visit.uuid}-vitals-$revision',
            resourceType: 'vitals',
            method: 'PUT',
            path: '/api/v1/opd/visits/by-uuid/${visit.uuid}/vitals',
            payloadJson: jsonEncode(vitals),
            hospitalKey: hospitalKey,
          );
        }
        // Respect backend state machine: WAITING_FOR_VITALS -> IN_CONSULTATION -> COMPLETED.
        if (!asDraft) {
          if (previousStatusNormalized == 'WAITING_FOR_VITALS' ||
              previousStatusNormalized == 'WAITING' ||
              previousStatusNormalized == 'OPEN') {
            await db.hmsDao.enqueueSyncOperation(
              operationId: '${visit.uuid}-status-in-$revision',
              resourceType: 'visit-status',
              method: 'PATCH',
              path:
                  '/api/v1/opd/visits/by-uuid/${visit.uuid}/status?status=IN_CONSULTATION',
              payloadJson: jsonEncode(<String, dynamic>{}),
              hospitalKey: hospitalKey,
            );
          }
          if (previousStatusNormalized != 'COMPLETED') {
            await db.hmsDao.enqueueSyncOperation(
              operationId: '${visit.uuid}-status-$revision',
              resourceType: 'visit-status',
              method: 'PATCH',
              path:
                  '/api/v1/opd/visits/by-uuid/${visit.uuid}/status?status=COMPLETED',
              payloadJson: jsonEncode(<String, dynamic>{}),
              hospitalKey: hospitalKey,
            );
          }
        }
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        final errors = await ref.read(hmsSyncServiceProvider).syncPending();
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        if (errors.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(errors.first)));
        }
      }
    }
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    ref.invalidate(opdQueueProvider);
    ref.invalidate(opdVisitDetailProvider(visitId));
    ref.invalidate(dashboardStatsProvider);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(asDraft
              ? 'Draft saved for $_patientName (#$_tokenNo).'
              : 'Consultation completed for $_patientName (#$_tokenNo)! Saved to database.'),
          backgroundColor:
              asDraft ? Colors.teal.shade700 : Colors.green.shade700,
        ),
      );
      if (!asDraft) {
        context.go(AppRoutes.opd);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final visitId = int.tryParse(widget.visitId) ?? 1;
    final visitAsync = ref.watch(opdVisitDetailProvider(visitId));

    return visitAsync.when(
      loading: () => Scaffold(
        backgroundColor: colorScheme.surfaceContainerLowest,
        appBar: AppBar(title: const Text('Doctor Consultation')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(
        backgroundColor: colorScheme.surfaceContainerLowest,
        appBar: AppBar(title: const Text('Doctor Consultation')),
        body: Center(child: Text('Error loading consultation: $e')),
      ),
      data: (visit) {
        if (visit == null) {
          return Scaffold(
            backgroundColor: colorScheme.surfaceContainerLowest,
            appBar: AppBar(
              title: const Text('Doctor Consultation'),
              leading: IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.go(AppRoutes.opd),
              ),
            ),
            body: const Center(
              child: Text('OPD consultation record not found.'),
            ),
          );
        }
        if (!_initialized) {
          _loadedHospitalKey = ref.read(activeHospitalKeyProvider);
          _initFromVisit(visit);
        }

        final bmiInfo = _bmiStatus;
        final hasAllergies = _patientAllergies.isNotEmpty;
        void printRxCallback() {
          final hosp =
              ref.read(hospitalNameProvider).value ?? 'CareSync Hospital';
          final bp = _bpSysController.text.isNotEmpty
              ? '${_bpSysController.text}/${_bpDiaController.text} mmHg'
              : 'Normal';
          final vitals =
              'BP: $bp • Pulse: ${_pulseController.text} bpm • Temp: ${_tempController.text} °F • SpO2: ${_spo2Controller.text}%';
          HmsPdfGenerator.printPrescription(
            hospitalName: hosp,
            patientName: _patientName,
            uhid: _uhid,
            ageGender: _ageGender,
            doctorName:
                _doctorName.isNotEmpty ? _doctorName : 'Attending Consultant',
            department:
                _department.isNotEmpty ? _department : 'General Medicine',
            tokenNo: _tokenNo,
            vitals: vitals,
            diagnosis: _diagnosisController.text,
            medicines: _medications,
            clinicalNotes: _adviceController.text,
          );
        }

        final isCompactBar = MediaQuery.sizeOf(context).width < 680;
        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          appBar: AppBar(
            title: Text(
              'OPD Consultation • Token #$_tokenNo',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => context.go(AppRoutes.opd),
            ),
            actions: isCompactBar
                ? [
                    IconButton(
                      tooltip: 'Print Rx',
                      onPressed: printRxCallback,
                      icon: const Icon(Icons.print_outlined),
                    ),
                    IconButton(
                      tooltip: 'Complete & Save',
                      onPressed: () => _finishConsultation(),
                      icon: const Icon(Icons.check_circle_outline),
                    ),
                    const Gap(4),
                  ]
                : [
                    OutlinedButton.icon(
                      onPressed: printRxCallback,
                      icon: const Icon(Icons.print_outlined, size: 18),
                      label: const Text('Print Rx'),
                    ),
                    const Gap(12),
                    FilledButton.icon(
                      onPressed: () => _finishConsultation(),
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('Complete & Save'),
                    ),
                    const Gap(16),
                  ],
          ),
          bottomNavigationBar: Material(
            color: colorScheme.surface,
            elevation: 6,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: colorScheme.outlineVariant),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text(
                    'Token #$_tokenNo • ${_medications.length} medicine(s) prescribed${_visitStatus.isNotEmpty ? ' • $_visitStatus' : ''}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: printRxCallback,
                        icon: const Icon(Icons.print_outlined, size: 18),
                        label: const Text('Print Rx'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _finishConsultation(asDraft: true),
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: const Text('Save Draft'),
                      ),
                      FilledButton.icon(
                        onPressed: () => _finishConsultation(),
                        icon: const Icon(Icons.check_circle_outline, size: 18),
                        label: const Text('Complete & Save'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── A. Unified Patient Header ───────────────────────────
                    Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: colorScheme.outlineVariant),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: colorScheme.primary,
                              width: 5,
                            ),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 16),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          runSpacing: 12,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircleAvatar(
                                  radius: 26,
                                  backgroundColor: colorScheme.primaryContainer,
                                  child: Text(
                                    _patientName.isNotEmpty
                                        ? _patientName[0].toUpperCase()
                                        : 'P',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                                const Gap(16),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 4,
                                        children: [
                                          Text(
                                            _patientName,
                                            style: const TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          _metaBadge(
                                            _uhid,
                                            colorScheme.secondaryContainer,
                                            colorScheme.onSecondaryContainer,
                                          ),
                                          if (_visitStatus.isNotEmpty)
                                            _metaBadge(
                                              _visitStatus,
                                              colorScheme.primaryContainer,
                                              colorScheme.onPrimaryContainer,
                                            ),
                                        ],
                                      ),
                                      const Gap(6),
                                      Wrap(
                                        spacing: 14,
                                        runSpacing: 4,
                                        children: [
                                          if (_ageGender.isNotEmpty)
                                            _iconMeta(Icons.person_outline,
                                                _ageGender, colorScheme),
                                          _iconMeta(
                                            Icons.medical_services_outlined,
                                            _doctorName.isNotEmpty
                                                ? _doctorName
                                                : 'Attending Consultant',
                                            colorScheme,
                                          ),
                                          if (_department.isNotEmpty)
                                            _iconMeta(
                                              Icons.local_hospital_outlined,
                                              _department,
                                              colorScheme,
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              constraints: const BoxConstraints(maxWidth: 420),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: hasAllergies
                                    ? Colors.red.shade50
                                    : Colors.amber.shade50,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: hasAllergies
                                      ? Colors.red.shade400
                                      : Colors.amber.shade400,
                                  width: hasAllergies ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    hasAllergies
                                        ? Icons.error_outline
                                        : Icons.warning_amber_rounded,
                                    size: 20,
                                    color: hasAllergies
                                        ? Colors.red.shade800
                                        : Colors.amber.shade900,
                                  ),
                                  const Gap(8),
                                  Flexible(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          hasAllergies
                                              ? 'DRUG ALLERGY ALERT'
                                              : 'ALLERGY CHECK REQUIRED',
                                          style: TextStyle(
                                            color: hasAllergies
                                                ? Colors.red.shade900
                                                : Colors.amber.shade900,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                            letterSpacing: 0.4,
                                          ),
                                        ),
                                        Text(
                                          hasAllergies
                                              ? _patientAllergies.join(' • ')
                                              : 'No drug allergies recorded — verify before Rx',
                                          style: TextStyle(
                                            color: hasAllergies
                                                ? Colors.red.shade800
                                                : Colors.brown.shade800,
                                            fontWeight: hasAllergies
                                                ? FontWeight.w600
                                                : FontWeight.normal,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Gap(14),

                    // ── B. Quick Diagnosis Templates ────────────────────────
                    Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: colorScheme.outlineVariant),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.bolt,
                                    size: 18, color: Colors.amber.shade800),
                                const Gap(6),
                                const Text(
                                  'Quick Diagnosis Templates:',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                            for (final template in const [
                              ('Viral Fever', 'Viral Fever'),
                              ('Acute URI / Cold', 'Acute URI / Cold'),
                              ('Hypertension', 'Hypertension Review'),
                              ('Gastroenteritis', 'Gastroenteritis'),
                            ])
                              ChoiceChip(
                                label: Text(template.$2),
                                selected: _selectedTemplate == template.$1,
                                showCheckmark: true,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) =>
                                    _applyDiagnosisTemplate(template.$1),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const Gap(16),

                    // ── C. Balanced Two-Column Clinical Workspace ───────────
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 920;

                        final leftColumn = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Vitals Panel
                            Card(
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                    color: colorScheme.outlineVariant),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(18),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.monitor_heart_outlined,
                                                size: 18,
                                                color: colorScheme.primary),
                                            const Gap(8),
                                            Text(
                                              'Patient Vitals',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        TextButton.icon(
                                          onPressed: _autofillNormalVitals,
                                          icon:
                                              const Icon(Icons.speed, size: 15),
                                          label: const Text('Autofill Normal'),
                                        ),
                                      ],
                                    ),
                                    const Divider(height: 18),
                                    Form(
                                      key: _vitalsFormKey,
                                      child: Wrap(
                                        spacing: 12,
                                        runSpacing: 12,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          _vitalsField(
                                            'BP (Sys)',
                                            _bpSysController,
                                            'mmHg',
                                            min: 1,
                                            max: 300,
                                            extraValidator: () =>
                                                _validateBpPair(true),
                                          ),
                                          _vitalsField(
                                            'BP (Dia)',
                                            _bpDiaController,
                                            'mmHg',
                                            min: 1,
                                            max: 200,
                                            extraValidator: () =>
                                                _validateBpPair(false),
                                          ),
                                          _vitalsField(
                                            'Pulse',
                                            _pulseController,
                                            'bpm',
                                            min: 1,
                                            max: 300,
                                          ),
                                          _vitalsField(
                                            'Temp',
                                            _tempController,
                                            '°F',
                                            min: 80,
                                            max: 115,
                                          ),
                                          _vitalsField(
                                            'SpO2',
                                            _spo2Controller,
                                            '%',
                                            min: 1,
                                            max: 100,
                                          ),
                                          _vitalsField(
                                            'Weight',
                                            _weightController,
                                            'kg',
                                            min: 0.1,
                                            max: 500,
                                          ),
                                          _vitalsField(
                                            'Height',
                                            _heightController,
                                            'cm',
                                            min: 1,
                                            max: 300,
                                          ),
                                          Container(
                                            width: 140,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 10),
                                            decoration: BoxDecoration(
                                              color: bmiInfo.$2
                                                  .withValues(alpha: 0.1),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: bmiInfo.$2
                                                    .withValues(alpha: 0.35),
                                              ),
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'BMI',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                                ),
                                                Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment
                                                          .spaceBetween,
                                                  children: [
                                                    Text(
                                                      _bmi > 0
                                                          ? _bmi
                                                              .toStringAsFixed(
                                                                  1)
                                                          : '—',
                                                      style: TextStyle(
                                                        fontSize: 18,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: bmiInfo.$2,
                                                      ),
                                                    ),
                                                    Flexible(
                                                      child: Text(
                                                        bmiInfo.$1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: bmiInfo.$2,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const Gap(16),

                            // Clinical Documentation
                            Card(
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                    color: colorScheme.outlineVariant),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(18),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(Icons.description_outlined,
                                            size: 18,
                                            color: colorScheme.primary),
                                        const Gap(8),
                                        Text(
                                          'Clinical Documentation',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                        ),
                                      ],
                                    ),
                                    const Divider(height: 20),
                                    TextFormField(
                                      controller: _complaintController,
                                      maxLines: 2,
                                      decoration: const InputDecoration(
                                        labelText: 'Chief Complaint',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    const Gap(12),
                                    TextFormField(
                                      controller: _historyController,
                                      maxLines: 2,
                                      decoration: const InputDecoration(
                                        labelText: 'Medical & Family History',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    const Gap(12),
                                    TextFormField(
                                      controller: _examController,
                                      maxLines: 2,
                                      decoration: const InputDecoration(
                                        labelText:
                                            'Physical Examination Findings',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    const Gap(12),
                                    TextFormField(
                                      controller: _diagnosisController,
                                      decoration: const InputDecoration(
                                        labelText: 'Diagnosis & ICD-10 Code',
                                        prefixIcon: Icon(Icons.search_rounded),
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    const Gap(12),
                                    TextFormField(
                                      controller: _adviceController,
                                      maxLines: 2,
                                      decoration: const InputDecoration(
                                        labelText:
                                            'Doctor Advice & Follow-up Instructions',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );

                        final rightColumn = Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: colorScheme.outlineVariant),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.medication_outlined,
                                            size: 18,
                                            color: colorScheme.primary),
                                        const Gap(8),
                                        Text(
                                          'Prescription (Rx)',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                        ),
                                        const Gap(8),
                                        _metaBadge(
                                          '${_medications.length}',
                                          colorScheme.primaryContainer,
                                          colorScheme.onPrimaryContainer,
                                        ),
                                      ],
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _showMedicineDialog(),
                                      icon: const Icon(Icons.open_in_new,
                                          size: 15),
                                      label: const Text('Custom Modal'),
                                    ),
                                  ],
                                ),
                                const Divider(height: 18),

                                // Inline Medicine Composer
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: colorScheme.outlineVariant),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      TextFormField(
                                        controller: _rxNameController,
                                        decoration: const InputDecoration(
                                          labelText: 'Medicine Name',
                                          hintText:
                                              'e.g. Tab. Paracetamol 650mg',
                                          prefixIcon:
                                              Icon(Icons.medication, size: 18),
                                          border: OutlineInputBorder(),
                                          isDense: true,
                                        ),
                                      ),
                                      const Gap(10),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 10,
                                        children: [
                                          SizedBox(
                                            width: 130,
                                            child: TextFormField(
                                              controller: _rxDosageController,
                                              decoration: const InputDecoration(
                                                labelText: 'Dosage',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 165,
                                            child: TextFormField(
                                              controller:
                                                  _rxFrequencyController,
                                              decoration: const InputDecoration(
                                                labelText: 'Frequency',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 110,
                                            child: TextFormField(
                                              controller: _rxDurationController,
                                              decoration: const InputDecoration(
                                                labelText: 'Duration',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Gap(10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextFormField(
                                              controller:
                                                  _rxInstructionsController,
                                              decoration: const InputDecoration(
                                                labelText: 'Instructions',
                                                hintText:
                                                    'e.g. Take after food',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                          const Gap(10),
                                          FilledButton.icon(
                                            onPressed: _addInlineMedicine,
                                            icon:
                                                const Icon(Icons.add, size: 18),
                                            label: const Text('Add'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const Gap(12),
                                Text(
                                  'Quick Add Standard Medicines:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const Gap(6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    _quickMedChip(
                                      '+ Paracetamol 650mg',
                                      'Tab. Paracetamol 650mg',
                                      '1 Tablet',
                                      'TDS (after food)',
                                      '3 days',
                                      'Take after food',
                                    ),
                                    _quickMedChip(
                                      '+ Pantoprazole 40mg',
                                      'Tab. Pantoprazole 40mg',
                                      '1 Tablet',
                                      'OD (empty stomach)',
                                      '15 days',
                                      'Take in morning before food',
                                    ),
                                    _quickMedChip(
                                      '+ Amoxicillin 500mg',
                                      'Cap. Amoxicillin 500mg',
                                      '1 Capsule',
                                      'TDS (8 hourly)',
                                      '5 days',
                                      'Complete full course',
                                    ),
                                    _quickMedChip(
                                      '+ Cetirizine 10mg',
                                      'Tab. Cetirizine 10mg',
                                      '1 Tablet',
                                      'OD (at bedtime)',
                                      '5 days',
                                      'May cause mild drowsiness',
                                    ),
                                  ],
                                ),
                                const Gap(14),
                                if (_medications.isEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 28, horizontal: 16),
                                    decoration: BoxDecoration(
                                      color: colorScheme.surfaceContainerLowest,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: colorScheme.outlineVariant),
                                    ),
                                    child: Column(
                                      children: [
                                        Icon(Icons.vaccines_outlined,
                                            size: 32,
                                            color: colorScheme.outline),
                                        const Gap(8),
                                        Text(
                                          'No medicines prescribed yet.',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                        const Gap(4),
                                        Text(
                                          'Use the composer above or tap a quick-add chip.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: colorScheme.outline,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  ListView.separated(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemCount: _medications.length,
                                    separatorBuilder: (_, __) => const Gap(8),
                                    itemBuilder: (context, idx) {
                                      final m = _medications[idx];
                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: colorScheme
                                              .surfaceContainerLowest,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(
                                              color:
                                                  colorScheme.outlineVariant),
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            CircleAvatar(
                                              radius: 13,
                                              backgroundColor:
                                                  colorScheme.primaryContainer,
                                              child: Text(
                                                '${idx + 1}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: colorScheme
                                                      .onPrimaryContainer,
                                                ),
                                              ),
                                            ),
                                            const Gap(10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    m['name'] ?? '',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 14,
                                                    ),
                                                  ),
                                                  const Gap(4),
                                                  Wrap(
                                                    spacing: 6,
                                                    runSpacing: 4,
                                                    children: [
                                                      _metaBadge(
                                                        m['dosage'] ?? '',
                                                        colorScheme
                                                            .secondaryContainer,
                                                        colorScheme
                                                            .onSecondaryContainer,
                                                      ),
                                                      _metaBadge(
                                                        m['frequency'] ?? '',
                                                        colorScheme
                                                            .surfaceContainerHighest,
                                                        colorScheme.onSurface,
                                                      ),
                                                      _metaBadge(
                                                        m['duration'] ?? '',
                                                        colorScheme
                                                            .surfaceContainerHighest,
                                                        colorScheme.onSurface,
                                                      ),
                                                    ],
                                                  ),
                                                  if ((m['instructions'] ?? '')
                                                      .isNotEmpty) ...[
                                                    const Gap(4),
                                                    Text(
                                                      m['instructions']!,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 18),
                                              tooltip: 'Edit medicine',
                                              onPressed: () =>
                                                  _showMedicineDialog(
                                                      editIndex: idx),
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.delete_outline,
                                                size: 18,
                                                color: Colors.red.shade700,
                                              ),
                                              tooltip: 'Remove',
                                              onPressed: () => setState(() =>
                                                  _medications.removeAt(idx)),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );

                        if (isNarrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [leftColumn, const Gap(16), rightColumn],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 6, child: leftColumn),
                            const Gap(16),
                            Expanded(flex: 5, child: rightColumn),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _metaBadge(String label, Color bg, Color fg) {
    if (label.trim().isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _iconMeta(IconData icon, String text, ColorScheme colorScheme) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: colorScheme.onSurfaceVariant),
        const Gap(4),
        Text(
          text,
          style: TextStyle(
            fontSize: 13,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _quickMedChip(
    String label,
    String name,
    String dosage,
    String frequency,
    String duration,
    String instructions,
  ) {
    return ActionChip(
      avatar: const Icon(Icons.add, size: 14),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      visualDensity: VisualDensity.compact,
      onPressed: () {
        _addMedicineIfNotPresent(
            name, dosage, frequency, duration, instructions);
        setState(() {});
      },
    );
  }

  Widget _vitalsField(
    String label,
    TextEditingController controller,
    String unit, {
    required double min,
    required double max,
    String? Function()? extraValidator,
  }) {
    return SizedBox(
      width: 145,
      child: TextFormField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          suffixText: unit,
          isDense: false,
          border: const OutlineInputBorder(),
        ),
        validator: (value) {
          final text = value?.trim() ?? '';

          if (text.isEmpty) return null;

          final number = double.tryParse(text);

          if (number == null) {
            return 'Enter a valid number';
          }

          if (number < min || number > max) {
            return 'Range: $min–$max';
          }

          return extraValidator?.call();
        },
        onChanged: (_) => setState(() {
          _vitalsFormKey.currentState?.validate();
        }),
      ),
    );
  }
}
