import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:uuid/uuid.dart';

class StaffFormScreen extends ConsumerStatefulWidget {
  const StaffFormScreen({
    super.key,
    this.staffId,
    this.existingStaff,
    this.doctorOnly = false,
  });

  final int? staffId;
  final StaffModel? existingStaff;
  final bool doctorOnly;

  @override
  ConsumerState<StaffFormScreen> createState() => _StaffFormScreenState();
}

class _StaffFormScreenState extends ConsumerState<StaffFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _qualificationController = TextEditingController();
  final _regNoController = TextEditingController();
  final _feeController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  // Doctor is intentionally excluded from normal staff registration.
  String _role = 'Nurse';
  String _department = 'General Medicine';
  String _status = 'Active';

  bool _isLoading = true;
  bool _isSaving = false;

  StaffModel? _loadedStaff;

  final List<String> _roles = [
    'Nurse',
    'Pharmacist',
    'Lab Technician',
    'Receptionist',
    'Accounts',
    'Administrator',
  ];

  final List<String> _departments = [
    'General Medicine',
    'Cardiology',
    'Orthopaedics',
    'Pediatrics',
    'Obstetrics & Gynaecology',
    'Emergency / Casualty',
    'Nursing',
    'Reception',
    'Laboratory Services',
    'Pharmacy',
    'Accounts',
    'Administration',
  ];

  final List<String> _statuses = [
    'Active',
    'On Leave',
    'Inactive',
  ];

  bool get _isEditing => widget.staffId != null || widget.existingStaff != null;

  bool get _isEditingDoctor {
    final target = _loadedStaff ?? widget.existingStaff;
    return target != null && target.role.toLowerCase().startsWith('doctor');
  }

  // Doctor mode applies to dedicated doctor registration and editing an existing doctor.
  bool get _isDoctorProfile => widget.doctorOnly || _isEditingDoctor;

  // Credentials are required only when creating a new remote doctor account.
  bool get _isDoctorRegistration => widget.doctorOnly && !_isEditing;

  // The effective role is Doctor on the dedicated doctor form or when editing a doctor.
  String get _effectiveRole => _isDoctorProfile ? 'Doctor' : _role;

  bool get _requiresRegistrationNumber => const {
        'doctor',
        'nurse',
        'pharmacist'
      }.contains(_effectiveRole.toLowerCase());

  String get _registrationLabel => switch (_effectiveRole.toLowerCase()) {
        'doctor' => 'Medical Registration No.',
        'nurse' => 'Nursing Registration No.',
        'pharmacist' => 'Pharmacy License No.',
        _ => 'Employee / Registration No.',
      };

  String get _formTitle => _isDoctorProfile
      ? (_isEditing ? 'Edit Doctor Profile' : 'Doctor Registration')
      : _isEditing
          ? 'Edit Staff Profile'
          : 'Add Practitioner / Staff Member';

  String? _loadedHospitalKey;

  @override
  void initState() {
    super.initState();

    _loadedHospitalKey = ref.read(activeHospitalKeyProvider);

    ref.listenManual<String?>(
      activeHospitalKeyProvider,
      (previous, next) {
        if (previous != next && mounted) {
          setState(() {
            _loadedHospitalKey = next;
            _loadedStaff = null;
            _isLoading = true;

            _nameController.clear();
            _phoneController.clear();
            _emailController.clear();
            _regNoController.clear();
            _qualificationController.clear();
            _feeController.clear();
          });

          _initData();
        }
      },
    );

    _initData();
  }

  Future<void> _initData() async {
    if (widget.existingStaff != null) {
      _applyStaff(widget.existingStaff!);

      if (mounted) {
        setState(() => _isLoading = false);
      }

      return;
    }

    final hospitalKey = ref.read(activeHospitalKeyProvider);
    final guard = TenantRequestGuard(hospitalKey);

    if (widget.staffId != null &&
        widget.staffId! > 0 &&
        TenantScope.isScopedHospitalKey(hospitalKey)) {
      final db = ref.read(appDatabaseProvider);

      final staff = await db.hmsDao.getStaffById(
        widget.staffId!,
        hospitalKey: hospitalKey,
      );

      if (!mounted ||
          !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        return;
      }

      if (staff != null) {
        _loadedHospitalKey = hospitalKey;
        _applyStaff(staff);
      }

      if (mounted) {
        setState(() => _isLoading = false);
      }

      return;
    }

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  void _applyStaff(StaffModel s) {
    _loadedStaff = s;

    _nameController.text = s.name;
    _phoneController.text = s.phone;
    _emailController.text = s.email;
    _regNoController.text = s.regNo;
    _qualificationController.text = s.qualification;
    _feeController.text = (s.feePaise / 100).toStringAsFixed(0);

    _status = _statuses.contains(s.status) ? s.status : 'Active';

    final normalizedRole = s.role.toLowerCase();
    if (!normalizedRole.startsWith('doctor')) {
      for (final role in _roles) {
        if (normalizedRole.startsWith(role.toLowerCase())) {
          _role = role;
          break;
        }
      }
    }

    final dept = s.department.trim();
    if (dept.isNotEmpty) {
      if (_departments.contains(dept)) {
        _department = dept;
      } else {
        _departments.insert(0, dept);
        _department = dept;
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _qualificationController.dispose();
    _regNoController.dispose();
    _feeController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();

    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() => _isSaving = true);

    try {
      final db = ref.read(appDatabaseProvider);

      final fee = (int.tryParse(_feeController.text.trim()) ?? 0) * 100;

      final now = DateTime.now();
      final qual = _qualificationController.text.trim();

      final roleString =
          qual.isNotEmpty ? '$_effectiveRole ($qual)' : _effectiveRole;

      final enteredEmail = _emailController.text.trim();

      final email = enteredEmail.isNotEmpty
          ? enteredEmail
          : '${_nameController.text.trim().toLowerCase().replaceAll(' ', '.')}@hospital.local';

      final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider),
      );

      final guard = TenantRequestGuard(hospitalKey);
      final remoteEnabled = ref.read(backendApiClientProvider).isConfigured &&
          (ref.read(sessionProvider).user?.isHospitalScopedRemote ?? false) &&
          !hospitalKey.startsWith('local_id:');

      final remoteDepartments =
          ref.read(staffDepartmentsProvider).valueOrNull ??
              const <Map<String, dynamic>>[];
      int? matchedDepartmentId;
      for (final dept in remoteDepartments) {
        if ((dept['name']?.toString().trim().toLowerCase() ?? '') ==
            _department.trim().toLowerCase()) {
          matchedDepartmentId = (dept['staffDepartmentId'] as num?)?.toInt();
          break;
        }
      }

      String toApiRole(String label) => switch (label.toLowerCase()) {
            'doctor' => 'doctor',
            'nurse' => 'nurse',
            'pharmacist' => 'pharmacy',
            'lab technician' => 'lab',
            'receptionist' => 'reception',
            'accounts' => 'accounts',
            'administrator' => 'admin',
            _ => 'staff',
          };

      if (_isEditing) {
        if (_loadedHospitalKey != null && _loadedHospitalKey != hospitalKey) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Active hospital changed while editing. '
                  'Reopen staff profile before saving.',
                ),
              ),
            );
          }

          return;
        }

        final existing = widget.existingStaff ?? _loadedStaff;
        final staffId = widget.staffId ?? existing?.id ?? 0;
        final effectiveDepartmentId =
            matchedDepartmentId ?? existing?.departmentId;

        final updatedStaff = StaffModel(
          id: staffId,
          serverId: existing?.serverId ?? (staffId > 0 ? staffId : null),
          departmentId: effectiveDepartmentId,
          uuid: existing?.uuid ?? 'staff-${now.microsecondsSinceEpoch}',
          name: _nameController.text.trim(),
          role: roleString,
          regNo: _regNoController.text.trim(),
          department: _department,
          phone: _phoneController.text.trim(),
          email: email,
          feePaise: fee,
          status: _status,
          qualification: qual,
          updatedAt: now.toIso8601String(),
        );

        final apiBody = {
          'name': updatedStaff.name,
          'gender': (existing?.gender.isNotEmpty == true &&
                  const {'M', 'F', 'Other'}.contains(existing!.gender))
              ? existing.gender
              : 'Other',
          'phone': updatedStaff.phone,
          'email': enteredEmail.isEmpty ? null : enteredEmail,
          'address': existing?.address ?? '',
          'role': toApiRole(_effectiveRole),
          'departmentId': effectiveDepartmentId,
          'qualification': qual,
          'regNo': _regNoController.text.trim(),
          'specialisation': _department,
          'consultationFeePaise': fee,
          'followupFeePaise': 0,
          'followupDays': 7,
          'maxSlotsPerDay': 30,
          'active': _status == 'Active',
          'uuid': updatedStaff.uuid,
        };

        var savedOfflineQueued = false;
        final remoteId = existing?.effectiveServerId ?? staffId;
        if (remoteEnabled && remoteId > 0) {
          try {
            final remoteUpdated = await ref
                .read(hmsRemoteRepositoryProvider)
                .updateStaff(remoteId, apiBody);
            await db.hmsDao
                .upsertRemoteStaff(remoteUpdated, hospitalKey: hospitalKey);
          } on BackendConnectionException {
            savedOfflineQueued = true;
            await db.hmsDao.updateStaff(
              updatedStaff,
              hospitalKey: hospitalKey,
              enqueueSync: true,
              syncPayload: apiBody,
            );
          }
        } else {
          await db.hmsDao.updateStaff(
            updatedStaff,
            hospitalKey: hospitalKey,
          );
        }

        if (!guard.isStillActive(
          ref.read(activeHospitalKeyProvider),
        )) {
          return;
        }

        ref.invalidate(staffListProvider);
        ref.invalidate(ipdDoctorMembershipsProvider);
        ref.invalidate(dashboardStatsProvider);

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedOfflineQueued
                  ? '${_isDoctorProfile ? 'Doctor' : 'Staff'} '
                      'profile for ${updatedStaff.name} updated locally (sync queued).'
                  : '${_isDoctorProfile ? 'Doctor' : 'Staff'} '
                      'profile for ${updatedStaff.name} updated successfully.',
            ),
            backgroundColor: savedOfflineQueued
                ? Colors.orange.shade800
                : Colors.teal.shade700,
          ),
        );
      } else {
        final staff = StaffModel(
          id: 0,
          departmentId: matchedDepartmentId,
          uuid: const Uuid().v4(),
          name: _nameController.text.trim(),
          role: roleString,
          regNo: _regNoController.text.trim(),
          department: _department,
          phone: _phoneController.text.trim(),
          email: email,
          feePaise: fee,
          status: _status,
          qualification: qual,
          createdAt: now.toIso8601String(),
        );

        var savedOfflineQueued = false;
        if (remoteEnabled && _isDoctorRegistration) {
          final username = _usernameController.text.trim().toLowerCase();

          final password = _passwordController.text;

          if (username.isEmpty || username.length > 64) {
            throw const BackendApiException(
              'Enter a login username of at most 64 characters.',
            );
          }

          if (password.length < 8 || password.length > 72) {
            throw const BackendApiException(
              'Doctor login password must contain 8 to 72 characters.',
            );
          }

          final createdDoctor =
              await ref.read(hmsRemoteRepositoryProvider).provisionDoctor({
            'username': username,
            'password': password,
            'fullName': staff.name,
            'phone': staff.phone,
            'email': enteredEmail.isEmpty ? null : enteredEmail,
            'qualification': qual.isEmpty ? 'Not specified' : qual,
            'registrationReference': _regNoController.text.trim(),
            'specialization': _department,
            'uuid': staff.uuid,
            'consultationFeePaise': fee,
          });
          await db.hmsDao
              .upsertRemoteStaff(createdDoctor, hospitalKey: hospitalKey);
        } else if (remoteEnabled) {
          final apiRole = toApiRole(_role);
          final staffBody = {
            'name': staff.name,
            'gender': 'Other',
            'phone': staff.phone,
            'email': enteredEmail.isEmpty ? null : enteredEmail,
            'address': '',
            'role': apiRole,
            'departmentId': matchedDepartmentId,
            'qualification': qual,
            'regNo': _regNoController.text.trim(),
            'specialisation': _department,
            'consultationFeePaise': fee,
            'followupFeePaise': 0,
            'followupDays': 7,
            'maxSlotsPerDay': 30,
            'active': _status == 'Active',
            'uuid': staff.uuid,
          };

          try {
            final createdStaff = await ref
                .read(hmsRemoteRepositoryProvider)
                .createStaff(staffBody);
            await db.hmsDao
                .upsertRemoteStaff(createdStaff, hospitalKey: hospitalKey);
          } on BackendConnectionException {
            savedOfflineQueued = true;
            await db.hmsDao.insertStaff(
              staff,
              hospitalKey: hospitalKey,
              enqueueSync: true,
              syncPayload: staffBody,
            );
          }
        } else {
          await db.hmsDao.insertStaff(
            staff,
            hospitalKey: hospitalKey,
          );
        }

        if (!guard.isStillActive(
          ref.read(activeHospitalKeyProvider),
        )) {
          return;
        }

        ref.invalidate(staffListProvider);
        ref.invalidate(ipdDoctorMembershipsProvider);
        ref.invalidate(dashboardStatsProvider);

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedOfflineQueued
                  ? '${_isDoctorProfile ? 'Doctor' : 'Staff'} '
                      'profile for ${staff.name} saved locally (sync queued).'
                  : '${_isDoctorProfile ? 'Doctor' : 'Staff'} '
                      'profile for ${staff.name} saved successfully.',
            ),
            backgroundColor: savedOfflineQueued
                ? Colors.orange.shade800
                : Colors.green.shade700,
          ),
        );
      }

      if (mounted) {
        context.go(AppRoutes.staff);
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Error saving '
            '${_isDoctorRegistration ? 'doctor' : 'staff'} profile: $e',
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final remoteDepartments = ref.watch(staffDepartmentsProvider).valueOrNull ??
        const <Map<String, dynamic>>[];
    final departmentOptions = <String>{
      ...remoteDepartments
          .map((d) => d['name']?.toString().trim() ?? '')
          .where((d) => d.isNotEmpty),
      ..._departments,
      if (_department.trim().isNotEmpty) _department.trim(),
    }.toList();
    final activeHospitalKey = ref.watch(activeHospitalKeyProvider);
    final isRemoteHospital =
        (ref.watch(sessionProvider).user?.isHospitalScopedRemote ?? false) &&
            activeHospitalKey != null &&
            !activeHospitalKey.startsWith('local_id:');

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: Text(_formTitle),
        ),
        body: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(_formTitle),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(AppRoutes.staff),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),
            child: Card(
              elevation: 1,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: colorScheme.primaryContainer,
                            child: Icon(
                              _isEditing
                                  ? Icons.manage_accounts
                                  : Icons.person_add,
                              color: colorScheme.onPrimaryContainer,
                            ),
                          ),
                          const Gap(12),
                          Text(
                            _isEditing
                                ? 'Edit ${_isDoctorProfile ? 'Doctor' : 'Staff'} Profile'
                                : _isDoctorProfile
                                    ? 'Doctor Registration'
                                    : 'New Staff Profile',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                        ],
                      ),
                      const Gap(24),
                      TextFormField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: 'Full Name with Title *',
                          hintText: 'e.g. Dr. Rajesh Kulkarni',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? 'Required' : null,
                      ),
                      const Gap(16),
                      Row(
                        children: [
                          if (_isDoctorProfile)
                            const Expanded(
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  labelText: 'Hospital Role',
                                  prefixIcon: Icon(
                                    Icons.medical_services_outlined,
                                  ),
                                ),
                                child: Text('Doctor'),
                              ),
                            )
                          else
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _roles.contains(_role)
                                    ? _role
                                    : _roles.first,
                                decoration: const InputDecoration(
                                  labelText: 'Hospital Role *',
                                  prefixIcon: Icon(
                                    Icons.badge_outlined,
                                  ),
                                ),
                                items: _roles
                                    .map(
                                      (r) => DropdownMenuItem(
                                        value: r,
                                        child: Text(
                                          r,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _role = v);
                                  }
                                },
                              ),
                            ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue:
                                  departmentOptions.contains(_department)
                                      ? _department
                                      : departmentOptions.first,
                              decoration: const InputDecoration(
                                labelText: 'Specialization / Department *',
                                prefixIcon: Icon(
                                  Icons.apartment_outlined,
                                ),
                              ),
                              items: departmentOptions
                                  .map(
                                    (d) => DropdownMenuItem(
                                      value: d,
                                      child: Text(
                                        d,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _department = v);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const Gap(16),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _regNoController,
                              decoration: InputDecoration(
                                labelText:
                                    '$_registrationLabel${_requiresRegistrationNumber ? ' *' : ''}',
                                hintText: _requiresRegistrationNumber
                                    ? 'Enter the professional registration number'
                                    : 'Optional',
                                prefixIcon: const Icon(
                                  Icons.verified_outlined,
                                ),
                              ),
                              validator: (value) {
                                if (_requiresRegistrationNumber &&
                                    (value == null || value.trim().isEmpty)) {
                                  return '$_registrationLabel is required';
                                }

                                return null;
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: TextFormField(
                              controller: _qualificationController,
                              decoration: const InputDecoration(
                                labelText: 'Degree / Qualification',
                                hintText: 'e.g. MBBS, MD (Cardiology)',
                                prefixIcon: Icon(
                                  Icons.school_outlined,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Gap(16),
                      TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'Email Address',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                        validator: (value) {
                          final email = value?.trim() ?? '';

                          if (email.isNotEmpty &&
                              !RegExp(
                                r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                              ).hasMatch(email)) {
                            return 'Enter a valid email address';
                          }

                          return null;
                        },
                      ),
                      if (_isDoctorRegistration && isRemoteHospital) ...[
                        const Gap(16),
                        TextFormField(
                          controller: _usernameController,
                          decoration: const InputDecoration(
                            labelText: 'Doctor Login Username *',
                            prefixIcon: Icon(
                              Icons.account_circle_outlined,
                            ),
                          ),
                          validator: (value) {
                            final currentKey =
                                ref.read(activeHospitalKeyProvider);
                            final remoteActive = (ref
                                        .read(sessionProvider)
                                        .user
                                        ?.isHospitalScopedRemote ??
                                    false) &&
                                currentKey != null &&
                                !currentKey.startsWith('local_id:');
                            if (_isDoctorRegistration &&
                                remoteActive &&
                                (value == null ||
                                    value.trim().isEmpty ||
                                    value.trim().length > 64 ||
                                    value.trim().contains(
                                          RegExp(r'\s'),
                                        ))) {
                              return 'Enter a username (maximum 64 characters, no spaces)';
                            }

                            return null;
                          },
                        ),
                        const Gap(16),
                        TextFormField(
                          controller: _passwordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Initial Login Password *',
                            helperText:
                                'At least 8 characters. Share securely with the doctor.',
                            prefixIcon: Icon(Icons.lock_outline),
                          ),
                          validator: (value) {
                            final currentKey =
                                ref.read(activeHospitalKeyProvider);
                            final remoteActive = (ref
                                        .read(sessionProvider)
                                        .user
                                        ?.isHospitalScopedRemote ??
                                    false) &&
                                currentKey != null &&
                                !currentKey.startsWith('local_id:');
                            if (_isDoctorRegistration &&
                                remoteActive &&
                                (value == null ||
                                    value.length < 8 ||
                                    value.length > 72)) {
                              return 'Password must contain 8 to 72 characters';
                            }

                            return null;
                          },
                        ),
                      ],
                      const Gap(16),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _phoneController,
                              keyboardType: TextInputType.phone,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(10),
                              ],
                              maxLength: 10,
                              decoration: const InputDecoration(
                                labelText: 'Mobile Phone *',
                                hintText: '10-digit mobile number',
                                prefixIcon: Icon(
                                  Icons.phone_outlined,
                                ),
                              ),
                              validator: (value) => value == null ||
                                      !RegExp(r'^[0-9]{10}$')
                                          .hasMatch(value.trim())
                                  ? 'Enter exactly 10 digits'
                                  : null,
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: TextFormField(
                              controller: _feeController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'OPD Consultation Fee (₹)',
                                prefixIcon: Icon(
                                  Icons.currency_rupee,
                                ),
                              ),
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _statuses.contains(_status)
                                  ? _status
                                  : _statuses.first,
                              decoration: const InputDecoration(
                                labelText: 'Employment Status *',
                                prefixIcon: Icon(
                                  Icons.toggle_on_outlined,
                                ),
                              ),
                              items: _statuses
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s,
                                      child: Text(s),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _status = v);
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
                            onPressed: () => context.go(AppRoutes.staff),
                            child: const Text('Cancel'),
                          ),
                          const Gap(12),
                          FilledButton.icon(
                            onPressed: _isSaving ? null : _save,
                            icon: Icon(
                              _isEditing ? Icons.save : Icons.check,
                              size: 18,
                            ),
                            label: Text(
                              _isSaving
                                  ? 'Saving…'
                                  : _isEditing
                                      ? 'Update ${_isDoctorProfile ? 'Doctor' : 'Staff'} Profile'
                                      : 'Register ${_isDoctorProfile ? 'Doctor' : 'Staff Member'}',
                            ),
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
