import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/auth/presentation/screens/super_admin_under_development_screen.dart';

enum AuthTab { signIn, createHospital }

enum _AuthFlowStep {
  getStarted,
  createHospitalDetails,
  hospitalCreated,
  createSuperAdmin,
  chooseLoginType,
  developerAccessVerify,
  superAdminLogin,
  normalHospitalSelect,
  normalUserLogin,
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({
    super.key,
    this.initialTab = AuthTab.signIn,
  });

  final AuthTab initialTab;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  late _AuthFlowStep _step;

  // ── Sign In / Hospital Selection State ────────────────────────────────────
  final _signInFormKey = GlobalKey<FormState>();
  final _loginHospitalIdController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocusNode = FocusNode();
  bool _obscurePassword = true;
  final _devAccessFormKey = GlobalKey<FormState>();
  final _devUsernameController = TextEditingController();
  final _devPinController = TextEditingController();
  bool _obscureDevPin = true;
  bool _developerAccessVerified = false;
  HospitalModel? _selectedOfflineHospital;
  String? _selectedOnlineHospitalId;
  String? _selectedOnlineHospitalLabel;
  List<Map<String, String>> _onlineHospitals = const [];
  bool _loadingOnlineHospitals = false;
  bool _isLookingUpHospital = false;
  String? _progressStage;

  // ── Step 1B: Create Hospital Form ─────────────────────────────────────────
  final _createHospitalFormKey = GlobalKey<FormState>();
  final _orgNameController = TextEditingController();
  final _hospNameController = TextEditingController();
  final _hospCodeController = TextEditingController();
  final _hospAddressController = TextEditingController();
  final _hospPhoneController = TextEditingController();
  final _hospEmailController = TextEditingController();
  final _hospTaxIdController = TextEditingController();
  bool _createNewOrganization = true;
  List<Map<String, dynamic>> _organizations = const [];
  String? _selectedOrganizationId;
  bool _loadingOrganizations = false;
  String? _organizationsError;
  String _hospType = 'Multispeciality Hospital';
  String _hospTimeZone = 'Asia/Kolkata';

  static const List<String> _hospitalTimeZones = [
    'UTC',
    'Asia/Kolkata',
    'Asia/Dubai',
    'Asia/Singapore',
    'Asia/Kathmandu',
    'Asia/Dhaka',
    'Asia/Karachi',
    'Asia/Tokyo',
    'Asia/Seoul',
    'Asia/Shanghai',
    'Asia/Hong_Kong',
    'Asia/Bangkok',
    'Asia/Jakarta',
    'Asia/Riyadh',
    'Asia/Jerusalem',
    'Asia/Colombo',
    'Europe/London',
    'Europe/Dublin',
    'Europe/Paris',
    'Europe/Berlin',
    'Europe/Rome',
    'Europe/Madrid',
    'Europe/Amsterdam',
    'Europe/Zurich',
    'Europe/Athens',
    'Europe/Moscow',
    'Europe/Istanbul',
    'Africa/Cairo',
    'Africa/Johannesburg',
    'Africa/Nairobi',
    'America/New_York',
    'America/Chicago',
    'America/Denver',
    'America/Los_Angeles',
    'America/Phoenix',
    'America/Toronto',
    'America/Vancouver',
    'America/Mexico_City',
    'America/Sao_Paulo',
    'America/Argentina/Buenos_Aires',
    'America/Bogota',
    'Pacific/Auckland',
    'Pacific/Fiji',
    'Australia/Sydney',
    'Australia/Melbourne',
    'Australia/Perth',
  ];

  // ── Step 2: Backend-Generated Hospital Result ─────────────────────────────
  String? _createdHospitalId;
  String? _createdHospitalName;
  String? _createdHospitalStatus;
  String? _createdHospitalTimeZone;
  String? _createdOrganizationId;
  String? _createdOrganizationName;
  String? _createdRegistrationId;
  String? _createdSubmittedAt;
  String? _setupToken;
  bool _copiedHospitalId = false;
  // Offline registration is an explicit local-first path. The existing online
  // registration path remains unchanged whenever the backend is reachable.
  bool _isOfflineRegistration = false;

