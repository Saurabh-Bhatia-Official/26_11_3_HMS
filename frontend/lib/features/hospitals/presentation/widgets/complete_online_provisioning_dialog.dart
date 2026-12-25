import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hospital_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

/// Secure credential re-entry dialog for promoting an offline (`PENDING_SYNC`)
/// hospital to a canonical server-provisioned hospital with a 12-digit ID.
///
/// Passwords are held only in ephemeral form controllers and are never stored
/// in SQLite settings or sync outboxes.
class CompleteOnlineProvisioningDialog extends ConsumerStatefulWidget {
  const CompleteOnlineProvisioningDialog({
    super.key,
    required this.hospital,
    this.metadata,
    this.initialTimeZone = 'Asia/Kolkata',
    this.onProvisioned,
  });

  final HospitalModel hospital;
  final Map<String, dynamic>? metadata;
  final String initialTimeZone;
  final void Function(String canonicalHospitalId, String canonicalUuid)?
      onProvisioned;

  @override
  ConsumerState<CompleteOnlineProvisioningDialog> createState() =>
      _CompleteOnlineProvisioningDialogState();
}

class _CompleteOnlineProvisioningDialogState
    extends ConsumerState<CompleteOnlineProvisioningDialog> {
  static const _roles = <String>[
    'HOSPITAL_ADMIN',
    'DOCTOR',
    'NURSE',
    'STAFF',
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _adminFullName;
  late final TextEditingController _adminUsername;
  final _adminPassword = TextEditingController();
  final _adminConfirmPassword = TextEditingController();
  late final Map<String, TextEditingController> _roleUsernames;
  final Map<String, TextEditingController> _rolePasswords = {
    for (final role in _roles) role: TextEditingController(),
  };

  bool _submitting = false;
  bool _obscureAdmin = true;
  bool _obscureConfirm = true;
  String? _error;
  String? _canonicalHospitalId;

  @override
  void initState() {
    super.initState();
    final meta = widget.metadata;
    final roleMap = meta?['roleUsernames'] is Map
        ? Map<String, dynamic>.from(meta!['roleUsernames'] as Map)
        : const <String, dynamic>{};
    final codeLower = widget.hospital.code.trim().toLowerCase();

    _adminFullName = TextEditingController(
      text: '${widget.hospital.name} Super Admin',
    );
    _adminUsername = TextEditingController(
      text: roleMap['HOSPITAL_SUPER_ADMIN']?.toString() ??
          '${codeLower}_superadmin',
    );
    _roleUsernames = {
      'HOSPITAL_ADMIN': TextEditingController(
        text: roleMap['HOSPITAL_ADMIN']?.toString() ?? '${codeLower}_admin',
      ),
      'DOCTOR': TextEditingController(
        text: roleMap['DOCTOR']?.toString() ?? '${codeLower}_doctor',
      ),
      'NURSE': TextEditingController(
        text: roleMap['NURSE']?.toString() ?? '${codeLower}_nurse',
      ),
      'STAFF': TextEditingController(
        text: roleMap['STAFF']?.toString() ?? '${codeLower}_staff',
      ),
    };
  }

  @override
  void dispose() {
    _adminFullName.dispose();
    _adminUsername.dispose();
    _adminPassword.dispose();
    _adminConfirmPassword.dispose();
    for (final c in _roleUsernames.values) {
      c.dispose();
    }
    for (final c in _rolePasswords.values) {
      c.dispose();
    }
    super.dispose();
  }

  static String _roleLabel(String role) => switch (role) {
        'HOSPITAL_ADMIN' => 'Hospital Admin',
        'DOCTOR' => 'Doctor',
        'NURSE' => 'Nurse',
        'STAFF' => 'Staff',
        _ => role,
      };

  String? _validateUsername(String? value) {
    final trimmed = value?.trim() ?? '';
    if (!RegExp(r'^[A-Za-z0-9._-]{3,64}$').hasMatch(trimmed)) {
      return '3–64 chars: letters, numbers, ., _, -';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    final raw = value ?? '';
    if (raw.length < 6 || utf8.encode(raw).length > 72) {
      return 'Password must be at least 6 characters and max 72 UTF-8 bytes';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting || _canonicalHospitalId != null) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _submitting = true;
      _error = null;
    });

    final api = ref.read(backendApiClientProvider);
    final db = ref.read(appDatabaseProvider);

    try {
      if (!api.isConfigured) {
        throw const BackendApiException(
          'Backend URL is not configured for online provisioning.',
        );
      }
      final reachable = await api.isBackendReachable(
        timeout: const Duration(seconds: 3),
        forceProbe: true,
      );
      if (!reachable) {
        throw const BackendConnectionException();
      }

      // Guard against duplicate provisioning if already reconciled elsewhere.
      final freshHospital = await db.hmsDao.getHospitalById(widget.hospital.id);
      if (freshHospital != null &&
          freshHospital.status.toUpperCase() != 'PENDING_SYNC') {
        throw const BackendApiException(
          'This hospital has already been provisioned.',
        );
      }

      final timeZone =
          widget.metadata?['timeZone']?.toString().trim().isNotEmpty == true
              ? widget.metadata!['timeZone'].toString().trim()
              : widget.initialTimeZone;

      final reg = await api.registerHospitalOnly(
        name: widget.hospital.name,
        code: widget.hospital.code.trim().toUpperCase(),
        type: widget.hospital.type,
        address: widget.hospital.address,
        phone: widget.hospital.phone,
        email: widget.hospital.email,
        taxId: widget.hospital.taxId,
        timeZone: timeZone,
      );

      final canonicalId = reg['hospitalId']?.toString().trim() ?? '';
      final setupToken = reg['setupToken']?.toString() ?? '';
      if (!RegExp(r'^\d{12}$').hasMatch(canonicalId) || setupToken.isEmpty) {
        throw const BackendApiException(
          'Server returned an incomplete provisioning response.',
        );
      }

      final roleAccounts = [
        for (final role in _roles)
          {
            'role': role,
            'username': _roleUsernames[role]!.text.trim(),
            'password': _rolePasswords[role]!.text,
          },
      ];

      await api.createInitialSuperAdmin(
        hospitalId: canonicalId,
        setupToken: setupToken,
        adminUsername: _adminUsername.text.trim(),
        adminPassword: _adminPassword.text,
        adminFullName: _adminFullName.text.trim(),
        roleAccounts: roleAccounts,
      );

      // Retrieve canonical hospital UUID without overwriting the caller's
      // active session tokens by using a short-lived unstored login request.
      final loginRaw = await api.postNoAuth('/api/auth/hospital-id-login', {
        'hospitalId': canonicalId,
        'username': _adminUsername.text.trim(),
        'password': _adminPassword.text,
        'loginType': 'USER',
      });
      final loginMap = loginRaw is Map
          ? Map<String, dynamic>.from(loginRaw)
          : <String, dynamic>{};
      final userMap = loginMap['user'] is Map
          ? Map<String, dynamic>.from(loginMap['user'] as Map)
          : <String, dynamic>{};
      var canonicalUuid = userMap['hospitalUuid']?.toString().trim() ?? '';

      if (canonicalUuid.isEmpty && loginMap['accessToken'] is String) {
        final meRaw = await api.getWithBearer(
          '/api/v1/hospitals/me',
          loginMap['accessToken'] as String,
        );
        if (meRaw is Map) {
          canonicalUuid = meRaw['hospitalUuid']?.toString().trim() ?? '';
        }
      }

      if (canonicalUuid.isEmpty) {
        throw BackendApiException(
          'Hospital was provisioned on the server (ID: $canonicalId), '
          'but its UUID could not be retrieved for local reconciliation.',
        );
      }

      await db.hmsDao.reconcileHospitalProvisioning(
        localHospitalId: widget.hospital.id,
        canonicalHospitalId: canonicalId,
        canonicalHospitalUuid: canonicalUuid,
      );

      if (!mounted) return;
      setState(() {
        _submitting = false;
        _canonicalHospitalId = canonicalId;
      });
      widget.onProvisioned?.call(canonicalId, canonicalUuid);
    } on BackendConnectionException {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error =
            'Backend is currently unavailable. Please retry when Spring Boot is online.';
      });
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Provisioning failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    if (_canonicalHospitalId != null) {
      return AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.verified_rounded, color: Colors.green),
            Gap(8),
            Expanded(child: Text('Hospital Provisioned Online')),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.hospital.name} is now provisioned and reconciled locally.',
              ),
              const Gap(12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      'Canonical Hospital ID: $_canonicalHospitalId',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: _canonicalHospitalId!),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copy'),
                    ),
                  ],
                ),
              ),
              const Gap(8),
              const Text(
                'All local records and queued mutations have been preserved under this canonical hospital identity.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Done'),
          ),
        ],
      );
    }

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.cloud_upload_outlined, color: colors.primary),
          const Gap(8),
          const Expanded(child: Text('Complete Online Provisioning')),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Re-enter credentials for "${widget.hospital.name}" (${widget.hospital.code}). '
                  'Passwords are sent directly to the server and never saved in SQLite settings or sync queues.',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (_error != null) ...[
                  const Gap(10),
                  Material(
                    color: colors.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: colors.onErrorContainer,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ],
                const Gap(12),
                const Text(
                  'Hospital Super Admin',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const Gap(8),
                TextFormField(
                  controller: _adminFullName,
                  enabled: !_submitting,
                  decoration: const InputDecoration(
                    labelText: 'Full Name *',
                  ),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Required' : null,
                ),
                const Gap(8),
                TextFormField(
                  controller: _adminUsername,
                  enabled: !_submitting,
                  decoration: const InputDecoration(
                    labelText: 'Hospital Super Admin Username *',
                  ),
                  validator: _validateUsername,
                ),
                const Gap(8),
                TextFormField(
                  controller: _adminPassword,
                  enabled: !_submitting,
                  obscureText: _obscureAdmin,
                  decoration: InputDecoration(
                    labelText: 'Hospital Super Admin Password (6+ chars) *',
                    suffixIcon: IconButton(
                      icon: Icon(_obscureAdmin
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () =>
                          setState(() => _obscureAdmin = !_obscureAdmin),
                    ),
                  ),
                  validator: _validatePassword,
                ),
                const Gap(8),
                TextFormField(
                  controller: _adminConfirmPassword,
                  enabled: !_submitting,
                  obscureText: _obscureConfirm,
                  decoration: InputDecoration(
                    labelText: 'Confirm Password *',
                    suffixIcon: IconButton(
                      icon: Icon(_obscureConfirm
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () =>
                          setState(() => _obscureConfirm = !_obscureConfirm),
                    ),
                  ),
                  validator: (v) => v != _adminPassword.text
                      ? 'Passwords do not match'
                      : null,
                ),
                const Gap(14),
                const Text(
                  'Starter Role Accounts',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const Gap(8),
                for (final role in _roles) ...[
                  Text(
                    _roleLabel(role),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Gap(4),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final narrow = constraints.maxWidth < 420;
                      final userField = TextFormField(
                        controller: _roleUsernames[role],
                        enabled: !_submitting,
                        decoration: InputDecoration(
                          labelText: '${_roleLabel(role)} Username *',
                        ),
                        validator: _validateUsername,
                      );
                      final passField = TextFormField(
                        controller: _rolePasswords[role],
                        enabled: !_submitting,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: '${_roleLabel(role)} Password *',
                        ),
                        validator: _validatePassword,
                      );
                      if (narrow) {
                        return Column(
                          children: [userField, const Gap(6), passField],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: userField),
                          const Gap(8),
                          Expanded(child: passField),
                        ],
                      );
                    },
                  ),
                  const Gap(10),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed:
              _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _submitting ? null : _submit,
          icon: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.cloud_done_outlined, size: 18),
          label: Text(_submitting ? 'Provisioning...' : 'Provision Online'),
        ),
      ],
    );
  }
}

/// Loads non-sensitive provisioning metadata saved during offline registration.
Future<Map<String, dynamic>?> loadHospitalProvisioningMetadata(
  AppDatabase db,
  int localHospitalId,
) async {
  final raw = await db.settingsDao.getSetting(
    'hospital_provisioning_metadata',
    hospitalKey: 'local_id:$localHospitalId',
  );
  if (raw == null || raw.value.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(raw.value);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return null;
}
