import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:hospital_management/core/auth/hospital_switch_auth.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/hospitals/presentation/widgets/complete_online_provisioning_dialog.dart';

final pendingOnlineRegistrationsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final user = ref.watch(currentUserProvider);
  final api = ref.watch(backendApiClientProvider);
  if (user == null || !user.isPlatformSuperAdmin || !api.isConfigured) {
    return const [];
  }
  try {
    return await api.pendingHospitalRegistrations();
  } catch (_) {
    return const [];
  }
});

class HospitalsScreen extends ConsumerStatefulWidget {
  const HospitalsScreen({super.key});

  @override
  ConsumerState<HospitalsScreen> createState() => _HospitalsScreenState();
}

class _HospitalsScreenState extends ConsumerState<HospitalsScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  final Set<int> _provisioningHospitalIds = <int>{};
  final Set<String> _processingRegistrationIds = <String>{};

  Future<void> _confirmAndRejectRegistration(
    Map<String, dynamic> reg,
  ) async {
    final id = reg['registrationId']?.toString();
    if (id == null || id.isEmpty || _processingRegistrationIds.contains(id)) {
      return;
    }
    final hospitalName = reg['name']?.toString() ?? 'Hospital';
    final confirmedReason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RejectRegistrationDialog(hospitalName: hospitalName),
    );
    if (confirmedReason == null || confirmedReason.isEmpty || !mounted) return;

    setState(() => _processingRegistrationIds.add(id));
    try {
      await ref.read(backendApiClientProvider).rejectHospitalRegistration(
            id,
            reason: confirmedReason,
          );
      ref.invalidate(pendingOnlineRegistrationsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Rejected registration for $hospitalName.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to reject registration: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingRegistrationIds.remove(id));
      }
    }
  }

  Future<void> _approveRegistration(
    Map<String, dynamic> reg,
  ) async {
    final id = reg['registrationId']?.toString();
    if (id == null || id.isEmpty || _processingRegistrationIds.contains(id)) {
      return;
    }
    setState(() => _processingRegistrationIds.add(id));
    try {
      final approved = await ref
          .read(backendApiClientProvider)
          .approveHospitalRegistration(id);
      ref.invalidate(pendingOnlineRegistrationsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Approved hospital ID ${approved['hospitalId']}'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to approve registration: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingRegistrationIds.remove(id));
      }
    }
  }

  Future<void> _openOnlineProvisioningDialog(HospitalModel hospital) async {
    if (_provisioningHospitalIds.contains(hospital.id)) return;
    _provisioningHospitalIds.add(hospital.id);
    try {
      final db = ref.read(appDatabaseProvider);
      final meta = await loadHospitalProvisioningMetadata(db, hospital.id);
      final tzSetting = await db.settingsDao.getSetting(
        'hospital_time_zone',
        hospitalKey: 'local_id:${hospital.id}',
      );
      if (!mounted) return;
      final provisioned = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => CompleteOnlineProvisioningDialog(
          hospital: hospital,
          metadata: meta,
          initialTimeZone: tzSetting?.value ?? 'Asia/Kolkata',
          onProvisioned: (canonicalId, _) {
            ref.invalidate(allHospitalsProvider);
            ref.invalidate(hospitalNameProvider);
            ref.invalidate(hospitalInfoProvider);
          },
        ),
      );
      if (provisioned == true && mounted) {
        ref.invalidate(allHospitalsProvider);
        ref.invalidate(hospitalNameProvider);
        ref.invalidate(hospitalInfoProvider);
      }
    } finally {
      _provisioningHospitalIds.remove(hospital.id);
    }
  }

  static const List<String> _facilityTypes = [
    'Multispeciality Hospital',
    'General Hospital',
    'Clinic / Outpatient',
    'Trauma & Emergency Center',
    'Diagnostic Clinic',
    'Day Surgery Center',
  ];

  static String _normalizeFacilityType(String? raw) {
    if (raw == null || raw.trim().isEmpty) return _facilityTypes.first;
    final clean = raw.trim();
    if (_facilityTypes.contains(clean)) return clean;
    final lower = clean.toLowerCase().replaceAll('-', '').replaceAll(' ', '');
    if (lower.contains('multi')) return 'Multispeciality Hospital';
    if (lower.contains('general')) return 'General Hospital';
    if (lower.contains('clinic') || lower.contains('outpatient')) {
      return 'Clinic / Outpatient';
    }
    if (lower.contains('trauma') || lower.contains('emergency')) {
      return 'Trauma & Emergency Center';
    }
    if (lower.contains('diagnos')) return 'Diagnostic Clinic';
    if (lower.contains('surgery')) return 'Day Surgery Center';
    return _facilityTypes.first;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showAddEditHospitalDialog({HospitalModel? hospital}) {
    final isEditing = hospital != null;
    final nameCtrl = TextEditingController(text: hospital?.name ?? '');
    final codeCtrl = TextEditingController(text: hospital?.code ?? '');
    final initialType = _normalizeFacilityType(hospital?.type);
    final typeCtrl = TextEditingController(text: initialType);
    final addressCtrl = TextEditingController(text: hospital?.address ?? '');
    final phoneCtrl = TextEditingController(text: hospital?.phone ?? '');
    final emailCtrl = TextEditingController(text: hospital?.email ?? '');
    final taxIdCtrl = TextEditingController(text: hospital?.taxId ?? '');
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(isEditing ? Icons.edit_note : Icons.add_business_rounded,
                color: Theme.of(context).colorScheme.primary),
            const Gap(8),
            Text(isEditing
                ? 'Edit Hospital Entity'
                : 'Register New Hospital / Branch'),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Hospital Name *',
                      hintText: 'e.g. CareSync North Clinic',
                      prefixIcon: Icon(Icons.local_hospital_outlined),
                    ),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? 'Required' : null,
                  ),
                  const Gap(12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: codeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Hospital Code *',
                            hintText: 'e.g. CS-NORTH',
                            prefixIcon: Icon(Icons.tag),
                          ),
                          validator: (v) =>
                              v == null || v.trim().isEmpty ? 'Required' : null,
                        ),
                      ),
                      const Gap(12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: _normalizeFacilityType(typeCtrl.text),
                          decoration: const InputDecoration(
                            labelText: 'Facility Type',
                            prefixIcon: Icon(Icons.category_outlined),
                          ),
                          items: _facilityTypes.map((t) {
                            return DropdownMenuItem(
                                value: t,
                                child:
                                    Text(t, overflow: TextOverflow.ellipsis));
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) typeCtrl.text = val;
                          },
                        ),
                      ),
                    ],
                  ),
                  const Gap(12),
                  TextFormField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Physical Address',
                      hintText: 'Street, City, Postal Code',
                      prefixIcon: Icon(Icons.location_on_outlined),
                    ),
                  ),
                  const Gap(12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: phoneCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Phone Number',
                            prefixIcon: Icon(Icons.phone_outlined),
                          ),
                        ),
                      ),
                      const Gap(12),
                      Expanded(
                        child: TextFormField(
                          controller: emailCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Official Email',
                            prefixIcon: Icon(Icons.email_outlined),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(12),
                  TextFormField(
                    controller: taxIdCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tax ID / License No.',
                      prefixIcon: Icon(Icons.receipt_outlined),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.save, size: 16),
            label: Text(isEditing ? 'Save Changes' : 'Register Hospital'),
            onPressed: () async {
              if (!(formKey.currentState?.validate() ?? false)) return;
              final db = ref.read(appDatabaseProvider);
              if (isEditing) {
                final updated = hospital.copyWith(
                  name: nameCtrl.text.trim(),
                  code: codeCtrl.text.trim().toUpperCase(),
                  type: typeCtrl.text.trim(),
                  address: addressCtrl.text.trim(),
                  phone: phoneCtrl.text.trim(),
                  email: emailCtrl.text.trim(),
                  taxId: taxIdCtrl.text.trim(),
                );
                await db.hmsDao.updateHospital(updated);
                ref.invalidate(allHospitalsProvider);
                ref.invalidate(hospitalNameProvider);
                ref.invalidate(hospitalInfoProvider);
                if (mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content:
                            Text('Updated hospital entity ${updated.name}')),
                  );
                }
              } else {
                // Legacy local registration with hardcoded default passwords and
                // status 'Active' is disabled so it cannot bypass the mandatory
                // Platform Super Admin approval workflow.
                if (mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'New hospital registrations must use the official registration workflow and await Platform Super Admin approval.',
                      ),
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  void _confirmDeleteHospital(HospitalModel hospital, int totalCount) {
    if (totalCount <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Cannot delete the sole hospital entity in the network.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
            Gap(8),
            Text('Delete Hospital Entity'),
          ],
        ),
        content: Text(
          'Are you sure you want to permanently delete "${hospital.name}" (${hospital.code})?\n\n'
          'This action removes the entity record from the system network.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade800),
            onPressed: () async {
              Navigator.pop(ctx);
              final db = ref.read(appDatabaseProvider);
              await db.hmsDao.deleteHospital(hospital.id, hospital.name);
              ref.invalidate(allHospitalsProvider);
              ref.invalidate(hospitalNameProvider);
              ref.invalidate(hospitalInfoProvider);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content:
                          Text('Removed hospital entity ${hospital.name}')),
                );
              }
            },
            child: const Text('Confirm Delete'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currentUser = ref.watch(currentUserProvider);
    final isRemoteHospitalAccount =
        currentUser?.isHospitalScopedRemote == true &&
            currentUser?.backendRole != 'STAFF';
    final hospitalsAsync = ref.watch(allHospitalsProvider);
    final remoteHospitalAsync = isRemoteHospitalAccount
        ? ref.watch(remoteCurrentHospitalProvider)
        : null;
    final activeHospital = isRemoteHospitalAccount
        ? remoteHospitalAsync?.valueOrNull
        : ref.watch(activeHospitalProvider);
    final checker = ref.watch(permissionCheckerProvider);

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Hospitals & Multi-Branch Network'),
      ),
      body: hospitalsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, st) =>
            Center(child: Text('Error loading hospitals: $err')),
        data: (hospitals) {
          final filtered = hospitals.where((h) {
            if (_searchQuery.isEmpty) return true;
            final q = _searchQuery.toLowerCase();
            return h.name.toLowerCase().contains(q) ||
                h.code.toLowerCase().contains(q) ||
                h.address.toLowerCase().contains(q) ||
                h.type.toLowerCase().contains(q);
          }).toList();

          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Active Context Highlight Banner ──────────────────────────
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        colorScheme.primaryContainer,
                        colorScheme.primaryContainer.withValues(alpha: 0.7),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: colorScheme.primary.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.primary,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(Icons.domain_rounded,
                            color: colorScheme.onPrimary, size: 32),
                      ),
                      const Gap(16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Text(
                                  'Current Operating Context:',
                                  style: textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.primary,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.green.shade700,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'ACTIVE',
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                            const Gap(4),
                            Text(
                              activeHospital?.name ??
                                  'CareSync Central Hospital',
                              style: textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const Gap(2),
                            Text(
                              'Code: ${activeHospital?.code ?? "CS-CENTRAL"} • Type: ${activeHospital?.type ?? "Multi-Specialty Hospital"} • ${activeHospital?.address ?? "Main Medical Campus"}',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onPrimaryContainer
                                    .withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Gap(16),
                      Text(
                        'Total Network Branches: ${hospitals.length}',
                        style: textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Gap(24),

                // ── Platform Super Admin Online Registrations ───────────────
                if (ref.watch(currentUserProvider)?.isPlatformSuperAdmin ??
                    false) ...[
                  Consumer(
                    builder: (context, ref, _) {
                      final pendingAsync =
                          ref.watch(pendingOnlineRegistrationsProvider);
                      final pending = pendingAsync.valueOrNull ?? const [];
                      if (pending.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Pending Online Hospital Registrations (${pending.length})',
                            style: textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const Gap(10),
                          for (final reg in pending)
                            Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: ListTile(
                                leading: const Icon(Icons.pending_actions,
                                    color: Colors.orange),
                                title: Text(
                                    '${reg['name'] ?? 'Hospital'} (${reg['code'] ?? ''})'),
                                subtitle: Text(
                                    'Admin: ${reg['firstAdminUsername'] ?? ''} • Type: ${reg['type'] ?? ''}'),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    OutlinedButton(
                                      onPressed: _processingRegistrationIds
                                              .contains(reg['registrationId']
                                                  ?.toString())
                                          ? null
                                          : () => _confirmAndRejectRegistration(
                                                reg,
                                              ),
                                      child: const Text('Reject'),
                                    ),
                                    const Gap(8),
                                    FilledButton(
                                      onPressed: _processingRegistrationIds
                                              .contains(reg['registrationId']
                                                  ?.toString())
                                          ? null
                                          : () => _approveRegistration(
                                                reg,
                                              ),
                                      child: const Text('Approve'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const Gap(16),
                        ],
                      );
                    },
                  ),
                ],

                // ── Section Title & Search ───────────────────────────────────
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'All Hospital Entities (${filtered.length})',
                            style: textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Select any hospital below to instantly switch the active operating context for clinical, ward, and financial records.',
                            style: textTheme.bodySmall
                                ?.copyWith(color: colorScheme.outline),
                          ),
                        ],
                      ),
                    ),
                    const Gap(16),
                    SizedBox(
                      width: 260,
                      child: TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: 'Search hospitals…',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 18),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                        ),
                        onChanged: (val) =>
                            setState(() => _searchQuery = val.trim()),
                      ),
                    ),
                  ],
                ),
                const Gap(16),

                // ── Hospital Cards List ──────────────────────────────────────
                if (filtered.isEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child:
                          Text('No hospitals found matching "$_searchQuery".'),
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Gap(12),
                    itemBuilder: (context, index) {
                      final h = filtered[index];
                      final isActive = h.id == activeHospital?.id;

                      return Card(
                        elevation: isActive ? 2 : 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: isActive
                                ? colorScheme.primary
                                : colorScheme.outlineVariant,
                            width: isActive ? 1.8 : 1,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? colorScheme.primary
                                      : colorScheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.local_hospital_rounded,
                                  color: isActive
                                      ? colorScheme.onPrimary
                                      : colorScheme.onSurfaceVariant,
                                  size: 24,
                                ),
                              ),
                              const Gap(16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        Text(
                                          h.name,
                                          style:
                                              textTheme.titleMedium?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: colorScheme.primaryContainer,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            h.code,
                                            style: TextStyle(
                                              color: colorScheme
                                                  .onPrimaryContainer,
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        if (h.status.toUpperCase() ==
                                            'PENDING_SYNC')
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.orange.shade800,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Text(
                                              'PENDING SYNC',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        if (isActive)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.green.shade700,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.check,
                                                    size: 12,
                                                    color: Colors.white),
                                                Gap(4),
                                                Text(
                                                  'CURRENTLY ACTIVE',
                                                  style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                    const Gap(4),
                                    Wrap(
                                      spacing: 16,
                                      runSpacing: 4,
                                      children: [
                                        Text('Type: ${h.type}',
                                            style: textTheme.bodySmall),
                                        if (h.address.isNotEmpty)
                                          Text('Address: ${h.address}',
                                              style: textTheme.bodySmall),
                                        if (h.phone.isNotEmpty)
                                          Text('Phone: ${h.phone}',
                                              style: textTheme.bodySmall),
                                        if (h.email.isNotEmpty)
                                          Text('Email: ${h.email}',
                                              style: textTheme.bodySmall),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const Gap(16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (h.status.toUpperCase() ==
                                          'PENDING_SYNC' &&
                                      ref
                                          .read(backendApiClientProvider)
                                          .isConfigured &&
                                      !isRemoteHospitalAccount)
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          _openOnlineProvisioningDialog(h),
                                      icon: const Icon(
                                        Icons.cloud_upload_outlined,
                                        size: 16,
                                      ),
                                      label: const Text(
                                        'Complete Online Provisioning',
                                      ),
                                    ),
                                  if (!isActive && !isRemoteHospitalAccount)
                                    FilledButton.icon(
                                      onPressed: () async {
                                        final switched =
                                            await authenticateAndSwitchHospital(
                                          context: context,
                                          ref: ref,
                                          hospital: h,
                                        );
                                        if (switched && mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                  'Switched operating context to ${h.name} (${h.code})'),
                                              backgroundColor:
                                                  Colors.teal.shade800,
                                            ),
                                          );
                                        }
                                      },
                                      icon: const Icon(
                                          Icons.check_circle_outline,
                                          size: 16),
                                      label: const Text('Select Hospital'),
                                    )
                                  else
                                    OutlinedButton.icon(
                                      onPressed: null,
                                      icon: const Icon(Icons.check,
                                          size: 16, color: Colors.green),
                                      label: const Text('Active Context',
                                          style:
                                              TextStyle(color: Colors.green)),
                                    ),
                                  const Gap(8),
                                  if (!isRemoteHospitalAccount)
                                    IconButton(
                                      icon: const Icon(Icons.badge_outlined,
                                          size: 20),
                                      tooltip: 'View Staff & Logins',
                                      onPressed: () =>
                                          _showHospitalCredentialsDialog(
                                              context, h),
                                    ),
                                  if (!isRemoteHospitalAccount &&
                                      checker.can(
                                          Modules.hospitals, AppActions.edit))
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined),
                                      tooltip: 'Edit Hospital Details',
                                      onPressed: () =>
                                          _showAddEditHospitalDialog(
                                              hospital: h),
                                    ),
                                  if (!isRemoteHospitalAccount &&
                                      checker.can(
                                          Modules.hospitals, AppActions.delete))
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline,
                                          color: Colors.red),
                                      tooltip: 'Delete Hospital Entity',
                                      onPressed: () => _confirmDeleteHospital(
                                          h, hospitals.length),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showHospitalCredentialsDialog(
      BuildContext context, HospitalModel hospital) {
    final db = ref.read(appDatabaseProvider);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.badge_outlined, color: Colors.blue),
            const Gap(10),
            Expanded(
              child: Text(
                'Staff & Logins - ${hospital.name}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: db.hmsDao.getAllUsers(hospitalId: hospital.id),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SizedBox(
                  height: 100,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final users = snapshot.data ?? [];
              if (users.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No user accounts registered for this hospital.'),
                );
              }
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: users.map((u) {
                    final role = u['role'] as String? ?? 'Staff';
                    final username = u['username'] as String? ?? '';
                    final fullName = u['full_name'] as String? ?? '';
                    final defaultPass = switch (role.toLowerCase()) {
                      'super admin' => 'superadmin@1234',
                      'admin' => 'admin@1234',
                      'doctor' => 'doctor@1234',
                      'nurse' => 'nurse@1234',
                      'staff' => 'staff@1234',
                      'receptionist' => 'reception@1234',
                      'pharmacist' => 'pharmacy@1234',
                      'lab technician' => 'lab@1234',
                      _ => '${role.toLowerCase()}@1234',
                    };
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundColor: Colors.blue.shade50,
                        child: Text(role.isNotEmpty ? role[0] : 'U',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12)),
                      ),
                      title: Text('$fullName ($username)',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      subtitle: Text('Role: $role • Pass: $defaultPass',
                          style: const TextStyle(fontSize: 11)),
                    );
                  }).toList(),
                ),
              );
            },
          ),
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
}

class _RejectRegistrationDialog extends StatefulWidget {
  const _RejectRegistrationDialog({required this.hospitalName});

  final String hospitalName;

  @override
  State<_RejectRegistrationDialog> createState() =>
      _RejectRegistrationDialogState();
}

class _RejectRegistrationDialogState extends State<_RejectRegistrationDialog> {
  final _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasReason = _reasonCtrl.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.cancel_outlined, color: Colors.red),
          Gap(8),
          Text('Confirm Rejection'),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Reject registration for "${widget.hospitalName}"? A mandatory reason is required.',
            ),
            const Gap(12),
            TextField(
              controller: _reasonCtrl,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Rejection Reason *',
                hintText: 'Enter the reason for rejecting this request',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: hasReason
              ? () => Navigator.pop(context, _reasonCtrl.text.trim())
              : null,
          child: const Text('Confirm Reject'),
        ),
      ],
    );
  }
}
