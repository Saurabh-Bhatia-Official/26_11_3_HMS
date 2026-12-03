import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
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
  final _depositController = TextEditingController();

  String _ward = 'All';
  String _bed = '';
  String _doctor = '';
  String? _doctorMembershipId;
  String _paymentMode = 'Cash';

  Future<void> _admit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final db = ref.read(appDatabaseProvider);
    final nameText = _patientController.text.trim();
    String patientName = nameText;
    String uhid = 'WALK-IN';

    if (nameText.contains('(') && nameText.contains(')')) {
      patientName = nameText.split('(').first.trim();
      uhid = nameText.split('(').last.replaceAll(')', '').trim();
    }

    final remoteSession = ref.read(sessionProvider).user?.isRemote ?? false;

    // Resolve and validate the active hospital before accessing patient data.
    final hospitalSession = ref.read(onlineHospitalSessionProvider);
    final profileHospitalId =
        int.tryParse(hospitalSession.hospital?.hospitalId ?? '');
    final userHospitalId = int.tryParse(hospitalSession.user?.hospitalId ?? '');

    if (profileHospitalId != null &&
        userHospitalId != null &&
        profileHospitalId != userHospitalId) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Authenticated hospital information does not match.'),
        ),
      );
      return;
    }

    final hospitalId = profileHospitalId ?? userHospitalId;
    if (hospitalId == null || hospitalId <= 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A valid hospital ID is required for admission.'),
        ),
      );
      return;
    }

    final localPatient = await db.patientsDao.findPatientByUhid(
      uhid,
      hospitalId: hospitalId,
    );

    if (remoteSession && localPatient == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a synced patient before admission.'),
        ),
      );
      return;
    }

    final selectedBed = remoteSession
        ? (await db.hmsDao.getAllBeds())
            .where((b) =>
                b.bedNo == _bed &&
                b.status.toLowerCase() == 'available' &&
                (_ward == 'All' || b.ward == _ward))
            .firstOrNull
        : null;

    if (remoteSession && selectedBed == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select an available bed before admission.'),
        ),
      );
      return;
    }

    if (remoteSession &&
        (_doctorMembershipId == null || _doctorMembershipId!.isEmpty)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select an active hospital doctor before admission.'),
        ),
      );
      return;
    }

    final depositAmount = double.parse(_depositController.text.trim());
    final deposit = (depositAmount * 100).round();
    final now = DateTime.now();
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final visitUuid = const Uuid().v4();
    final admissionUuid = const Uuid().v4();

    final admission = IpdAdmissionModel(
      id: 0,
      uuid: admissionUuid,
      visitUuid: visitUuid,
      patientName: patientName,
      uhid: uhid,
      ward: _ward,
      bedNo: _bed,
      doctorName: _doctor,
      admitDate: dateStr,
      days: 1,
      diagnosis: _reasonController.text.trim(),
      status: 'Admitted',
      depositPaise: deposit,
      notes: [],
      medications: [],
    );

    await db.hmsDao.insertIpdAdmission(admission);

    String? syncError;
    if (remoteSession && localPatient != null && selectedBed != null) {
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
        }),
      );

      final errors = await ref.read(hmsSyncServiceProvider).syncPending();
      if (errors.isNotEmpty) syncError = errors.first;
    }

    ref.invalidate(ipdAdmissionsListProvider);
    ref.invalidate(bedsListProvider);
    ref.invalidate(dashboardStatsProvider);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            syncError == null
                ? '$patientName admitted to $_ward Bed $_bed.'
                : 'Admission saved locally; backend sync failed: $syncError',
          ),
          backgroundColor: syncError == null
              ? Colors.green.shade700
              : Colors.orange.shade800,
        ),
      );
      context.go(AppRoutes.ipd);
    }
  }

  @override
  void dispose() {
    _patientController.dispose();
    _reasonController.dispose();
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
                                '${p.name} (${p.uhid}) - ${p.phone ?? "-"}',
                              ),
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
                              initialValue:
                                  wards.contains(_ward) ? _ward : wards.first,
                              decoration: const InputDecoration(
                                labelText: 'Ward *',
                                prefixIcon: Icon(Icons.apartment),
                              ),
                              items: wards
                                  .map(
                                    (w) => DropdownMenuItem(
                                      value: w,
                                      child: Text(
                                        w == 'All' ? 'All Wards' : '$w Ward',
                                      ),
                                    ),
                                  )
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
                                      .map(
                                        (b) => DropdownMenuItem(
                                          value: b.bedNo,
                                          child: Text(
                                            '${b.bedNo} (${b.ward}) - ${b.tariffFormatted}/day',
                                          ),
                                        ),
                                      )
                                      .toList()
                                  : const [
                                      DropdownMenuItem(
                                        value: '',
                                        child: Text('No available beds'),
                                      ),
                                    ],
                              onChanged: (v) {
                                if (v != null && v.isNotEmpty) {
                                  setState(() => _bed = v);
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
                        initialValue: doctors.contains(_doctor)
                            ? _doctor
                            : (doctors.isNotEmpty ? doctors.first : null),
                        decoration: const InputDecoration(
                          labelText: 'Admitting / Attending Doctor *',
                          prefixIcon: Icon(Icons.person_pin),
                        ),
                        items: doctors.isNotEmpty
                            ? doctors
                                .map(
                                  (d) => DropdownMenuItem(
                                    value: d,
                                    child: Text(d),
                                  ),
                                )
                                .toList()
                            : const [
                                DropdownMenuItem(
                                  value: '',
                                  child: Text('No doctors registered'),
                                ),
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
                        'Financial Deposit & Advance',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Gap(16),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _depositController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'e.g. 5000 or 5000.50',
                                helperText: 'Enter amount in Indian Rupees',
                                labelText: 'Advance Deposit Amount (₹) *',
                                prefixIcon: Icon(Icons.currency_rupee),
                              ),
                              validator: (v) {
                                final value = v?.trim() ?? '';

                                if (value.isEmpty) {
                                  return 'Advance deposit is required';
                                }

                                final amount = double.tryParse(value);

                                if (amount == null || !amount.isFinite) {
                                  return 'Enter a valid amount';
                                }

                                if (amount <= 0) {
                                  return 'Deposit must be greater than ₹0';
                                }

                                return null;
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: const [
                                'Cash',
                                'UPI / QR',
                                'Card (POS)',
                                'Bank Transfer (NEFT)',
                              ].contains(_paymentMode)
                                  ? _paymentMode
                                  : 'Cash',
                              decoration: const InputDecoration(
                                labelText: 'Payment Mode',
                                prefixIcon: Icon(Icons.payment),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Cash',
                                  child: Text('Cash'),
                                ),
                                DropdownMenuItem(
                                  value: 'UPI / QR',
                                  child: Text('UPI / QR'),
                                ),
                                DropdownMenuItem(
                                  value: 'Card (POS)',
                                  child: Text('Card (POS)'),
                                ),
                                DropdownMenuItem(
                                  value: 'Bank Transfer (NEFT)',
                                  child: Text('NEFT / RTGS'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _paymentMode = v);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const Gap(32),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton(
                            onPressed: () => context.go(AppRoutes.ipd),
                            child: const Text('Cancel'),
                          ),
                          const Gap(12),
                          FilledButton.icon(
                            onPressed: _admit,
                            icon: const Icon(Icons.check, size: 18),
                            label: const Text('Confirm Admission & Assign Bed'),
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
}
