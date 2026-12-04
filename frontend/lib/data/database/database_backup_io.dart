import 'dart:io';

/// Copies the SQLite file (and `-wal` / `-shm` sidecar files if present) to a
/// recoverable timestamped backup path next to the database file prior to
/// applying schema upgrades.
///
/// Returns the backup file path, or `null` if [dbPath] is empty (`:memory:`)
/// or does not exist on disk.
String? backupSqliteFileForUpgrade(String dbPath, {required int fromVersion}) {
  final trimmed = dbPath.trim();
  if (trimmed.isEmpty) return null;

  final sourceFile = File(trimmed);
  if (!sourceFile.existsSync()) return null;

  final sourceLength = sourceFile.lengthSync();
  if (sourceLength <= 0) return null;

  final stamp = DateTime.now()
      .toUtc()
      .toIso8601String()
      .replaceAll(':', '-')
      .replaceAll('.', '-');
  final backupPath = '$trimmed.v${fromVersion}_pre_v5_$stamp.bak';

  final copied = sourceFile.copySync(backupPath);
  if (!copied.existsSync() || copied.lengthSync() != sourceLength) {
    throw StateError(
      'Failed to create verifiable pre-migration backup at $backupPath',
    );
  }

  for (final suffix in const ['-wal', '-shm']) {
    final sidecar = File('$trimmed$suffix');
    if (sidecar.existsSync()) {
      sidecar.copySync('$backupPath$suffix');
    }
  }

  return backupPath;
}
