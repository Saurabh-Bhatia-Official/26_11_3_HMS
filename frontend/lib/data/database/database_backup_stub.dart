/// Stub pre-migration backup helper for platforms without `dart:io` (Web).
String? backupSqliteFileForUpgrade(String dbPath, {required int fromVersion}) =>
    null;
