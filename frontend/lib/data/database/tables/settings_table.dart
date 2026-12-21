import 'package:drift/drift.dart';

/// Settings / configuration key-value store.
@DataClassName('SettingRow')
class Settings extends Table {
  @override
  String get tableName => 'settings';

  IntColumn get id => integer().autoIncrement()();

  /// Empty string `''` for app-global settings, canonical hospital key for
  /// tenant-scoped settings, or `NULL` for quarantined legacy entries.
  TextColumn get hospitalKey => text().nullable()();

  /// Setting key scoped by `(hospital_key, key)`.
  TextColumn get key => text().withLength(min: 1, max: 100)();

  TextColumn get value => text()();

  TextColumn get updatedAt => text()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {hospitalKey, key},
      ];
}
