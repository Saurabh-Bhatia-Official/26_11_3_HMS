// lib/core/providers/hospital_name_provider.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

/// Provides all hospital identity details from the active hospital's scoped
/// `settings` rows.
final hospitalInfoProvider = FutureProvider<Map<String, String>>((ref) async {
  final tenant = ref.watch(activeTenantContextProvider);
  final fallbackName = tenant?.hospitalName?.trim();
  final defaultName = (fallbackName != null && fallbackName.isNotEmpty)
      ? fallbackName
      : 'CareSync';
  if (tenant == null || !TenantScope.isScopedHospitalKey(tenant.hospitalKey)) {
    return const {
      'name': 'CareSync',
      'address': '',
      'phone': '',
      'regNo': '',
      'gstNo': '',
      'email': '',
    };
  }

  final hospitalKey = tenant.hospitalKey;
  final guard = TenantLiveGuard(ref, hospitalKey);
  final db = ref.watch(appDatabaseProvider);
  final dao = db.settingsDao;

  final name = (await dao.getHospitalSetting(
        'hospital_name',
        hospitalKey: hospitalKey,
      ))
          ?.value ??
      defaultName;
  final address = (await dao.getHospitalSetting(
        'address',
        hospitalKey: hospitalKey,
      ))
          ?.value ??
      '';
  final phone = (await dao.getHospitalSetting(
        'phone',
        hospitalKey: hospitalKey,
      ))
          ?.value ??
      '';
  final regNo = (await dao.getHospitalSetting(
        'reg_no',
        hospitalKey: hospitalKey,
      ))
          ?.value ??
      '';
  final gstNo = (await dao.getHospitalSetting(
        'gst_no',
        hospitalKey: hospitalKey,
      ))
          ?.value ??
      '';
  final email = (await dao.getHospitalSetting(
        'email',
        hospitalKey: hospitalKey,
      ))
          ?.value ??
      '';

  guard.assertStillActive(
    'Discarded stale hospital info response after tenant switch.',
  );

  return {
    'name': name,
    'address': address,
    'phone': phone,
    'regNo': regNo,
    'gstNo': gstNo,
    'email': email,
  };
});

/// Provides the hospital name read from the active hospital's scoped `settings`.
///
/// Falls back to the active tenant's verified display name or `'CareSync'`
/// when no hospital context is active or no setting has been persisted yet.
final hospitalNameProvider = FutureProvider<String>((ref) async {
  final tenant = ref.watch(activeTenantContextProvider);
  final fallbackName = tenant?.hospitalName?.trim();
  final defaultName = (fallbackName != null && fallbackName.isNotEmpty)
      ? fallbackName
      : 'CareSync';
  if (tenant == null || !TenantScope.isScopedHospitalKey(tenant.hospitalKey)) {
    return 'CareSync';
  }

  final hospitalKey = tenant.hospitalKey;
  final guard = TenantLiveGuard(ref, hospitalKey);
  final db = ref.watch(appDatabaseProvider);
  final row = await db.settingsDao.getHospitalSetting(
    'hospital_name',
    hospitalKey: hospitalKey,
  );
  guard.assertStillActive(
    'Discarded stale hospital name response after tenant switch.',
  );
  return row?.value ?? defaultName;
});

/// Mutable notifier so the Settings screen can update the active hospital's
/// name immediately while isolating state across hospital switches and logouts.
final hospitalNameNotifierProvider =
    StateNotifierProvider<HospitalNameNotifier, String>((ref) {
  return HospitalNameNotifier(ref);
});

class HospitalNameNotifier extends StateNotifier<String> {
  HospitalNameNotifier(this._ref) : super('CareSync') {
    _loadForTenant(_ref.read(activeTenantContextProvider));
    _tenantSub = _ref.listen<TenantHospitalContext?>(
      activeTenantContextProvider,
      (_, next) => _loadForTenant(next),
    );
  }

  final Ref _ref;
  ProviderSubscription<TenantHospitalContext?>? _tenantSub;

