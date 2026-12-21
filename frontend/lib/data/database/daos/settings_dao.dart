import 'package:drift/drift.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/tables/settings_table.dart';

part 'settings_dao.g.dart';

@DriftAccessor(tables: [Settings])
class SettingsDao extends DatabaseAccessor<AppDatabase>
    with _$SettingsDaoMixin {
  SettingsDao(super.db);

  static const Set<String> _globalSettingKeys = {
    'active_hospital_id',
    'backend_api_url',
    'last_login',
    'theme_mode',
    'locale',
    'auto_lock_time',
    'auto_lock_minutes',
    'admin_password_hash',
  };

  /// Returns `true` strictly for device/app-global settings stored under
  /// `hospital_key = ''` rather than per-hospital records.
  static bool isGlobalSettingKey(String key) =>
      _globalSettingKeys.contains(key) || key.startsWith('custom_user_');

  Future<SettingRow?> getGlobalSetting(String key) {
    if (!isGlobalSettingKey(key)) {
      throw ArgumentError.value(
        key,
        'key',
        'Setting "$key" is hospital-specific and cannot be read globally.',
      );
    }
    return _getForScope(key, TenantScope.globalSettingsKey);
  }

  Future<void> upsertGlobalSetting(String key, String value) {
    if (!isGlobalSettingKey(key)) {
      throw ArgumentError.value(
        key,
        'key',
        'Setting "$key" is hospital-specific and cannot be saved globally.',
      );
    }
    return _upsertForScope(key, value, TenantScope.globalSettingsKey);
  }

  Future<SettingRow?> getHospitalSetting(
    String key, {
    required String hospitalKey,
  }) {
    if (isGlobalSettingKey(key)) {
      throw ArgumentError.value(
        key,
        'key',
        'Global setting "$key" cannot be queried under a hospital key.',
      );
    }
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    return _getForScope(key, scopedKey);
  }

  Future<void> upsertHospitalSetting(
    String key,
    String value, {
    required String hospitalKey,
  }) {
    if (isGlobalSettingKey(key)) {
      throw ArgumentError.value(
        key,
        'key',
        'Global setting "$key" cannot be stored under a hospital key.',
      );
    }
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    return _upsertForScope(key, value, scopedKey);
  }

  Future<List<SettingRow>> getAllHospitalSettings({
    required String hospitalKey,
  }) {
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    return (select(settings)
          ..where((t) => t.hospitalKey.equals(scopedKey))
          ..orderBy([(t) => OrderingTerm.asc(t.key)]))
        .get();
  }

  Future<void> deleteHospitalSetting(
    String key, {
    required String hospitalKey,
  }) async {
    if (isGlobalSettingKey(key)) {
      throw ArgumentError.value(
        key,
        'key',
        'Global setting "$key" cannot be deleted via hospital-scoped API.',
      );
    }
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    await (delete(settings)
          ..where((t) => t.hospitalKey.equals(scopedKey) & t.key.equals(key)))
        .go();
  }

  /// Routes global keys to `hospital_key = ''` and requires a valid scoped
  /// `hospitalKey` (or bound `db.activeHospitalKey`) for hospital settings.
  /// Never defaults a hospital-specific setting to `''`.
  Future<SettingRow?> getSetting(String key, {String? hospitalKey}) {
    if (isGlobalSettingKey(key)) {
      if (hospitalKey != null && hospitalKey != TenantScope.globalSettingsKey) {
        throw ArgumentError.value(
          hospitalKey,
          'hospitalKey',
          'Global setting "$key" cannot be scoped to "$hospitalKey".',
        );
      }
      return getGlobalSetting(key);
    }
    final scopedKey = TenantScope.requireScopedHospitalKey(
      hospitalKey ?? db.activeHospitalKey,
    );
    return getHospitalSetting(key, hospitalKey: scopedKey);
  }

  /// Routes global keys to `hospital_key = ''` and requires a valid scoped
  /// `hospitalKey` (or bound `db.activeHospitalKey`) for hospital settings.
  /// Never defaults a hospital-specific setting to `''`.
  Future<void> upsertSetting(
    String key,
    String value, {
    String? hospitalKey,
  }) {
    if (isGlobalSettingKey(key)) {
      if (hospitalKey != null && hospitalKey != TenantScope.globalSettingsKey) {
        throw ArgumentError.value(
          hospitalKey,
          'hospitalKey',
          'Global setting "$key" cannot be scoped to "$hospitalKey".',
        );
      }
      return upsertGlobalSetting(key, value);
    }
    final scopedKey = TenantScope.requireScopedHospitalKey(
      hospitalKey ?? db.activeHospitalKey,
    );
    return upsertHospitalSetting(key, value, hospitalKey: scopedKey);
  }

  Future<SettingRow?> _getForScope(String key, String scopeKey) =>
      (select(settings)
            ..where((t) => t.hospitalKey.equals(scopeKey) & t.key.equals(key)))
          .getSingleOrNull();

  Future<void> _upsertForScope(
    String key,
    String value,
    String scopeKey,
  ) async {
    final now = DateTime.now().toIso8601String();
    final existing = await (select(settings)
          ..where((t) => t.hospitalKey.equals(scopeKey) & t.key.equals(key)))
        .getSingleOrNull();
    if (existing != null) {
      await (update(settings)
            ..where(
              (t) => t.hospitalKey.equals(scopeKey) & t.key.equals(key),
            ))
          .write(
        SettingsCompanion(
          value: Value(value),
          updatedAt: Value(now),
        ),
      );
    } else {
      await into(settings).insert(
        SettingsCompanion(
          hospitalKey: Value(scopeKey),
          key: Value(key),
          value: Value(value),
          updatedAt: Value(now),
        ),
      );
    }
  }
}