  // ── Step 2B: Create Initial Super Admin Form ──────────────────────────────
  final _createAdminFormKey = GlobalKey<FormState>();
  final _adminFullNameController = TextEditingController();
  final _adminUsernameController = TextEditingController();
  final _adminPasswordController = TextEditingController();
  final _adminConfirmPasswordController = TextEditingController();
  bool _adminObscurePassword = true;
  bool _adminObscureConfirm = true;
  final Map<String, TextEditingController> _roleUsernameControllers = {
    'HOSPITAL_ADMIN': TextEditingController(),
    'DOCTOR': TextEditingController(),
    'NURSE': TextEditingController(),
    'STAFF': TextEditingController(),
  };
  final Map<String, TextEditingController> _rolePasswordControllers = {
    'HOSPITAL_ADMIN': TextEditingController(),
    'DOCTOR': TextEditingController(),
    'NURSE': TextEditingController(),
    'STAFF': TextEditingController(),
  };
  final Map<String, bool> _rolePasswordVisible = {
    'HOSPITAL_ADMIN': false,
    'DOCTOR': false,
    'NURSE': false,
    'STAFF': false,
  };

  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _step = widget.initialTab == AuthTab.createHospital
        ? _AuthFlowStep.createHospitalDetails
        : _AuthFlowStep.getStarted;
    if (_step == _AuthFlowStep.createHospitalDetails) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadOrganizations();
      });
    }
  }

  @override
  void dispose() {
    _loginHospitalIdController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    _devUsernameController.dispose();
    _devPinController.dispose();

    _orgNameController.dispose();
    _hospNameController.dispose();
    _hospCodeController.dispose();
    _hospAddressController.dispose();
    _hospPhoneController.dispose();
    _hospEmailController.dispose();
    _hospTaxIdController.dispose();

    _adminFullNameController.dispose();
    _adminUsernameController.dispose();
    _adminPasswordController.dispose();
    _adminConfirmPasswordController.dispose();
    for (final controller in _roleUsernameControllers.values) {
      controller.dispose();
    }
    for (final controller in _rolePasswordControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  // ── Load Existing Organizations ───────────────────────────────────────────
  Future<void> _loadOrganizations() async {
    final api = ref.read(backendApiClientProvider);
    if (!api.isConfigured) {
      if (mounted) {
        setState(() {
          _organizations = const [];
          _organizationsError = 'Backend URL is not configured.';
        });
      }
      return;
    }
    setState(() {
      _loadingOrganizations = true;
      _organizationsError = null;
    });
    try {
      final list = await api.organizations();
      if (!mounted) return;
      final validIds = list
          .map((o) => o['organizationId']?.toString())
          .whereType<String>()
          .toSet();
      setState(() {
        _organizations = list;
        if (_selectedOrganizationId != null &&
            !validIds.contains(_selectedOrganizationId)) {
          _selectedOrganizationId = null;
        }
        _loadingOrganizations = false;
      });
    } on BackendConnectionException {
      if (!mounted) return;
      setState(() {
        _loadingOrganizations = false;
        _organizationsError =
            'Backend unavailable. Organizations cannot be loaded right now.';
      });
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingOrganizations = false;
        _organizationsError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingOrganizations = false;
        _organizationsError = 'Failed to load organizations.';
      });
    }
  }

  // ── Load Approved Online Hospitals ────────────────────────────────────────
  Future<void> _loadOnlineHospitals() async {
    final api = ref.read(backendApiClientProvider);
    if (!api.isConfigured) return;
    setState(() => _loadingOnlineHospitals = true);
    try {
      final res = await api.get('/api/v1/hospitals');
      if (res is List && mounted) {
        setState(() {
          _onlineHospitals = res
              .whereType<Map>()
              .map((m) => {
                    'hospitalId': m['hospitalId']?.toString() ?? '',
                    'name': m['name']?.toString() ?? 'Hospital',
                    'type': m['type']?.toString() ?? '',
                  })
              .where((m) => m['hospitalId']!.isNotEmpty)
              .toList();
        });
      }
    } catch (_) {
      // Optional list; manual 12-digit Hospital ID lookup remains available.
    } finally {
      if (mounted) setState(() => _loadingOnlineHospitals = false);
    }
  }

  // ── Verify 12-Digit Hospital ID & Continue to Normal User Login ───────────
  Future<void> _continueFromHospitalSelection() async {
    final backendApi = ref.read(backendApiClientProvider);
    final typedId = _loginHospitalIdController.text.trim();
    final candidateId =
        typedId.isNotEmpty ? typedId : (_selectedOnlineHospitalId ?? '');

    if (!RegExp(r'^\d{12}$').hasMatch(candidateId)) {
      _showErrorSnackBar(
        'Enter or select a valid 12-digit Hospital ID to continue.',
      );
      return;
    }

    if (candidateId.isNotEmpty && backendApi.isConfigured) {
      setState(() => _isLookingUpHospital = true);
      final reachable = await backendApi.isBackendReachable(
        timeout: const Duration(seconds: 2),
        forceProbe: true,
      );
      if (!mounted) return;
      if (!reachable) {
        setState(() => _isLookingUpHospital = false);
      } else {
        try {
          final result = await backendApi.lookupHospital(candidateId);
          if (!mounted) return;
          final name = result['name']?.toString() ??
              result['hospitalName']?.toString() ??
              'Hospital';
          final type = result['type']?.toString() ?? '';
          setState(() {
            _selectedOnlineHospitalId = candidateId;
            _loginHospitalIdController.text = candidateId;
            _selectedOnlineHospitalLabel =
                type.isNotEmpty ? '$name ($type)' : name;
            _isLookingUpHospital = false;
            _step = _AuthFlowStep.normalUserLogin;
          });
          return;
        } on BackendConnectionException {
          if (!mounted) return;
          setState(() => _isLookingUpHospital = false);
        } on BackendApiException catch (e) {
          if (!mounted) return;
          setState(() => _isLookingUpHospital = false);
          _showErrorSnackBar(e.message);
          return;
        }
      }
    }

    setState(() {
      if (candidateId.isNotEmpty) {
        _selectedOnlineHospitalId = candidateId;
        _loginHospitalIdController.text = candidateId;
        _selectedOnlineHospitalLabel ??= _selectedOfflineHospital?.name;
      } else if (_selectedOfflineHospital != null) {
        _selectedOnlineHospitalLabel = _selectedOfflineHospital!.name;
      }
      _step = _AuthFlowStep.normalUserLogin;
    });
  }

  // ── Sign In Submission ────────────────────────────────────────────────────
  Future<void> _submitSignIn({required bool isSuperAdmin}) async {
    if (_isSubmitting) return;
    if (!(_signInFormKey.currentState?.validate() ?? false)) return;

    final hospitalIdText = _loginHospitalIdController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    setState(() {
      _isSubmitting = true;
      _progressStage = 'Signing in...';
    });

    final backendApi = ref.read(backendApiClientProvider);
    if (backendApi.isConfigured) {
      // Fast 2s reachability probe prevents waiting for a 15s request timeout
      // when Spring Boot is stopped or unreachable.
      await backendApi.isBackendReachable(
        timeout: const Duration(seconds: 2),
        forceProbe: true,
      );
      if (!mounted) return;
      setState(() => _progressStage = 'Validating credentials...');
    } else {
      setState(() => _progressStage = 'Validating credentials...');
    }

    var fallbackHospital = _selectedOfflineHospital;
    if (fallbackHospital == null) {
      try {
        final hospitals =
            await ref.read(appDatabaseProvider).hmsDao.getAllHospitals();
        if (hospitals.length == 1) {
          fallbackHospital = hospitals.single;
        }
      } catch (_) {}
    }

    final error = await ref.read(sessionProvider.notifier).loginWithHospitalId(
          hospitalId: isSuperAdmin
              ? null
              : (hospitalIdText.isEmpty ? null : hospitalIdText),
          username: username,
          password: password,
          loginType: isSuperAdmin ? 'SUPER_ADMIN' : 'USER',
          offlineHospitalId: fallbackHospital?.id,
          offlineHospitalName: fallbackHospital?.name,
        );

    if (!mounted) return;

    if (error != null) {
      setState(() {
        _isSubmitting = false;
        _progressStage = null;
      });
      _showErrorSnackBar(error);
      return;
    }

    setState(() => _progressStage = 'Initializing hospital session...');
    final sessionUser = ref.read(sessionProvider).user;
    final normalizedRole = (sessionUser?.backendRole ?? sessionUser?.role ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(' ', '_');
    if (normalizedRole == 'SUPER_ADMIN' &&
        (sessionUser == null ||
            !sessionUser.isRemote ||
            sessionUser.hospitalId == null)) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _progressStage = null;
        });
        context.go(AppRoutes.superAdminUnderDevelopment);
      }
      return;
    }
    if (sessionUser != null &&
        !sessionUser.isRemote &&
        fallbackHospital != null) {
      await ref
          .read(activeHospitalProvider.notifier)
          .switchHospital(fallbackHospital);
    }
    if (mounted) {
      setState(() {
        _isSubmitting = false;
        _progressStage = null;
      });
      context.go(AppRoutes.dashboard);
    }
  }

  // ── Step 1B: Advance to Admin & Role Accounts (BUG-009: NO persistence yet) ─
  Future<void> _submitHospitalRegistration() async {
    if (_isSubmitting) return;
    if (!(_createHospitalFormKey.currentState?.validate() ?? false)) return;

    // Keep all organization and hospital details in memory only until the
    // complete registration form (including Hospital Super Admin and all 4
    // branch role accounts) is submitted and validated by the backend.
    setState(() {
      _isOfflineRegistration = false;
      _createdHospitalId = null;
      _createdHospitalName = _hospNameController.text.trim();
      _createdHospitalStatus = null;
      _createdHospitalTimeZone = _hospTimeZone;
      _createdOrganizationId =
          _createNewOrganization ? null : _selectedOrganizationId;
      _createdOrganizationName =
          _createNewOrganization ? _orgNameController.text.trim() : null;
      _setupToken = null;
      _copiedHospitalId = false;
      _step = _AuthFlowStep.createSuperAdmin;
    });
  }

  /// Starts a clearly marked local registration when the backend is unavailable.
  /// No remote IDs/tokens are fabricated; the displayed 12-digit value is a
  /// temporary local reference and is not the canonical server Hospital ID.
  Future<void> _startOfflineHospitalRegistration() async {
    if (!mounted) return;
    final localReference =
        (DateTime.now().microsecondsSinceEpoch % 1000000000000)
            .toString()
            .padLeft(12, '0');
    setState(() {
      _isOfflineRegistration = true;
      _createdHospitalId = localReference;
      _createdHospitalName = _hospNameController.text.trim();
      _createdHospitalStatus = 'PENDING_SYNC (LOCAL ONLY)';
      _createdHospitalTimeZone = _hospTimeZone;
      _createdOrganizationId =
          _createNewOrganization ? null : _selectedOrganizationId;
      _createdOrganizationName = _createNewOrganization
          ? _orgNameController.text.trim()
          : _organizations
              .cast<Map<String, dynamic>?>()
              .firstWhere(
                (o) =>
                    o?['organizationId']?.toString() == _selectedOrganizationId,
                orElse: () => null,
              )?['organizationName']
              ?.toString();
      _setupToken = null;
      _copiedHospitalId = false;
      _isSubmitting = false;
      _step = _AuthFlowStep.hospitalCreated;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Backend unavailable. Continue setup offline; this is a temporary local Hospital ID.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _copyCreatedHospitalId() async {
    final id = _createdHospitalId;
    if (id == null || id.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: id));
    if (!mounted) return;
    setState(() => _copiedHospitalId = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Hospital ID copied to clipboard.'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 3),
      ),
    );
  }

  // ── Step 2B: Create Initial Super Admin ───────────────────────────────────
  Future<void> _submitCreateInitialSuperAdmin() async {
    if (_isSubmitting) return;
    if (!(_createAdminFormKey.currentState?.validate() ?? false)) return;
    final hospitalId = _createdHospitalId;
    final setupToken = _setupToken;

    setState(() {
      _isSubmitting = true;
      _progressStage = _isOfflineRegistration
          ? 'Creating Hospital Super Admin & local role accounts...'
          : 'Creating Hospital Super Admin & hospital role accounts...';
    });
    final backendApi = ref.read(backendApiClientProvider);
    final adminUsername = _adminUsernameController.text.trim();
    final adminPassword = _adminPasswordController.text;
    final adminFullName = _adminFullNameController.text.trim();

    if (!_isOfflineRegistration &&
        backendApi.isConfigured &&
        await backendApi.isBackendReachable(
          timeout: const Duration(seconds: 2),
          forceProbe: true,
        )) {
      if (!mounted) return;
      setState(() {
        _progressStage =
            'Validating & creating hospital, organization and role accounts...';
      });
      try {
        final roleAccounts = [
          for (final role in const [
            'HOSPITAL_ADMIN',
            'DOCTOR',
            'NURSE',
            'STAFF'
          ])
            {
              'role': role,
              'username': _roleUsernameControllers[role]!.text.trim(),
              'password': _rolePasswordControllers[role]!.text,
            },
        ];
        final response = await backendApi.registerHospitalComplete(
          name: _hospNameController.text.trim(),
          code: _hospCodeController.text.trim().toUpperCase(),
          type: _hospType,
          address: _hospAddressController.text.trim(),
          phone: _hospPhoneController.text.trim(),
          email: _hospEmailController.text.trim(),
          taxId: _hospTaxIdController.text.trim(),
          timeZone: _hospTimeZone,
          organizationId:
              _createNewOrganization ? null : _selectedOrganizationId,
          organizationName:
              _createNewOrganization ? _orgNameController.text.trim() : null,
          adminUsername: adminUsername,
          adminPassword: adminPassword,
          adminFullName: adminFullName,
          roleAccounts: roleAccounts,
        );

        final generatedHospitalId =
            response['hospitalId']?.toString().trim() ?? '';
        if (!RegExp(r'^\d{12}$').hasMatch(generatedHospitalId)) {
          throw const BackendApiException(
            'Server returned an incomplete hospital registration response.',
          );
        }

        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          _progressStage = null;
          _isOfflineRegistration = false;
          _createdHospitalId = generatedHospitalId;
          _createdHospitalName = response['hospitalName']?.toString() ??
              _hospNameController.text.trim();
          _createdHospitalStatus = response['status']?.toString() ?? 'PENDING';
          _createdHospitalTimeZone =
              response['timeZone']?.toString() ?? _hospTimeZone;
          _createdOrganizationId = response['organizationId']?.toString();
          _createdOrganizationName = response['organizationName']?.toString();
          _createdRegistrationId = response['registrationId']?.toString();
          _createdSubmittedAt = response['submittedAt']?.toString();
          _loginHospitalIdController.text = generatedHospitalId;
          _selectedOnlineHospitalLabel = _createdHospitalName;
          _usernameController.text = adminUsername;
          _passwordController.clear();
          _setupToken = null;
          _copiedHospitalId = false;
          _step = _AuthFlowStep.hospitalCreated;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Hospital registration submitted and awaiting Platform Super Admin approval.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } on BackendConnectionException {
        if (!mounted) return;
        setState(() => _isSubmitting = false);
        _showErrorSnackBar(
          'Unable to reach the CareSync server. No permanent hospital records were created.',
        );
      } on BackendApiException catch (e) {
        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          _progressStage = null;
        });
        if (e.errorCode == 'ORGANIZATION_ALREADY_EXISTS') {
          _showErrorSnackBar(
            'An organization with this name is already registered. Please select the existing organization.',
          );
          setState(() {
            _createNewOrganization = false;
            _step = _AuthFlowStep.createHospitalDetails;
          });
          _loadOrganizations();
        } else if (e.errorCode == 'HOSPITAL_ALREADY_EXISTS') {
          _showErrorSnackBar(
            'This hospital is already registered with CareSync. Please verify the existing hospital details or contact your organization administrator.',
          );
        } else {
          _showErrorSnackBar(e.message);
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          _progressStage = null;
        });
        _showErrorSnackBar('Registration failed: $e');
      }
      return;
    }

    if (!_isOfflineRegistration) {
      // Backend is unconfigured or unreachable — save locally as PENDING_SYNC.
      final localReference =
          (DateTime.now().microsecondsSinceEpoch % 1000000000000)
              .toString()
              .padLeft(12, '0');
      setState(() {
        _isOfflineRegistration = true;
        _createdHospitalId = localReference;
        _createdHospitalName = _hospNameController.text.trim();
        _createdHospitalStatus = 'PENDING_SYNC (LOCAL ONLY)';
        _createdHospitalTimeZone = _hospTimeZone;
      });
    }

    if (_isOfflineRegistration) {
      try {
        final db = ref.read(appDatabaseProvider);
        final now = DateTime.now().toIso8601String();
        final hospital = HospitalModel(
          uuid: 'offline-hospital-${DateTime.now().microsecondsSinceEpoch}',
          name: _hospNameController.text.trim(),
          code: _hospCodeController.text.trim().toUpperCase(),
          type: _hospType,
          address: _hospAddressController.text.trim(),
          phone: _hospPhoneController.text.trim(),
          email: _hospEmailController.text.trim(),
          taxId: _hospTaxIdController.text.trim(),
          status: 'PENDING_SYNC',
          createdAt: now,
        );
        final localId = await db.hmsDao.createHospitalWithDefaultStaff(
          hospital: hospital,
          superAdminUsername: adminUsername,
          superAdminFullName: adminFullName,
          superAdminEmail: _hospEmailController.text.trim(),
          superAdminPassword: adminPassword,
          adminUsername:
              _roleUsernameControllers['HOSPITAL_ADMIN']!.text.trim(),
          adminPassword: _rolePasswordControllers['HOSPITAL_ADMIN']!.text,
          doctorUsername: _roleUsernameControllers['DOCTOR']!.text.trim(),
          doctorPassword: _rolePasswordControllers['DOCTOR']!.text,
          nurseUsername: _roleUsernameControllers['NURSE']!.text.trim(),
          nursePassword: _rolePasswordControllers['NURSE']!.text,
          staffUsername: _roleUsernameControllers['STAFF']!.text.trim(),
          staffPassword: _rolePasswordControllers['STAFF']!.text,
        );
        final localKey = 'local_id:$localId';
        await db.settingsDao.upsertHospitalSetting(
          'hospital_time_zone',
          _hospTimeZone,
          hospitalKey: localKey,
        );
        if (mounted) {
          setState(() => _progressStage = 'Finalizing provisioning...');
        }
        // Persist non-sensitive provisioning metadata only — NEVER store
        // plaintext passwords in settings or sync queues.
        await db.settingsDao.upsertHospitalSetting(
          'hospital_sync_status',
          'PENDING_SYNC',
          hospitalKey: localKey,
        );
        if (hospitalId != null && hospitalId.isNotEmpty) {
          await db.settingsDao.upsertHospitalSetting(
            'hospital_temp_reference',
            hospitalId,
            hospitalKey: localKey,
          );
        }
        await db.settingsDao.upsertHospitalSetting(
          'hospital_provisioning_metadata',
          jsonEncode({
            'localHospitalId': localId,
            'localHospitalUuid': hospital.uuid,
            'tempReference': hospitalId,
            if (_createdOrganizationId != null)
              'organizationId': _createdOrganizationId,
            if (_createdOrganizationName != null &&
                _createdOrganizationName!.isNotEmpty)
              'organizationName': _createdOrganizationName,
            'name': hospital.name,
            'code': hospital.code,
            'type': hospital.type,
            'address': hospital.address,
            'phone': hospital.phone,
            'email': hospital.email,
            'taxId': hospital.taxId,
            'timeZone': _hospTimeZone,
            'status': 'PENDING_SYNC',
            'roleUsernames': {
              'HOSPITAL_SUPER_ADMIN': adminUsername,
              'HOSPITAL_ADMIN':
                  _roleUsernameControllers['HOSPITAL_ADMIN']!.text.trim(),
              'DOCTOR': _roleUsernameControllers['DOCTOR']!.text.trim(),
              'NURSE': _roleUsernameControllers['NURSE']!.text.trim(),
              'STAFF': _roleUsernameControllers['STAFF']!.text.trim(),
            },
            'createdAt': now,
          }),
          hospitalKey: localKey,
        );
        final savedHospital = await db.hmsDao.getHospitalById(localId);
        if (!mounted) return;
        setState(() {
          _selectedOfflineHospital = savedHospital;
          _loginHospitalIdController.clear();
          _selectedOnlineHospitalLabel = _createdHospitalName;
          _usernameController.text = adminUsername;
          _passwordController.clear();
          _isSubmitting = false;
          _progressStage = null;
          _step = _AuthFlowStep.normalUserLogin;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Hospital and role accounts saved locally. Sign in with the Hospital Super Admin credentials. Server sync is pending.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() => _isSubmitting = false);
        _showErrorSnackBar('Offline hospital setup failed: $e');
      }
      return;
    }

    if (hospitalId == null || setupToken == null) {
      if (mounted) setState(() => _isSubmitting = false);
      _showErrorSnackBar('Missing hospital registration context.');
      return;
    }

    try {
      final roleAccounts = [
        for (final role in const ['HOSPITAL_ADMIN', 'DOCTOR', 'NURSE', 'STAFF'])
          {
            'role': role,
            'username': _roleUsernameControllers[role]!.text.trim(),
            'password': _rolePasswordControllers[role]!.text,
          },
      ];
      await backendApi.createInitialSuperAdmin(
        hospitalId: hospitalId,
        setupToken: setupToken,
        adminUsername: adminUsername,
        adminPassword: adminPassword,
        adminFullName: adminFullName,
        roleAccounts: roleAccounts,
      );

      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _progressStage = null;
        _loginHospitalIdController.text = hospitalId;
        _selectedOnlineHospitalLabel = _createdHospitalName;
        _usernameController.text = adminUsername;
        _passwordController.clear();
        _setupToken = null;
        _step = _AuthFlowStep.normalUserLogin;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Hospital and role accounts created. Sign in using the Hospital Super Admin credentials.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on BackendConnectionException {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showErrorSnackBar(
        'Unable to reach the CareSync server to create the Hospital Super Admin account.',
      );
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showErrorSnackBar(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showErrorSnackBar('Failed to create Hospital Super Admin: $e');
    }
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _showHelpDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.help_outline_rounded, color: Colors.blue),
            Gap(8),
            Text('CareSync Login & Hospital ID Help'),
          ],
        ),
        content: const SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '1. New Hospitals: Choose "Create Account" to register your facility and receive a unique 12-digit Hospital ID.',
                style: TextStyle(fontSize: 13),
              ),
              Gap(8),
              Text(
                '2. Sign in with your registered username or email and password. The public Hospital ID is optional and is not used for authentication.',
                style: TextStyle(fontSize: 13),
              ),
              Gap(8),
              Text(
                '3. Forgot Password or ID? Contact your Hospital Super Admin — they can view and copy your 12-digit Hospital ID from the Dashboard or Settings.',
                style: TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Widget _buildCareSyncBrand({double logoHeight = 64, bool centered = true}) {
    return Column(
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.asset(
            'assets/images/caresync_logo.png',
            height: logoHeight,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Container(
              width: logoHeight,
              height: logoHeight,
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.blue.shade200),
              ),
              child: Icon(
                Icons.local_hospital_rounded,
                size: logoHeight * 0.56,
                color: Colors.blue.shade700,
              ),
            ),
          ),
        ),
        const Gap(8),
        Text(
          'CareSync',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.blue.shade900,
            letterSpacing: -0.4,
          ),
          textAlign: centered ? TextAlign.center : TextAlign.start,
        ),
        Text(
          'Connecting Care. Simplifying Healthcare.',
          style: TextStyle(
            fontSize: 12,
            color: Colors.blueGrey.shade600,
            fontWeight: FontWeight.w500,
          ),
          textAlign: centered ? TextAlign.center : TextAlign.start,
        ),
      ],
    );
  }

  String get _stepBadgeTitle => switch (_step) {
        _AuthFlowStep.getStarted ||
        _AuthFlowStep.createHospitalDetails =>
          '1. CareSync Account Setup',
        _AuthFlowStep.hospitalCreated ||
        _AuthFlowStep.createSuperAdmin =>
          '2. Hospital Account Created',
        _AuthFlowStep.chooseLoginType => '3. Choose Login Type',
        _AuthFlowStep.developerAccessVerify =>
          '4A. Developer Access Verification',
        _AuthFlowStep.superAdminLogin => '4B. Platform Super Admin Login',
        _AuthFlowStep.normalHospitalSelect ||
        _AuthFlowStep.normalUserLogin =>
          '6. Normal Login',
      };

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hospitalsAsync = ref.watch(allHospitalsProvider);
    final hospitals = hospitalsAsync.valueOrNull ?? [];

    final maxCardWidth = (_step == _AuthFlowStep.superAdminLogin ||
            _step == _AuthFlowStep.normalHospitalSelect)
        ? 720.0
        : 540.0;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              const Color(0xFFF4F8FD),
              Colors.blue.shade50,
              Colors.white,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxCardWidth),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top Note Pill matching workflow banner
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: Colors.blue.shade200),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        children: [
                          Icon(Icons.info_rounded,
                              size: 18, color: Colors.blue.shade700),
                          const Text(
                            'NOTE: If a Hospital account already exists, you can directly go to',
                            style: TextStyle(fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                          InkWell(
                            onTap: () => setState(
                                () => _step = _AuthFlowStep.chooseLoginType),
                            child: Text(
                              'Step 3.',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Colors.blue.shade800,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Gap(14),

                    // Step Header Tab + Card
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 6),
                        decoration: const BoxDecoration(
                          color: Color(0xFF0E4A86),
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(12),
                            topRight: Radius.circular(12),
                          ),
                        ),
                        child: Text(
                          _stepBadgeTitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                    Card(
                      margin: EdgeInsets.zero,
                      elevation: 3,
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: const BorderRadius.only(
                          topRight: Radius.circular(18),
                          bottomLeft: Radius.circular(18),
                          bottomRight: Radius.circular(18),
                        ),
                        side:
                            BorderSide(color: Colors.blue.shade200, width: 1.2),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 28, vertical: 26),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildStepContent(
                                context, colorScheme, textTheme, hospitals),
                          ],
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
    );
  }

  Widget _buildStepContent(
    BuildContext context,
    ColorScheme colorScheme,
    TextTheme textTheme,
    List<HospitalModel> hospitals,
  ) {
    return switch (_step) {
      _AuthFlowStep.getStarted => _buildGetStartedView(textTheme),
      _AuthFlowStep.createHospitalDetails =>
        _buildHospitalDetailsStep(context, textTheme),
      _AuthFlowStep.hospitalCreated =>
        _buildHospitalCreatedStep(context, textTheme),
      _AuthFlowStep.createSuperAdmin =>
        _buildCreateSuperAdminStep(context, textTheme),
      _AuthFlowStep.chooseLoginType => _buildChooseLoginTypeView(textTheme),
      _AuthFlowStep.developerAccessVerify =>
        _buildDeveloperAccessVerifyView(context, textTheme),
      _AuthFlowStep.superAdminLogin => _developerAccessVerified
          ? _buildSuperAdminLoginView(context, textTheme)
          : _buildDeveloperAccessVerifyView(context, textTheme),
      _AuthFlowStep.normalHospitalSelect =>
        _buildNormalHospitalSelectView(context, textTheme, hospitals),
      _AuthFlowStep.normalUserLogin =>
        _buildNormalUserLoginView(context, textTheme),
    };
  }

  // ── 1. CareSync Account Setup ("Get Started") ─────────────────────────────
  Widget _buildGetStartedView(TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCareSyncBrand(),
        const Gap(18),
        Text(
          'Get Started',
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: Colors.blue.shade900,
          ),
          textAlign: TextAlign.center,
        ),
        const Gap(16),
        Row(
          children: [
            Expanded(
              child: _buildBigActionCard(
                icon: Icons.dialpad_rounded,
                label: 'Enter 12-Digit\nCode',
                onTap: () =>
                    setState(() => _step = _AuthFlowStep.chooseLoginType),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                'OR',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Colors.blueGrey.shade500,
                ),
              ),
            ),
            Expanded(
              child: _buildBigActionCard(
                icon: Icons.person_add_alt_1_rounded,
                label: 'Create\nAccount',
                onTap: () {
                  setState(() => _step = _AuthFlowStep.createHospitalDetails);
                  _loadOrganizations();
                },
              ),
            ),
          ],
        ),
        const Gap(14),
        Center(
          child: TextButton(
            onPressed: _showHelpDialog,
            child: const Text(
              'Need Help?',
              style: TextStyle(decoration: TextDecoration.underline),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBigActionCard({
    required IconData icon,
    required String label,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
        decoration: BoxDecoration(
          color: const Color(0xFFF9FBFF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.blue.shade200, width: 1.3),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: const Color(0xFF0E4A86)),
            ),
            const Gap(10),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Colors.blue.shade900,
              ),
            ),
            if (subtitle != null) ...[
              const Gap(4),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.blueGrey.shade600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── 1B. Create Account (Hospital Details Form) ────────────────────────────
  Widget _buildHospitalDetailsStep(BuildContext context, TextTheme textTheme) {
    return Form(
      key: _createHospitalFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back to Get Started',
                onPressed: () =>
                    setState(() => _step = _AuthFlowStep.getStarted),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(
                child: Text(
                  'Create New Hospital Account',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.blue.shade900,
                  ),
                ),
              ),
            ],
          ),
          const Gap(8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.blue.shade200),
            ),
            child: Text(
              'Register your hospital details below. The CareSync backend will generate your unique 12-digit Hospital ID.',
              style: textTheme.bodySmall?.copyWith(color: Colors.blue.shade900),
            ),
          ),
          const Gap(14),
          SegmentedButton<bool>(
            key: const Key('org_mode_selector'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment<bool>(
                value: true,
                icon: Icon(Icons.add_business_outlined, size: 18),
                label:
                    Text('New Organization', overflow: TextOverflow.ellipsis),
              ),
              ButtonSegment<bool>(
                value: false,
                icon: Icon(Icons.account_tree_outlined, size: 18),
                label: Text('Existing Organization',
                    overflow: TextOverflow.ellipsis),
              ),
            ],
            selected: {_createNewOrganization},
            onSelectionChanged: _isSubmitting
                ? null
                : (selection) {
                    final createNew = selection.first;
                    setState(() => _createNewOrganization = createNew);
                    if (!createNew &&
                        _organizations.isEmpty &&
                        !_loadingOrganizations) {
                      _loadOrganizations();
                    }
                  },
          ),
          const Gap(12),
          if (_createNewOrganization)
            TextFormField(
              key: const Key('organization_name_field'),
              controller: _orgNameController,
              decoration: const InputDecoration(
                labelText: 'Organization Name *',
                hintText: 'e.g. CarePlus Healthcare Group',
                prefixIcon: Icon(Icons.corporate_fare_rounded),
              ),
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              validator: (v) =>
                  _createNewOrganization && (v == null || v.trim().isEmpty)
                      ? 'Organization name is required'
                      : null,
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: const Key('organization_dropdown'),
                        isExpanded: true,
                        initialValue: _selectedOrganizationId,
                        decoration: InputDecoration(
                          labelText: 'Select Organization *',
                          prefixIcon: const Icon(Icons.corporate_fare_rounded),
                          helperText: _loadingOrganizations
                              ? 'Loading organizations...'
                              : (_organizations.isEmpty &&
                                      _organizationsError == null
                                  ? 'No existing organizations found.'
                                  : null),
                        ),
                        items: _organizations
                            .map((org) {
                              final id =
                                  org['organizationId']?.toString() ?? '';
                              final name =
                                  org['organizationName']?.toString() ?? id;
                              if (id.isEmpty) return null;
                              return DropdownMenuItem<String>(
                                value: id,
                                child: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            })
                            .whereType<DropdownMenuItem<String>>()
                            .toList(),
                        onChanged: (_isSubmitting || _loadingOrganizations)
                            ? null
                            : (val) =>
                                setState(() => _selectedOrganizationId = val),
                        validator: (val) => !_createNewOrganization &&
                                (val == null || val.isEmpty)
                            ? 'Select an organization'
                            : null,
                      ),
                    ),
                    const Gap(4),
                    IconButton(
                      tooltip: 'Refresh organizations',
                      onPressed: (_isSubmitting || _loadingOrganizations)
                          ? null
                          : _loadOrganizations,
                      icon: _loadingOrganizations
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                if (_organizationsError != null) ...[
                  const Gap(4),
                  Text(
                    _organizationsError!,
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          const Gap(12),
          TextFormField(
            controller: _hospNameController,
            decoration: const InputDecoration(
              labelText: 'Hospital / Facility Name *',
              hintText: 'e.g. CareSync Memorial Hospital',
              prefixIcon: Icon(Icons.local_hospital_outlined),
            ),
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            validator: (v) => v == null || v.trim().isEmpty
                ? 'Hospital name is required'
                : null,
          ),
          const Gap(12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _hospCodeController,
                  decoration: const InputDecoration(
                    labelText: 'Branch Code *',
                    hintText: 'e.g. CMH-01',
                    prefixIcon: Icon(Icons.tag),
                  ),
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.next,
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Code is required' : null,
                ),
              ),
              const Gap(12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _hospType,
                  decoration: const InputDecoration(
                    labelText: 'Facility Type',
                    prefixIcon: Icon(Icons.category_outlined),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'Multispeciality Hospital',
                        child: Text('Multispeciality',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'General Hospital',
                        child: Text('General Hospital',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'Clinic / Outpatient',
                        child: Text('Clinic', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'Trauma & Emergency Center',
                        child: Text('Trauma Center',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'Diagnostic Clinic',
                        child: Text('Diagnostic Clinic',
                            overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _hospType = val);
                  },
                ),
              ),
            ],
          ),
          const Gap(12),
          TextFormField(
            controller: _hospAddressController,
            decoration: const InputDecoration(
              labelText: 'Address & City',
              hintText: 'e.g. 100 Medical Blvd, Pune',
              prefixIcon: Icon(Icons.location_on_outlined),
            ),
            textInputAction: TextInputAction.next,
          ),
          const Gap(12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _hospPhoneController,
                  decoration: const InputDecoration(
                    labelText: 'Phone',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                  textInputAction: TextInputAction.next,
                ),
              ),
              const Gap(12),
              Expanded(
                child: TextFormField(
                  controller: _hospEmailController,
                  decoration: const InputDecoration(
                    labelText: 'Official Email',
                    prefixIcon: Icon(Icons.alternate_email_rounded),
                  ),
                  keyboardType: TextInputType.emailAddress,
                  validator: (v) {
                    final trimmed = v?.trim() ?? '';
                    if (trimmed.isNotEmpty &&
                        (!trimmed.contains('@') || !trimmed.contains('.'))) {
                      return 'Enter a valid email';
                    }
                    return null;
                  },
                ),
              ),
            ],
          ),
          const Gap(12),
          TextFormField(
            controller: _hospTaxIdController,
            decoration: const InputDecoration(
              labelText: 'Tax ID / GSTIN (optional)',
              prefixIcon: Icon(Icons.receipt_long_outlined),
            ),
          ),
          const Gap(12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _hospTimeZone,
            decoration: const InputDecoration(
              labelText: 'Hospital Time Zone *',
              helperText:
                  'Used for appointments, queues, reports and timestamps.',
              prefixIcon: Icon(Icons.schedule_rounded),
            ),
            items: _hospitalTimeZones
                .map((zone) => DropdownMenuItem<String>(
                      value: zone,
                      child: Text(zone, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: _isSubmitting
                ? null
                : (zone) {
                    if (zone != null) setState(() => _hospTimeZone = zone);
                  },
            validator: (zone) => zone == null || zone.isEmpty
                ? 'Select the hospital time zone'
                : null,
          ),
          const Gap(18),
          FilledButton.icon(
            onPressed: _isSubmitting ? null : _submitHospitalRegistration,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.domain_add_rounded),
            label: const Text(
              'Continue to Admin & Role Accounts',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E4A86),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  // ── 2. Hospital Registration Submitted / Ready ────────────────────────────
  Widget _buildHospitalCreatedStep(BuildContext context, TextTheme textTheme) {
    final hospitalId = _createdHospitalId ?? '';
    final hospitalName = _createdHospitalName ?? '';
    final rawStatus = (_createdHospitalStatus ?? 'PENDING').toUpperCase();
    final isPendingApproval = !_isOfflineRegistration && rawStatus == 'PENDING';
    final displayStatus = isPendingApproval ? 'PENDING APPROVAL' : rawStatus;
    final registrationRef = _createdRegistrationId ?? '';
    final submittedAt = _createdSubmittedAt ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCareSyncBrand(logoHeight: 54),
        const Gap(14),
        Center(
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isPendingApproval
                  ? Colors.orange.shade600
                  : Colors.green.shade500,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isPendingApproval
                  ? Icons.hourglass_top_rounded
                  : Icons.check_rounded,
              size: 32,
              color: Colors.white,
            ),
          ),
        ),
        const Gap(12),
        Text(
          _isOfflineRegistration
              ? 'Hospital Details Ready for Offline Setup'
              : 'Hospital Registration Submitted Successfully!',
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: Colors.blue.shade900,
          ),
          textAlign: TextAlign.center,
        ),
        const Gap(4),
        Text(
          _isOfflineRegistration
              ? 'Create local accounts now. The hospital will sync when the backend becomes available.'
              : 'Your application has been submitted and is awaiting Platform Super Admin review.',
          style:
              textTheme.bodyMedium?.copyWith(color: Colors.blueGrey.shade700),
          textAlign: TextAlign.center,
        ),
        const Gap(16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color:
                isPendingApproval ? Colors.orange.shade50 : Colors.blue.shade50,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isPendingApproval
                  ? Colors.orange.shade200
                  : Colors.blue.shade200,
            ),
          ),
          child: Column(
            children: [
              Text(
                '$hospitalName · Status: $displayStatus',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Colors.blue.shade900,
                ),
                textAlign: TextAlign.center,
              ),
              if (registrationRef.isNotEmpty) ...[
                const Gap(4),
                Text(
                  'Registration Reference: $registrationRef',
                  style: textTheme.bodySmall?.copyWith(
                    color: Colors.blueGrey.shade800,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (submittedAt.isNotEmpty) ...[
                const Gap(2),
                Text(
                  'Submitted: $submittedAt',
                  style: textTheme.bodySmall?.copyWith(
                    color: Colors.blueGrey.shade700,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (_createdHospitalTimeZone != null) ...[
                const Gap(4),
                Text(
                  'Hospital time zone saved: $_createdHospitalTimeZone',
                  style: textTheme.bodySmall?.copyWith(
                    color: Colors.blueGrey.shade700,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              const Gap(10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.blue.shade300),
                ),
                child: Column(
                  children: [
                    Text(
                      _isOfflineRegistration
                          ? 'TEMPORARY LOCAL REFERENCE (NOT SERVER ID)'
                          : 'YOUR 12-DIGIT HOSPITAL ID',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: Colors.blue.shade700,
                      ),
                    ),
                    const Gap(4),
                    SelectableText(
                      hospitalId,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2.0,
                        color: Colors.blue.shade900,
                      ),
                    ),
                    const Gap(8),
                    FilledButton.tonalIcon(
                      onPressed: _copyCreatedHospitalId,
                      icon: Icon(
                        _copiedHospitalId
                            ? Icons.check_rounded
                            : Icons.copy_rounded,
                        size: 16,
                      ),
                      label: Text(_copiedHospitalId
                          ? 'Hospital ID Copied'
                          : 'Copy Hospital ID'),
                    ),
                  ],
                ),
              ),
              const Gap(10),
              Text(
                _isOfflineRegistration
                    ? 'This temporary reference is local to this installation. A canonical Hospital ID will be assigned after successful server synchronization.'
                    : 'Next step: Login access and hospital role accounts will be activated only after a Platform Super Admin approves your registration.',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.amber.shade900,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
        const Gap(18),
        FilledButton(
          onPressed: () {
            if (isPendingApproval) {
              setState(() => _step = _AuthFlowStep.getStarted);
            } else if (!_isOfflineRegistration &&
                _createdHospitalId != null &&
                _createdHospitalId!.isNotEmpty) {
              setState(() {
                _loginHospitalIdController.text = _createdHospitalId!;
                _selectedOnlineHospitalLabel = _createdHospitalName;
                _usernameController.text = _adminUsernameController.text.trim();
                _passwordController.clear();
                _step = _AuthFlowStep.normalUserLogin;
              });
            } else {
              setState(() => _step = _AuthFlowStep.createSuperAdmin);
            }
          },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0E4A86),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: Text(
            isPendingApproval
                ? 'Return to Login'
                : !_isOfflineRegistration &&
                        _createdHospitalId != null &&
                        _createdHospitalId!.isNotEmpty
                    ? 'Proceed to Hospital Login'
                    : 'Set Up Hospital & Role Accounts',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  // ── 2B. Create Initial Super Admin Account ────────────────────────────────
  Widget _buildCreateSuperAdminStep(BuildContext context, TextTheme textTheme) {
    return Form(
      key: _createAdminFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back to Hospital Details',
                onPressed: _isSubmitting
                    ? null
                    : () => setState(
                        () => _step = _AuthFlowStep.createHospitalDetails),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(
                child: Text(
                  'Create Hospital Super Admin Account',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.blue.shade900,
                  ),
                ),
              ),
            ],
          ),
          const Gap(10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.blue.shade200),
            ),
            child: Row(
              children: [
                Icon(Icons.admin_panel_settings_outlined,
                    color: Colors.blue.shade800),
                const Gap(10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _createdHospitalName ?? 'Registered Hospital',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.blue.shade900,
                        ),
                      ),
                      Text(
                        _createdHospitalId != null &&
                                _createdHospitalId!.isNotEmpty
                            ? 'Hospital ID: $_createdHospitalId'
                            : 'Hospital ID will be assigned after registration completes',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Gap(14),
          TextFormField(
            controller: _adminFullNameController,
            decoration: const InputDecoration(
              labelText: 'Hospital Super Admin Full Name *',
              hintText: 'e.g. Dr. Arthur Vance',
              prefixIcon: Icon(Icons.badge_outlined),
            ),
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Full name is required' : null,
          ),
          const Gap(12),
          TextFormField(
            controller: _adminUsernameController,
            decoration: const InputDecoration(
              labelText: 'Hospital Super Admin Username *',
              hintText: 'e.g. arthur_superadmin',
              prefixIcon: Icon(Icons.person_outline_rounded),
              helperText: '3–64 characters: letters, numbers, ., _, -',
            ),
            textInputAction: TextInputAction.next,
            autocorrect: false,
            validator: (v) {
              final trimmed = v?.trim() ?? '';
              if (trimmed.isEmpty) return 'Username is required';
              if (!RegExp(r'^[A-Za-z0-9._-]{3,64}$').hasMatch(trimmed)) {
                return 'Use 3–64 valid characters (A-Z, 0-9, ., _, -)';
              }
              return null;
            },
          ),
          const Gap(12),
          TextFormField(
            controller: _adminPasswordController,
            decoration: InputDecoration(
              labelText: 'Hospital Super Admin Password *',
              helperText: 'Minimum 6 characters, maximum 72 UTF-8 bytes',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                icon: Icon(_adminObscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined),
                onPressed: () => setState(
                    () => _adminObscurePassword = !_adminObscurePassword),
              ),
            ),
            obscureText: _adminObscurePassword,
            textInputAction: TextInputAction.next,
            validator: (v) {
              if (v == null || v.isEmpty) return 'Password is required';
              if (v.length < 6) return 'At least 6 characters required';
              if (utf8.encode(v).length > 72) {
                return 'Maximum 72 UTF-8 bytes allowed';
              }
              return null;
            },
          ),
          const Gap(12),
          TextFormField(
            controller: _adminConfirmPasswordController,
            decoration: InputDecoration(
              labelText: 'Confirm Hospital Super Admin Password *',
              prefixIcon: const Icon(Icons.lock_reset_rounded),
              suffixIcon: IconButton(
                icon: Icon(_adminObscureConfirm
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined),
                onPressed: () => setState(
                    () => _adminObscureConfirm = !_adminObscureConfirm),
              ),
            ),
            obscureText: _adminObscureConfirm,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submitCreateInitialSuperAdmin(),
            validator: (v) {
              if (v == null || v.isEmpty) return 'Confirm password';
              if (v != _adminPasswordController.text) {
                return 'Passwords do not match';
              }
              return null;
            },
          ),
          const Gap(12),
          TextFormField(
            initialValue: _hospEmailController.text,
            readOnly: true,
            decoration: const InputDecoration(
              labelText: 'Official Email',
              prefixIcon: Icon(Icons.email_outlined),
              helperText: 'Contact email supplied during hospital registration',
            ),
          ),
          const Gap(20),
          Row(children: [
            Icon(Icons.badge_outlined, color: Colors.blue.shade800),
            const Gap(8),
            Expanded(
              child: Text('Branch Staff & Role Accounts',
                  style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Colors.blue.shade900)),
            ),
          ]),
          const Divider(height: 18),
          const Text(
            'Create separate accounts for Hospital Admin, Doctor, Nurse and Staff. Each account will be linked to this hospital.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const Gap(12),
          ..._buildInitialRoleAccountFields(),
          const Gap(18),
          FilledButton.icon(
            onPressed: _isSubmitting ? null : _submitCreateInitialSuperAdmin,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.admin_panel_settings_rounded),
            label: Text(
              _isSubmitting
                  ? (_progressStage ?? 'Creating hospital accounts...')
                  : 'Create Hospital & Role Accounts',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E4A86),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  // ── 3. Choose Login Type ──────────────────────────────────────────────────
  Widget _buildChooseLoginTypeView(TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCareSyncBrand(logoHeight: 58),
        const Gap(16),
        Text(
          'Select Login Type',
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: Colors.blue.shade900,
          ),
          textAlign: TextAlign.center,
        ),
        const Gap(16),
        LayoutBuilder(
          builder: (context, constraints) {
            final superAdminCard = _buildBigActionCard(
              icon: Icons.admin_panel_settings_rounded,
              label: 'Platform Super Admin\nLogin',
              subtitle: 'Developer verification required',
              onTap: () => setState(() {
                _developerAccessVerified = false;
                _devPinController.clear();
                _step = _AuthFlowStep.developerAccessVerify;
              }),
            );
            final normalCard = _buildBigActionCard(
              icon: Icons.local_hospital_rounded,
              label: 'Hospital Super Admin\n& Staff Login',
              subtitle: 'Normal Login · Access hospital services',
              onTap: () {
                setState(() => _step = _AuthFlowStep.normalHospitalSelect);
                _loadOnlineHospitals();
              },
            );
            if (constraints.maxWidth < 460) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  superAdminCard,
                  const Gap(12),
                  normalCard,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: superAdminCard),
                const Gap(14),
                Expanded(child: normalCard),
              ],
            );
          },
        ),
        const Gap(12),
        Center(
          child: TextButton.icon(
            onPressed: () => setState(() => _step = _AuthFlowStep.getStarted),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('Back to Account Setup'),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildInitialRoleAccountFields() {
    const roles = <String, String>{
      'HOSPITAL_ADMIN': 'Admin',
      'DOCTOR': 'Doctor',
      'NURSE': 'Nurse',
      'STAFF': 'Staff / Receptionist',
    };
    return [
      for (final entry in roles.entries) ...[
        Text(entry.value, style: const TextStyle(fontWeight: FontWeight.w600)),
        const Gap(6),
        LayoutBuilder(builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 480;
          final fieldWidth =
              isNarrow ? constraints.maxWidth : (constraints.maxWidth - 12) / 2;
          return Wrap(spacing: 12, runSpacing: 10, children: [
            SizedBox(
              width: fieldWidth,
              child: TextFormField(
                controller: _roleUsernameControllers[entry.key],
                decoration: InputDecoration(
                  labelText: '${entry.value} Username *',
                  prefixIcon: const Icon(Icons.person_outline),
                ),
                autocorrect: false,
                validator: (value) {
                  final username = value?.trim() ?? '';
                  if (username.isEmpty) return 'Username is required';
                  if (!RegExp(r'^[A-Za-z0-9._-]{3,64}$').hasMatch(username)) {
                    return 'Use 3–64 letters, numbers, ., _, -';
                  }
                  return null;
                },
              ),
            ),
            SizedBox(
              width: fieldWidth,
              child: TextFormField(
                controller: _rolePasswordControllers[entry.key],
                obscureText: !(_rolePasswordVisible[entry.key] ?? false),
                decoration: InputDecoration(
                  labelText: '${entry.value} Password *',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    tooltip: (_rolePasswordVisible[entry.key] ?? false)
                        ? 'Hide password'
                        : 'Show password',
                    icon: Icon((_rolePasswordVisible[entry.key] ?? false)
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined),
                    onPressed: () => setState(() {
                      _rolePasswordVisible[entry.key] =
                          !(_rolePasswordVisible[entry.key] ?? false);
                    }),
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Password is required';
                  }
                  if (value.length < 6) return 'At least 6 characters required';
                  if (utf8.encode(value).length > 72) {
                    return 'Maximum 72 UTF-8 bytes allowed';
                  }
                  return null;
                },
              ),
            ),
          ]);
        }),
        const Gap(12),
      ],
    ];
  }

  Future<void> _submitDeveloperAccessVerification() async {
    if (_isSubmitting) return;
    if (!(_devAccessFormKey.currentState?.validate() ?? false)) return;
    setState(() {
      _isSubmitting = true;
      _progressStage = 'Verifying developer access...';
    });
    try {
      final res =
          await ref.read(backendApiClientProvider).verifyDeveloperAccess(
                username: _devUsernameController.text.trim(),
                pin: _devPinController.text,
              );
      if (!mounted) return;
      if (res['verified'] == true) {
        setState(() {
          _developerAccessVerified = true;
          _devPinController.clear();
          _isSubmitting = false;
          _progressStage = null;
          _step = _AuthFlowStep.superAdminLogin;
        });
      } else {
        setState(() {
          _isSubmitting = false;
          _progressStage = null;
        });
        _showErrorSnackBar('Invalid developer credentials.');
      }
    } on BackendConnectionException {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _progressStage = null;
      });
      _showErrorSnackBar(
          'Backend is unavailable. Developer verification requires the CareSync server.');
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _progressStage = null;
      });
      _showErrorSnackBar(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _progressStage = null;
      });
      _showErrorSnackBar('Invalid developer credentials.');
    }
  }

  Widget _buildDeveloperAccessVerifyView(
    BuildContext context,
    TextTheme textTheme,
  ) {
    return Form(
      key: _devAccessFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildCareSyncBrand(logoHeight: 48),
          const Gap(14),
          Text(
            'Developer Access Verification',
            style: textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: Colors.blue.shade900,
            ),
            textAlign: TextAlign.center,
          ),
          const Gap(6),
          Text(
            'Stage 1 of 2 · Enter deployment-provisioned developer credentials to continue to Platform Super Admin Login.',
            style:
                textTheme.bodySmall?.copyWith(color: Colors.blueGrey.shade700),
            textAlign: TextAlign.center,
          ),
          const Gap(16),
          TextFormField(
            controller: _devUsernameController,
            decoration: const InputDecoration(
              labelText: 'Developer Username *',
              prefixIcon: Icon(Icons.engineering_outlined),
            ),
            autocorrect: false,
            textInputAction: TextInputAction.next,
            validator: (v) => v == null || v.trim().isEmpty
                ? 'Developer username is required'
                : null,
          ),
          const Gap(12),
          TextFormField(
            controller: _devPinController,
            decoration: InputDecoration(
              labelText: 'Developer PIN *',
              helperText: 'Exactly 6 numeric digits (0–9)',
              prefixIcon: const Icon(Icons.pin_outlined),
              suffixIcon: IconButton(
                icon: Icon(_obscureDevPin
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined),
                onPressed: () =>
                    setState(() => _obscureDevPin = !_obscureDevPin),
              ),
            ),
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            obscureText: _obscureDevPin,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submitDeveloperAccessVerification(),
            validator: (v) {
              if (v == null || v.isEmpty) return 'Developer PIN is required';
              if (!RegExp(r'^[0-9]{6}$').hasMatch(v)) {
                return 'Developer PIN must be exactly 6 numeric digits.';
              }
              return null;
            },
          ),
          const Gap(16),
          FilledButton.icon(
            onPressed:
                _isSubmitting ? null : _submitDeveloperAccessVerification,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.verified_user_outlined),
            label: Text(_isSubmitting ? 'Verifying…' : 'Verify Access'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E4A86),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const Gap(8),
          Center(
            child: TextButton.icon(
              onPressed: () =>
                  setState(() => _step = _AuthFlowStep.chooseLoginType),
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('Back to Login Type'),
            ),
          ),
        ],
      ),
    );
  }

  // ── 4A. Platform Super Admin Login (Two-Pane Layout) ─────────────────────
  Widget _buildSuperAdminLoginView(
    BuildContext context,
    TextTheme textTheme,
  ) {
    final formColumn = Form(
      key: _signInFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildCareSyncBrand(logoHeight: 48),
          const Gap(14),
          Text(
            'Platform Super Admin Login',
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: Colors.blue.shade900,
            ),
            textAlign: TextAlign.center,
          ),
          const Gap(14),
          TextFormField(
            controller: _usernameController,
            decoration: const InputDecoration(
              labelText: 'Username',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
            textInputAction: TextInputAction.next,
            autocorrect: false,
            onFieldSubmitted: (_) => _passwordFocusNode.requestFocus(),
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Username is required' : null,
          ),
          const Gap(12),
          TextFormField(
            controller: _passwordController,
            focusNode: _passwordFocusNode,
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                icon: Icon(_obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submitSignIn(isSuperAdmin: true),
            validator: (v) =>
                v == null || v.isEmpty ? 'Password is required' : null,
          ),
          const Gap(16),
          FilledButton.icon(
            onPressed:
                _isSubmitting ? null : () => _submitSignIn(isSuperAdmin: true),
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.arrow_forward_rounded),
            label: Text(_isSubmitting ? 'Signing in…' : 'Login'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E4A86),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const Gap(8),
          Center(
            child: TextButton(
              onPressed: () =>
                  setState(() => _step = _AuthFlowStep.chooseLoginType),
              child: const Text('Change Login Type'),
            ),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 540) return formColumn;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              flex: 4,
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.manage_accounts_rounded,
                        size: 76, color: Color(0xFF0E4A86)),
                    const Gap(12),
                    Text(
                      'Super Admin\nAccess',
                      textAlign: TextAlign.center,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: Colors.blue.shade900,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Gap(24),
            Expanded(flex: 6, child: formColumn),
          ],
        );
      },
    );
  }

  // ── 6A. Normal Login: Select Hospital / Enter 12-Digit ID ─────────────────
  Widget _buildNormalHospitalSelectView(
    BuildContext context,
    TextTheme textTheme,
    List<HospitalModel> offlineHospitals,
  ) {
    final selectorColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Select Hospital / Project',
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Colors.blue.shade900,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _showHelpDialog,
              icon: const Icon(Icons.person_outline_rounded, size: 16),
              label: const Text('Help'),
            ),
          ],
        ),
        const Gap(10),
        TextFormField(
          controller: _loginHospitalIdController,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(12),
          ],
          decoration: const InputDecoration(
            labelText: '12-Digit Hospital ID *',
            hintText: 'Enter your hospital ID',
            prefixIcon: Icon(Icons.pin_outlined),
          ),
        ),
        const Gap(10),
        if (_loadingOnlineHospitals)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_onlineHospitals.isNotEmpty) ...[
          for (final h in _onlineHospitals.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _buildHospitalChoiceTile(
                name: h['name']!,
                subtitle: 'Hospital ID: ${h['hospitalId']}',
                selected:
                    _loginHospitalIdController.text.trim() == h['hospitalId'],
                onTap: () {
                  setState(() {
                    _selectedOnlineHospitalId = h['hospitalId'];
                    _loginHospitalIdController.text = h['hospitalId']!;
                  });
                },
              ),
            ),
        ] else if (offlineHospitals.isNotEmpty) ...[
          for (final h in offlineHospitals.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _buildHospitalChoiceTile(
                name: h.name,
                subtitle: h.code,
                selected: _selectedOfflineHospital?.id == h.id,
                onTap: () => setState(() => _selectedOfflineHospital = h),
              ),
            ),
        ],
        const Gap(12),
        FilledButton.icon(
          onPressed:
              _isLookingUpHospital ? null : _continueFromHospitalSelection,
          icon: _isLookingUpHospital
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.arrow_forward_rounded),
          label: Text(_isLookingUpHospital ? 'Verifying…' : 'Continue'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0E4A86),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const Gap(8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () =>
                setState(() => _step = _AuthFlowStep.chooseLoginType),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('Back to Login Type'),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 540) return selectorColumn;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              flex: 4,
              child: _buildCareSyncBrand(logoHeight: 72),
            ),
            const Gap(24),
            Expanded(flex: 6, child: selectorColumn),
          ],
        );
      },
    );
  }

  Widget _buildHospitalChoiceTile({
    required String name,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? Colors.blue.shade50 : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? Colors.blue.shade700 : Colors.blue.shade200,
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.domain_rounded, size: 20, color: Colors.blue.shade800),
            const Gap(10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: Colors.blue.shade900,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.blueGrey.shade600,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }

  // ── 6B. Normal User Credentials ───────────────────────────────────────────
  // ── 6B. Normal User Credentials ───────────────────────────────────────────
  Widget _buildNormalUserLoginView(
    BuildContext context,
    TextTheme textTheme,
  ) {
    final activeLabel = _selectedOnlineHospitalLabel ??
        (_loginHospitalIdController.text.trim().isNotEmpty
            ? 'Hospital ID: ${_loginHospitalIdController.text.trim()}'
            : _selectedOfflineHospital?.name ?? 'CareSync Hospital');

    return Form(
      key: _signInFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.blue.shade200),
            ),
            child: Row(
              children: [
                Icon(Icons.verified_outlined, color: Colors.blue.shade800),
                const Gap(10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activeLabel,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.blue.shade900,
                        ),
                      ),
                      if (_loginHospitalIdController.text.trim().isNotEmpty)
                        Text(
                          'Hospital ID: ${_loginHospitalIdController.text.trim()}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => setState(
                      () => _step = _AuthFlowStep.normalHospitalSelect),
                  child: const Text('Change'),
                ),
              ],
            ),
          ),
          const Gap(18),
          Text(
            'Sign in to your account',
            textAlign: TextAlign.center,
            style: textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: Colors.blue.shade900,
            ),
          ),
          const Gap(4),
          Text(
            'For Hospital Administrators, Doctors, Nurses and Staff',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(
              color: Colors.blueGrey.shade600,
            ),
          ),
          const Gap(18),
          TextFormField(
            controller: _usernameController,
            decoration: const InputDecoration(
              labelText: 'Username / Email *',
              hintText: 'e.g. doctor@hospital.org',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
            textInputAction: TextInputAction.next,
            autocorrect: false,
            onFieldSubmitted: (_) => _passwordFocusNode.requestFocus(),
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Username is required' : null,
          ),
          const Gap(14),
          TextFormField(
            controller: _passwordController,
            focusNode: _passwordFocusNode,
            decoration: InputDecoration(
              labelText: 'Password *',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                icon: Icon(_obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submitSignIn(isSuperAdmin: false),
            validator: (v) =>
                v == null || v.isEmpty ? 'Password is required' : null,
          ),
          const Gap(18),
          FilledButton.icon(
            onPressed:
                _isSubmitting ? null : () => _submitSignIn(isSuperAdmin: false),
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.login_rounded),
            label: Text(
              _isSubmitting
                  ? (_progressStage ?? 'Signing in...')
                  : 'Sign In to Hospital',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E4A86),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }
}