  Future<void> _loadForTenant(TenantHospitalContext? tenant) async {
    if (tenant == null ||
        !TenantScope.isScopedHospitalKey(tenant.hospitalKey)) {
      if (mounted) state = 'CareSync';
      return;
    }

    final hospitalKey = tenant.hospitalKey;
    final guard = TenantRequestGuard(hospitalKey);
    final fallbackName = tenant.hospitalName?.trim();
    if (fallbackName != null && fallbackName.isNotEmpty && mounted) {
      state = fallbackName;
    }

    final db = _ref.read(appDatabaseProvider);
    final row = await db.settingsDao.getHospitalSetting(
      'hospital_name',
      hospitalKey: hospitalKey,
    );
    if (mounted && guard.isStillActive(_ref.read(activeHospitalKeyProvider))) {
      state = row?.value ??
          ((fallbackName != null && fallbackName.isNotEmpty)
              ? fallbackName
              : 'CareSync');
    }
  }

  Future<void> update(String name) async {
    final activeKey = _ref.read(activeHospitalKeyProvider);
    final scopedKey = TenantScope.requireScopedHospitalKey(activeKey);
    state = name;
    final db = _ref.read(appDatabaseProvider);
    await db.settingsDao.upsertHospitalSetting(
      'hospital_name',
      name,
      hospitalKey: scopedKey,
    );
    _ref.invalidate(hospitalNameProvider);
    _ref.invalidate(hospitalInfoProvider);
  }

  @override
  void dispose() {
    _tenantSub?.close();
    super.dispose();
  }
}

final remoteCurrentHospitalProvider =
    FutureProvider<HospitalModel?>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user?.isHospitalScopedRemote != true || user?.backendRole == 'STAFF') {
    return null;
  }

  final profile = await ref.watch(backendApiClientProvider).currentHospital();
  final hospitalId =
      profile['hospitalId']?.toString() ?? user?.publicHospitalId ?? '';
  return HospitalModel(
    id: 0,
    uuid: profile['hospitalUuid']?.toString() ??
        user?.hospitalUuid ??
        'backend-${user?.id}',
    name: profile['name']?.toString() ?? user?.hospitalName ?? 'Hospital',
    code: profile['code']?.toString() ?? hospitalId,
    type: profile['type']?.toString() ?? '',
    address: profile['address']?.toString() ?? '',
    phone: profile['phone']?.toString() ?? '',
    email: profile['email']?.toString() ?? '',
    status: profile['status']?.toString() ?? 'APPROVED',
  );
});

/// Provides hospitals visible to the current session.
final allHospitalsProvider = FutureProvider<List<HospitalModel>>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user?.isHospitalScopedRemote == true && user?.backendRole != 'STAFF') {
    final hospital = await ref.watch(remoteCurrentHospitalProvider.future);
    return hospital == null ? const [] : [hospital];
  }

  final db = ref.watch(appDatabaseProvider);
  return db.hmsDao.getAllHospitals();
});

/// Active hospital state for multi-hospital switching.
final activeHospitalProvider =
    StateNotifierProvider<ActiveHospitalNotifier, HospitalModel?>((ref) {
  return ActiveHospitalNotifier(ref);
});

class ActiveHospitalNotifier extends StateNotifier<HospitalModel?> {
  ActiveHospitalNotifier(this._ref) : super(null) {
    _load();
  }

  final Ref _ref;

  Future<void> _load() async {
    final db = _ref.read(appDatabaseProvider);
    final hospitals = await db.hmsDao.getAllHospitals();
    if (hospitals.isNotEmpty && mounted) {
      final activeIdStr = await db.getSetting('active_hospital_id');
      final activeId = int.tryParse(activeIdStr ?? '1') ?? 1;
      final selected = hospitals.firstWhere(
        (h) => h.id == activeId,
        orElse: () => hospitals.first,
      );
      state = selected;
    }
  }

  Future<void> switchHospital(HospitalModel hospital) async {
    state = hospital;
    final db = _ref.read(appDatabaseProvider);
    await db.saveSetting('active_hospital_id', hospital.id.toString());
    final targetKey = TenantHospitalContext.local(
      hospital.id,
      hospitalName: hospital.name,
    ).hospitalKey;
    await db.settingsDao.upsertHospitalSetting(
      'hospital_name',
      hospital.name,
      hospitalKey: targetKey,
    );
  }
}
