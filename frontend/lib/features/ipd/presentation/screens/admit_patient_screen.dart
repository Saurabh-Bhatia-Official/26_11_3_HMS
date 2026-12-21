import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/core/utils/advance_payment_validator.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:uuid/uuid.dart';

class AdmitPatientScreen extends ConsumerStatefulWidget {
  const AdmitPatientScreen({super.key});

  @override
  ConsumerState<AdmitPatientScreen> createState() => _AdmitPatientScreenState();
}

class _AdmitPatientScreenState extends ConsumerState<AdmitPatientScreen> {
  final _formKey = GlobalKey<FormState>();
  final _patientController = TextEditingController();
  final _reasonController = TextEditingController();
  final _expectedDaysController = TextEditingController(text: '1');
  final _payableAmountController = TextEditingController();
  final _depositController = TextEditingController();

  String _ward = 'All';
  String _bed = '';
  String _doctor = '';
  String? _doctorMembershipId;
  String _paymentMode = 'Cash';
  bool _payableManuallyEdited = false;
  bool _isSubmitting = false;
  String? _lastSyncedBedKey;
  late final String _visitUuid = const Uuid().v4();
  late final String _admissionUuid = const Uuid().v4();

  @override
  void initState() {
    super.initState();
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() {
          _patientController.clear();
          _expectedDaysController.text = '1';
          _payableAmountController.clear();
          _depositController.clear();
          _payableManuallyEdited = false;
          _lastSyncedBedKey = null;
          _ward = 'All';
          _bed = '';
          _doctor = '';
          _doctorMembershipId = null;
        });
      }
    });
  }

  int get _expectedDays {
    final parsed = int.tryParse(_expectedDaysController.text.trim()) ?? 1;
    return parsed < 1 ? 1 : parsed;
  }

  int get _payableAmountPaise =>
      AdvancePaymentValidator.parseRupeesToPaise(
          _payableAmountController.text) ??
      0;

  int get _enteredAdvancePaise =>
      AdvancePaymentValidator.parseRupeesToPaise(_depositController.text) ?? 0;

  int get _minimumAdvancePaise =>
      AdvancePaymentValidator.calculateMinimumAdvancePaise(_payableAmountPaise);

  int get _remainingBalancePaise =>
      AdvancePaymentValidator.calculateRemainingBalancePaise(
        _payableAmountPaise,
        _enteredAdvancePaise,
      );

  bool get _isAdvanceValid {
    final payable = AdvancePaymentValidator.parseRupeesToPaise(
      _payableAmountController.text,
    );
    final advance = AdvancePaymentValidator.parseRupeesToPaise(
      _depositController.text,
    );
    if (payable == null || payable <= 0) return false;
    return AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: advance,
          mandatory: true,
        ) ==
        null;
  }

  void _syncPayableFromBed(BedModel? bed, {bool force = false}) {
    if (bed == null) return;
    if (_payableManuallyEdited && !force) return;
    final totalPaise =
        bed.tariffPaise > 0 ? bed.tariffPaise * _expectedDays : 0;
    final formatted = totalPaise > 0
        ? (totalPaise % 100 == 0
            ? (totalPaise ~/ 100).toString()
            : (totalPaise / 100).toStringAsFixed(2))
        : '';
    if (_payableAmountController.text != formatted) {
      _payableAmountController.text = formatted;
    }
  }

  void _setAdvancePaise(int paise) {
    final text = paise % 100 == 0
        ? (paise ~/ 100).toString()
        : (paise / 100).toStringAsFixed(2);
    setState(() {
      _depositController.text = text;
    });
    _formKey.currentState?.validate();
  }

  Future<void> _admit() async {
    if (_isSubmitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final payablePaise = AdvancePaymentValidator.parseRupeesToPaise(
          _payableAmountController.text,
        ) ??
        0;
    final deposit = AdvancePaymentValidator.parseRupeesToPaise(
      _depositController.text,
    );
    final advanceError = AdvancePaymentValidator.validateAdvancePaymentPaise(
      totalPayablePaise: payablePaise,
      advancePaise: deposit,
      mandatory: true,
    );
    if (advanceError != null || deposit == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(advanceError ??
                AdvancePaymentValidator.minimumAdvanceErrorMessage),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return;
    }

    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    final nameText = _patientController.text.trim();
    String patientName = nameText;
    String uhid = 'WALK-IN';
    if (nameText.contains('(') && nameText.contains(')')) {
      patientName = nameText.split('(').first.trim();
      uhid = nameText.split('(').last.replaceAll(')', '').trim();
    }
    final isRemoteUser = ref.read(sessionProvider).user?.isRemote ?? false;
    final remoteSession = isRemoteUser && !hospitalKey.startsWith('local_id:');

    setState(() => _isSubmitting = true);
    try {
      final localPatient = await db.patientsDao
          .findPatientByUhid(uhid, hospitalKey: hospitalKey);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      if (remoteSession && localPatient == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Select a synced patient before admission.')),
        );
        return;
      }

      final allLocalBeds = await db.hmsDao.getAllBeds(hospitalKey: hospitalKey);
      final selectedBed = allLocalBeds
          .where((b) =>
              b.bedNo == _bed &&
              b.status.toLowerCase() == 'available' &&
              (_ward == 'All' || b.ward == _ward))
          .firstOrNull;
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      if (selectedBed == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Select an available bed before admission.'),
        ));
        return;
      }
      if (remoteSession &&
          (_doctorMembershipId == null || _doctorMembershipId!.isEmpty)) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Select an active hospital doctor before admission.'),
        ));
        return;
      }

      final now = DateTime.now();
      final dateStr = '${now.day}/${now.month}/${now.year}';
      final visitUuid = _visitUuid;
      final admissionUuid = _admissionUuid;
      final wardName = selectedBed.ward.isNotEmpty ? selectedBed.ward : _ward;

      final admission = IpdAdmissionModel(
        id: 0,
        uuid: admissionUuid,
        visitUuid: visitUuid,
        patientName: patientName,
        uhid: uhid,
        ward: wardName,
        roomNo: selectedBed.roomNo,
        bedNo: selectedBed.bedNo,
        doctorName: _doctor,
        admitDate: dateStr,
        days: _expectedDays,
        diagnosis: _reasonController.text.trim(),
        status: 'Admitted',
        depositPaise: deposit,
        payableAmountPaise: payablePaise,
        notes: [],
        medications: [],
      );

      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      await db.hmsDao.insertIpdAdmission(admission, hospitalKey: hospitalKey);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      String? syncError;
      if (remoteSession && localPatient != null) {
        final serverDate =
            DateTime.now().toUtc().toIso8601String().substring(0, 10);
        await db.hmsDao.enqueueSyncOperation(
          operationId: visitUuid,
          resourceType: 'visit',
          method: 'POST',
          path: '/api/visits',
          payloadJson: jsonEncode({
            'uuid': visitUuid,
            'patientUuid': localPatient.uuid,
            'visitType': 'ipd',
            'visitDate': serverDate,
            'status': 'open',
          }),
          hospitalKey: hospitalKey,
        );
        await db.hmsDao.enqueueSyncOperation(
          operationId: admissionUuid,
          resourceType: 'admission',
          method: 'POST',
          path: '/api/ipd/admissions',
          payloadJson: jsonEncode({
            'uuid': admissionUuid,
            'patientUuid': localPatient.uuid,
            'visitUuid': visitUuid,
            'bedNo': selectedBed.bedNo,
            'wardName': selectedBed.ward,
            'doctorName': _doctor.split(' (').first.trim(),
            'doctorMembershipId': _doctorMembershipId,
            'admitDate': now.toUtc().toIso8601String(),
            'reason': _reasonController.text.trim(),
            'depositPaise': deposit,
            'payableAmountPaise': payablePaise,
          }),
          hospitalKey: hospitalKey,
        );
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        final errors = await ref.read(hmsSyncServiceProvider).syncPending();
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        if (errors.isNotEmpty) syncError = errors.first;
      }
      ref.invalidate(ipdAdmissionsListProvider);
      ref.invalidate(bedsListProvider);
      ref.invalidate(dashboardStatsProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(syncError == null
                ? '$patientName admitted to $wardName Bed ${selectedBed.bedNo}.'
                : 'Admission saved locally; backend sync pending: $syncError'),
            backgroundColor: syncError == null
                ? Colors.green.shade700
                : Colors.orange.shade800,
          ),
        );
        context.go(AppRoutes.ipd);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not admit patient: $error'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  void dispose() {
    _patientController.dispose();
    _reasonController.dispose();
    _expectedDaysController.dispose();
    _payableAmountController.dispose();
    _depositController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final patientsAsync = ref.watch(patientListProvider);
    final bedsAsync = ref.watch(bedsListProvider);
    final staffAsync = ref.watch(staffListProvider);
    final doctorMembershipsAsync = ref.watch(ipdDoctorMembershipsProvider);
    final remoteSession = ref.watch(sessionProvider).user?.isRemote ?? false;

    final patients = patientsAsync.value ?? [];
    final allBeds = bedsAsync.value ?? [];
    final availableBeds =
        allBeds.where((b) => b.status == 'Available').toList();
    final wards = ['All', ...availableBeds.map((b) => b.ward).toSet()];

    final filteredBeds = _ward == 'All'
        ? availableBeds
        : availableBeds.where((b) => b.ward == _ward).toList();

    if (_bed.isEmpty && filteredBeds.isNotEmpty) {
      _bed = filteredBeds.first.bedNo;
    } else if (filteredBeds.isNotEmpty &&
        !filteredBeds.any((b) => b.bedNo == _bed)) {
      _bed = filteredBeds.first.bedNo;
    }

    final activeBed = filteredBeds.where((b) => b.bedNo == _bed).firstOrNull;
    final activeBedKey = activeBed == null
        ? null
        : '${activeBed.ward}|${activeBed.bedNo}|${activeBed.tariffPaise}';
    if (activeBedKey != _lastSyncedBedKey) {
      _lastSyncedBedKey = activeBedKey;
      if (!_payableManuallyEdited && activeBed != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_payableManuallyEdited) {
            setState(() => _syncPayableFromBed(activeBed));
          }
        });
      }
    }

    final doctorMemberships =
        doctorMembershipsAsync.value ?? const <Map<String, dynamic>>[];
    String remoteDoctorLabel(Map<String, dynamic> doctor) {
      final membershipId = doctor['membershipId']?.toString() ?? '';
      final suffix = membershipId.length >= 8
          ? membershipId.substring(0, 8)
          : membershipId;
      final specialization = doctor['specialization']?.toString() ?? '';
      return '${doctor['displayName'] ?? 'Doctor'} ($specialization) · $suffix';
    }

    final hasRemoteDoctorChoices =
        remoteSession && doctorMemberships.isNotEmpty;
    final doctors = hasRemoteDoctorChoices
        ? doctorMemberships.map(remoteDoctorLabel).toList()
        : (staffAsync.value ?? [])
            .where((s) => s.role.toLowerCase().contains('doctor'))
            .map((s) => '${s.name} (${s.department})')
            .toSet()
            .toList();

    if (_doctor.isEmpty && doctors.isNotEmpty) {
      _doctor = doctors.first;
      if (hasRemoteDoctorChoices) {
        _doctorMembershipId = doctorMemberships
            .firstWhere(
              (doctor) => remoteDoctorLabel(doctor) == _doctor,
            )['membershipId']
            ?.toString();
      }
    } else if (doctors.isNotEmpty && !doctors.contains(_doctor)) {
      _doctor = doctors.first;
      if (hasRemoteDoctorChoices) {
        _doctorMembershipId = doctorMemberships
            .firstWhere(
              (doctor) => remoteDoctorLabel(doctor) == _doctor,
            )['membershipId']
            ?.toString();
      }
    }

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Inpatient Admission (ADT)'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(AppRoutes.ipd),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Card(
              elevation: 1,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Form(
                  key: _formKey,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Patient Admission Details',
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Gap(24),

                      // Patient Selector
                      if (patients.isNotEmpty) ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Select Registered Patient *',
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
                              _patientController.text = val;
                            }
                          },
                        ),
                        const Gap(12),
                      ],
                      TextFormField(
                        controller: _patientController,
                        decoration: const InputDecoration(
                          labelText: 'Patient Name & UHID *',
                          hintText: 'Select above or enter name (UHID)',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (v) =>
                            v == null || v.isEmpty ? 'Required' : null,
                      ),
                      const Gap(16),

                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue:
                                  wards.contains(_ward) ? _ward : wards.first,
                              decoration: const InputDecoration(
                                labelText: 'Ward *',
                                prefixIcon: Icon(Icons.apartment),
                              ),
                              items: wards
                                  .map((w) => DropdownMenuItem(
                                      value: w,
                                      child: Text(w == 'All'
                                          ? 'All Wards'
                                          : '$w Ward')))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() {
                                    _ward = v;
                                  });
                                }
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue:
                                  filteredBeds.any((b) => b.bedNo == _bed)
                                      ? _bed
                                      : (filteredBeds.isNotEmpty
                                          ? filteredBeds.first.bedNo
                                          : null),
                              decoration: const InputDecoration(
                                labelText: 'Available Bed *',
                                prefixIcon: Icon(Icons.hotel),
                              ),
                              items: filteredBeds.isNotEmpty
                                  ? filteredBeds
                                      .map((b) => DropdownMenuItem(
                                          value: b.bedNo,
                                          child: Text(
                                              '${b.bedNo} (${b.ward}) - ${b.tariffFormatted}/day')))
                                      .toList()
                                  : const [
                                      DropdownMenuItem(
                                          value: '',
                                          child: Text('No available beds'))
                                    ],
                              onChanged: (v) {
                                if (v != null && v.isNotEmpty) {
                                  final picked = filteredBeds
                                      .where((b) => b.bedNo == v)
                                      .firstOrNull;
                                  setState(() {
                                    _bed = v;
                                    _syncPayableFromBed(picked);
                                  });
                                }
                              },
                              validator: (v) => v == null || v.isEmpty
                                  ? 'Bed required'
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const Gap(16),

                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: doctors.contains(_doctor)
                            ? _doctor
                            : (doctors.isNotEmpty ? doctors.first : null),
                        decoration: const InputDecoration(
                          labelText: 'Admitting / Attending Doctor *',
                          prefixIcon: Icon(Icons.person_pin),
                        ),
                        items: doctors.isNotEmpty
                            ? doctors
                                .map((d) =>
                                    DropdownMenuItem(value: d, child: Text(d)))
                                .toList()
                            : const [
                                DropdownMenuItem(
                                    value: '',
                                    child: Text('No doctors registered'))
                              ],
                        onChanged: (v) {
                          if (v != null && v.isNotEmpty) {
                            setState(() {
                              _doctor = v;
                              if (hasRemoteDoctorChoices) {
                                _doctorMembershipId = doctorMemberships
                                    .firstWhere(
                                      (doctor) =>
                                          remoteDoctorLabel(doctor) == v,
                                    )['membershipId']
                                    ?.toString();
                              }
                            });
                          }
                        },
                        validator: (v) =>
                            v == null || v.isEmpty ? 'Doctor required' : null,
                      ),
                      const Gap(16),

                      TextFormField(
                        controller: _reasonController,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText:
                              'Provisional Diagnosis / Admission Reason *',
                          hintText: 'Enter clinical reason for inpatient stay',
                          prefixIcon: Icon(Icons.notes),
                        ),
                        validator: (v) {
                          final value = v?.trim() ?? '';

                          if (value.isEmpty) {
                            return 'Provisional diagnosis is required';
                          }

                          if (value.length < 3) {
                            return 'Enter at least 3 characters';
                          }

                          return null;
                        },
                      ),
                      const Gap(24),

                      Text(
                        'Financial Deposit & Advance (25% Minimum Rule)',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Gap(12),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: _expectedDaysController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Expected Stay (Days)',
                                prefixIcon: Icon(Icons.calendar_today_outlined),
                              ),
                              onChanged: (_) {
                                setState(() {
                                  if (!_payableManuallyEdited) {
                                    _syncPayableFromBed(activeBed, force: true);
                                  }
                                });
                              },
                              validator: (v) {
                                final d = int.tryParse((v ?? '').trim());
                                if (d == null || d < 1) {
                                  return 'Enter ≥ 1 day';
                                }
                                return null;
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: _payableAmountController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: InputDecoration(
                                labelText: 'Total Actual Payable Amount (₹) *',
                                hintText: 'e.g. 8000',
                                helperText: activeBed != null &&
                                        activeBed.tariffPaise > 0
                                    ? 'Bed tariff: ${activeBed.tariffFormatted}/day'
                                    : 'Enter final payable amount after discounts',
                                prefixIcon: const Icon(Icons.receipt_long),
                              ),
                              onChanged: (_) {
                                setState(() {
                                  _payableManuallyEdited = true;
                                });
                              },
                              validator: (v) {
                                final parsed =
                                    AdvancePaymentValidator.parseRupeesToPaise(
                                        v ?? '');
                                if (parsed == null || parsed <= 0) {
                                  return 'Enter a valid payable amount > ₹0';
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const Gap(12),
                      if (_payableAmountPaise > 0) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer
                                .withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _isAdvanceValid
                                  ? Colors.green.shade300
                                  : colorScheme.outlineVariant,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 20,
                                runSpacing: 10,
                                children: [
                                  _summaryMetric(
                                    'Total Actual Payable',
                                    AdvancePaymentValidator.formatRupees(
                                        _payableAmountPaise),
                                    colorScheme.onSurface,
                                  ),
                                  _summaryMetric(
                                    'Minimum Advance (25%)',
                                    AdvancePaymentValidator.formatRupees(
                                        _minimumAdvancePaise),
                                    Colors.orange.shade900,
                                  ),
                                  _summaryMetric(
                                    'Entered Advance',
                                    AdvancePaymentValidator.formatRupees(
                                        _enteredAdvancePaise),
                                    _isAdvanceValid
                                        ? Colors.green.shade800
                                        : Colors.red.shade700,
                                  ),
                                  _summaryMetric(
                                    'Remaining Balance',
                                    AdvancePaymentValidator.formatRupees(
                                        _remainingBalancePaise),
                                    colorScheme.primary,
                                  ),
                                ],
                              ),
                              const Gap(10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  ActionChip(
                                    label: Text(
                                      '25% Minimum (${AdvancePaymentValidator.formatRupees(_minimumAdvancePaise, showZeroDecimals: false)})',
                                    ),
                                    onPressed: () =>
                                        _setAdvancePaise(_minimumAdvancePaise),
                                  ),
                                  ActionChip(
                                    label: const Text('50%'),
                                    onPressed: () => _setAdvancePaise(
                                      (_payableAmountPaise + 1) ~/ 2,
                                    ),
                                  ),
                                  ActionChip(
                                    label: const Text('Full Payment'),
                                    onPressed: () =>
                                        _setAdvancePaise(_payableAmountPaise),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const Gap(14),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _depositController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: InputDecoration(
                                hintText: _minimumAdvancePaise > 0
                                    ? 'Min ${(_minimumAdvancePaise / 100).toStringAsFixed(0)}'
                                    : 'e.g. 2000',
                                helperText: _minimumAdvancePaise > 0
                                    ? 'Minimum required: ${AdvancePaymentValidator.formatRupees(_minimumAdvancePaise)} (25%)'
                                    : 'Minimum 25% of total payable amount',
                                labelText: 'Advance Deposit Amount (₹) *',
                                prefixIcon: const Icon(Icons.currency_rupee),
                              ),
                              onChanged: (_) => setState(() {}),
                              validator: (v) {
                                final value = v?.trim() ?? '';
                                if (value.isEmpty) {
                                  return AdvancePaymentValidator
                                      .minimumAdvanceErrorMessage;
                                }
                                final advance =
                                    AdvancePaymentValidator.parseRupeesToPaise(
                                        value);
                                return AdvancePaymentValidator
                                    .validateAdvancePaymentPaise(
                                  totalPayablePaise: _payableAmountPaise,
                                  advancePaise: advance,
                                  mandatory: true,
                                );
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue: const [
                                'Cash',
                                'UPI / QR',
                                'Card (POS)',
                                'Bank Transfer (NEFT)'
                              ].contains(_paymentMode)
                                  ? _paymentMode
                                  : 'Cash',
                              decoration: const InputDecoration(
                                labelText: 'Payment Mode',
                                prefixIcon: Icon(Icons.payment),
                              ),
                              items: const [
                                DropdownMenuItem(
                                    value: 'Cash', child: Text('Cash')),
                                DropdownMenuItem(
                                    value: 'UPI / QR', child: Text('UPI / QR')),
                                DropdownMenuItem(
                                    value: 'Card (POS)',
                                    child: Text('Card (POS)')),
                                DropdownMenuItem(
                                    value: 'Bank Transfer (NEFT)',
                                    child: Text('NEFT / RTGS')),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _paymentMode = v);
                              },
                            ),
                          ),
                        ],
                      ),
                      const Gap(32),

                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: _isSubmitting
                                ? null
                                : () => context.go(AppRoutes.ipd),
                            child: const Text('Cancel'),
                          ),
                          FilledButton.icon(
                            onPressed: (_isSubmitting || !_isAdvanceValid)
                                ? null
                                : _admit,
                            icon: _isSubmitting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.check, size: 18),
                            label: Text(_isSubmitting
                                ? 'Admitting...'
                                : 'Confirm Admission & Assign Bed'),
                          ),
                        ],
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

  Widget _summaryMetric(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const Gap(2),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }
}
