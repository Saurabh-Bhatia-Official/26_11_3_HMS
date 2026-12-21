import 'package:drift/drift.dart';
import 'package:hospital_management/data/database/database_backup_stub.dart'
    if (dart.library.io) 'package:hospital_management/data/database/database_backup_io.dart';

/// Diagnostic summary returned after executing the v4 -> v5 migration.
class V5MigrationReport {
  const V5MigrationReport({
    required this.fromVersion,
    required this.backupPath,
    required this.soleUnambiguousHospitalKey,
    required this.preRowCounts,
    required this.postRowCounts,
    required this.quarantinedCounts,
    required this.integrityCheckPassed,
    required this.foreignKeyCheckPassed,
  });

  final int fromVersion;
  final String? backupPath;
  final String? soleUnambiguousHospitalKey;
  final Map<String, int> preRowCounts;
  final Map<String, int> postRowCounts;
  final Map<String, int> quarantinedCounts;
  final bool integrityCheckPassed;
  final bool foreignKeyCheckPassed;
}

/// Idempotent, transaction-safe v4 -> v5 multi-tenant database migration.
///
/// Safeguards enforced:
/// 1. Never blindly assigns legacy records to a default hospital ID.
/// 2. Never infers ownership from names, phone numbers, emails, or UHIDs.
/// 3. Attributes records ONLY via explicit hospital IDs, exact integer/UUID
///    primary-key foreign keys, or a verified unambiguous single-hospital DB.
/// 4. Quarantines uncertain records using `hospital_key IS NULL` and marks
///    quarantined outbox rows so they are never automatically replayed.
/// 5. Preserves 100% of existing rows and verifies row counts, SQLite integrity,
///    foreign keys, columns, and scoped composite unique indexes.
class DatabaseMigrationV5 {
  static const List<String> _trackedTables = [
    'patients',
    'patient_allergies',
    'settings',
    'patient_sync_states',
    'patient_sync_outbox',
    'staff',
    'beds',
    'appointments',
    'opd_visits',
    'ipd_admissions',
    'lab_orders',
    'medicines',
    'medicine_batches',
    'invoices',
    'audit_logs',
    'suppliers',
    'purchases',
    'stock_adjustments',
    'hospitals',
    'sync_outbox',
    'opd_sync_mappings',
    'app_users',
  ];

  static const List<String> _globalSettingsKeys = [
    'active_hospital_id',
    'backend_api_url',
    'last_login',
    'admin_password_hash',
    'theme_mode',
    'locale',
    'auto_lock_minutes',
  ];

  static Future<V5MigrationReport> upgrade(
    DatabaseConnectionUser db, {
    required int fromVersion,
    bool createBackup = true,
  }) async {
    final existingTables = await _listExistingTables(db);
    final preRowCounts = await _snapshotRowCounts(db, existingTables);

    String? backupPath;
    if (createBackup) {
      backupPath = await _createRecoverableBackup(db, fromVersion: fromVersion);
    }

    // 1. Add nullable `hospital_key` column cleanly where missing.
    for (final table in const [
      'patients',
      'patient_allergies',
      'patient_sync_outbox',
      'patient_sync_states',
      'settings',
      'staff',
      'beds',
      'appointments',
      'opd_visits',
      'ipd_admissions',
      'lab_orders',
      'medicines',
      'medicine_batches',
      'invoices',
      'audit_logs',
      'suppliers',
      'purchases',
      'stock_adjustments',
      'sync_outbox',
      'opd_sync_mappings',
    ]) {
      if (existingTables.contains(table)) {
        await _ensureColumn(db, table, 'hospital_key', 'TEXT');
      }
    }

    // 2. Determine whether this is an unambiguous single local hospital DB.
    final validLocalHospitalIds =
        await _readValidHospitalIds(db, existingTables);
    final soleHospitalKey = await _detectSoleUnambiguousLocalHospitalKey(
      db,
      existingTables: existingTables,
    );

    // 3. Deterministic attribution (strictly unambiguous links only).
    await _attributeRecords(
      db,
      existingTables: existingTables,
      validLocalHospitalIds: validLocalHospitalIds,
      soleHospitalKey: soleHospitalKey,
    );

    // 4. Transactional table rebuilds to replace global UNIQUE constraints
    //    with hospital-scoped composite unique indexes.
    if (existingTables.contains('settings')) {
      await _rebuildSettingsTable(db);
    }
    if (existingTables.contains('patient_sync_states')) {
      await _rebuildPatientSyncStatesTable(db);
    }
    if (existingTables.contains('beds')) {
      await _rebuildBedsTable(db);
    }
    if (existingTables.contains('opd_visits')) {
      await _rebuildOpdVisitsTable(db);
    }
    if (existingTables.contains('lab_orders')) {
      await _rebuildLabOrdersTable(db);
    }
    if (existingTables.contains('invoices')) {
      await _rebuildInvoicesTable(db);
    }
    if (existingTables.contains('opd_sync_mappings')) {
      await _rebuildOpdSyncMappingsTable(db);
    }
    if (existingTables.contains('ipd_admissions')) {
      await db.customStatement('DROP INDEX IF EXISTS idx_ipd_admissions_uuid');
    }

    // 5. Create hospital-scoped query and composite unique indexes.
    await createV5Indexes(db, existingTables: existingTables);

    // 6. Post-migration verification inside the transaction (auto-rollbacks on throw).
    final postRowCounts = await _snapshotRowCounts(db, existingTables);
    for (final entry in preRowCounts.entries) {
      final after = postRowCounts[entry.key];
      if (after != entry.value) {
        throw StateError(
          'Migration row-count verification failed for ${entry.key}: '
          'expected ${entry.value}, found $after.',
        );
      }
    }

    final integrityPassed = await _verifyIntegrity(db);
    if (!integrityPassed) {
      throw StateError(
          'PRAGMA integrity_check failed after v4 -> v5 migration.');
    }

    final fkPassed = await _verifyForeignKeys(db);
    if (!fkPassed) {
      throw StateError(
          'PRAGMA foreign_key_check failed after v4 -> v5 migration.');
    }

    await _verifySchemaColumnsAndIndexes(db, existingTables);

    final quarantinedCounts = await _countQuarantinedRows(db, existingTables);

    return V5MigrationReport(
      fromVersion: fromVersion,
      backupPath: backupPath,
      soleUnambiguousHospitalKey: soleHospitalKey,
      preRowCounts: preRowCounts,
      postRowCounts: postRowCounts,
      quarantinedCounts: quarantinedCounts,
      integrityCheckPassed: integrityPassed,
      foreignKeyCheckPassed: fkPassed,
    );
  }

  /// Creates all v5 hospital-scoped indexes for tables that exist in the DB.
  /// Safe and idempotent for both fresh `onCreate` and `onUpgrade`.
  static Future<void> createV5Indexes(
    DatabaseConnectionUser db, {
    Set<String>? existingTables,
  }) async {
    final tables = existingTables ?? await _listExistingTables(db);

    if (tables.contains('patients')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_patients_hospital_key '
        'ON patients(hospital_key)',
      );
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_patients_hospital_uhid '
        'ON patients(hospital_key, uhid)',
      );
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_patients_hospital_uuid '
        'ON patients(hospital_key, uuid)',
      );
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_patients_hospital_name '
        'ON patients(hospital_key, name)',
      );
    }

    if (tables.contains('patient_allergies')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_patient_allergies_hospital_patient '
        'ON patient_allergies(hospital_key, patient_id)',
      );
    }

    if (tables.contains('settings')) {
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_settings_hospital_key '
        'ON settings(hospital_key, key) WHERE hospital_key IS NOT NULL',
      );
    }

    if (tables.contains('patient_sync_states')) {
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_patient_sync_states_hospital_uuid '
        'ON patient_sync_states(hospital_key, patient_uuid) '
        'WHERE hospital_key IS NOT NULL',
      );
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_patient_sync_states_uuid '
        'ON patient_sync_states(patient_uuid)',
      );
    }

    if (tables.contains('patient_sync_outbox')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS patient_sync_outbox_hospital_order_idx '
        'ON patient_sync_outbox(hospital_key, state, created_at, operation_id)',
      );
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS patient_sync_outbox_hospital_patient_idx '
        'ON patient_sync_outbox(hospital_key, patient_uuid, state)',
      );
    }

    if (tables.contains('staff')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_staff_hospital_key ON staff(hospital_key)',
      );
    }

    if (tables.contains('beds')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_beds_hospital_key ON beds(hospital_key)',
      );
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_beds_hospital_bed_no '
        'ON beds(hospital_key, bed_no) WHERE hospital_key IS NOT NULL',
      );
    }

    if (tables.contains('appointments')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_appointments_hospital_key '
        'ON appointments(hospital_key)',
      );
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_appointments_hospital_date '
        'ON appointments(hospital_key, date)',
      );
    }

    if (tables.contains('opd_visits')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_opd_visits_hospital_key '
        'ON opd_visits(hospital_key)',
      );
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_opd_visits_hospital_appointment_id '
        'ON opd_visits(hospital_key, appointment_id) '
        'WHERE hospital_key IS NOT NULL AND appointment_id IS NOT NULL',
      );
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_opd_visits_hospital_uuid '
        'ON opd_visits(hospital_key, uuid) '
        'WHERE hospital_key IS NOT NULL AND uuid IS NOT NULL',
      );
    }

    if (tables.contains('ipd_admissions')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_ipd_admissions_hospital_key '
        'ON ipd_admissions(hospital_key)',
      );
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_ipd_admissions_hospital_uuid '
        'ON ipd_admissions(hospital_key, uuid) '
        'WHERE hospital_key IS NOT NULL AND uuid IS NOT NULL',
      );
    }

    if (tables.contains('lab_orders')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_lab_orders_hospital_key '
        'ON lab_orders(hospital_key)',
      );
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_lab_orders_hospital_order_no '
        'ON lab_orders(hospital_key, order_no) WHERE hospital_key IS NOT NULL',
      );
    }

    if (tables.contains('medicines')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicines_hospital_key '
        'ON medicines(hospital_key)',
      );
    }

    if (tables.contains('medicine_batches')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicine_batches_hospital_med '
        'ON medicine_batches(hospital_key, medicine_id)',
      );
    }

    if (tables.contains('invoices')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_invoices_hospital_key '
        'ON invoices(hospital_key)',
      );
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_invoices_hospital_invoice_no '
        'ON invoices(hospital_key, invoice_no) WHERE hospital_key IS NOT NULL',
      );
    }

    if (tables.contains('audit_logs')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_audit_logs_hospital_key '
        'ON audit_logs(hospital_key)',
      );
    }

    if (tables.contains('suppliers')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_suppliers_hospital_key '
        'ON suppliers(hospital_key)',
      );
    }

    if (tables.contains('purchases')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_purchases_hospital_key '
        'ON purchases(hospital_key)',
      );
    }

    if (tables.contains('stock_adjustments')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_stock_adjustments_hospital_key '
        'ON stock_adjustments(hospital_key)',
      );
    }

    if (tables.contains('sync_outbox')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_sync_outbox_hospital_status '
        'ON sync_outbox(hospital_key, status, created_at)',
      );
    }

    if (tables.contains('opd_sync_mappings')) {
      await db.customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_opd_sync_mappings_hospital_uuid '
        'ON opd_sync_mappings(hospital_key, local_visit_uuid) '
        'WHERE hospital_key IS NOT NULL',
      );
    }
  }

  static Future<Set<String>> _listExistingTables(
      DatabaseConnectionUser db) async {
    final rows = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
        )
        .get();
    return rows.map((r) => r.data['name'] as String).toSet();
  }

  static Future<Map<String, int>> _snapshotRowCounts(
    DatabaseConnectionUser db,
    Set<String> existingTables,
  ) async {
    final counts = <String, int>{};
    for (final table in _trackedTables) {
      if (!existingTables.contains(table)) continue;
      final row =
          await db.customSelect('SELECT COUNT(*) AS c FROM $table').getSingle();
      counts[table] = (row.data['c'] as num).toInt();
    }
    return counts;
  }

  static Future<String?> _createRecoverableBackup(
    DatabaseConnectionUser db, {
    required int fromVersion,
  }) async {
    final rows = await db.customSelect('PRAGMA database_list').get();
    for (final row in rows) {
      if (row.data['name'] == 'main') {
        final filePath = row.data['file']?.toString() ?? '';
        if (filePath.isNotEmpty) {
          return backupSqliteFileForUpgrade(filePath, fromVersion: fromVersion);
        }
      }
    }
    return null;
  }

  static Future<void> _ensureColumn(
    DatabaseConnectionUser db,
    String table,
    String columnName,
    String sqlType,
  ) async {
    final cols = await _columnNames(db, table);
    if (!cols.contains(columnName)) {
      await db.customStatement(
        'ALTER TABLE $table ADD COLUMN $columnName $sqlType',
      );
    }
  }

  static Future<Set<String>> _columnNames(
    DatabaseConnectionUser db,
    String table,
  ) async {
    final rows = await db.customSelect('PRAGMA table_info($table)').get();
    return rows.map((r) => r.data['name'] as String).toSet();
  }

  static Future<Set<int>> _readValidHospitalIds(
    DatabaseConnectionUser db,
    Set<String> existingTables,
  ) async {
    if (!existingTables.contains('hospitals')) return const <int>{};
    final rows = await db.customSelect('SELECT id FROM hospitals').get();
    return rows
        .map((r) => (r.data['id'] as num?)?.toInt())
        .whereType<int>()
        .toSet();
  }

  static Future<String?> _detectSoleUnambiguousLocalHospitalKey(
    DatabaseConnectionUser db, {
    required Set<String> existingTables,
  }) async {
    if (!existingTables.contains('hospitals')) return null;

    final hospitals =
        await db.customSelect('SELECT id, name FROM hospitals').get();
    if (hospitals.length != 1) {
      return null;
    }

    final soleId = (hospitals.first.data['id'] as num?)?.toInt();
    final soleName = (hospitals.first.data['name'] as String?)?.trim() ?? '';
    if (soleId == null || soleId < 0) {
      return null;
    }

    // Conflict check 1: app_users references any other non-null hospital_id.
    if (existingTables.contains('app_users')) {
      final userHospRows = await db
          .customSelect(
            'SELECT DISTINCT hospital_id FROM app_users '
            'WHERE hospital_id IS NOT NULL AND is_deleted = 0',
          )
          .get();
      for (final r in userHospRows) {
        final id = (r.data['hospital_id'] as num?)?.toInt();
        if (id != null && id != soleId) return null;
      }
    }

    // Conflict check 2: patients references any other non-null hospital_id.
    if (existingTables.contains('patients')) {
      final patientHospRows = await db
          .customSelect(
            'SELECT DISTINCT hospital_id FROM patients '
            'WHERE hospital_id IS NOT NULL',
          )
          .get();
      for (final r in patientHospRows) {
        final id = (r.data['hospital_id'] as num?)?.toInt();
        if (id != null && id != soleId) return null;
      }
    }

    // Conflict check 3: settings active_hospital_id disagrees with soleId, or
    // sync tables + mismatched hospital_name indicate remote-synced tenant rows.
    if (existingTables.contains('settings')) {
      final activeRow = await db
          .customSelect(
            "SELECT value FROM settings WHERE key = 'active_hospital_id' LIMIT 1",
          )
          .getSingleOrNull();
      final activeStr = activeRow?.data['value']?.toString().trim();
      if (activeStr != null && activeStr.isNotEmpty) {
        final activeParsed = int.tryParse(activeStr);
        if (activeParsed == null || activeParsed != soleId) {
          return null;
        }
      }

      var hasSyncActivity = false;
      for (final syncTable in const [
        'patient_sync_states',
        'patient_sync_outbox',
        'sync_outbox',
        'opd_sync_mappings',
      ]) {
        if (!existingTables.contains(syncTable)) continue;
        final c = await db
            .customSelect('SELECT COUNT(*) AS c FROM $syncTable')
            .getSingle();
        if ((c.data['c'] as num).toInt() > 0) {
          hasSyncActivity = true;
          break;
        }
      }

      if (hasSyncActivity) {
        final nameRow = await db
            .customSelect(
              "SELECT value FROM settings WHERE key = 'hospital_name' LIMIT 1",
            )
            .getSingleOrNull();
        final settingName = nameRow?.data['value']?.toString().trim() ?? '';
        if (settingName.isNotEmpty &&
            settingName != 'CareSync' &&
            settingName != soleName) {
          return null;
        }
      }
    }

    return 'local_id:$soleId';
  }

  static Future<void> _attributeRecords(
    DatabaseConnectionUser db, {
    required Set<String> existingTables,
    required Set<int> validLocalHospitalIds,
    required String? soleHospitalKey,
  }) async {
    // 1. Patients: explicit hospital_id first; un-tagged only if sole unambiguous DB.
    if (existingTables.contains('patients')) {
      final patientRows = await db
          .customSelect(
            'SELECT id, hospital_id, hospital_key FROM patients',
          )
          .get();
      for (final row in patientRows) {
        final existingKey = row.data['hospital_key'] as String?;
        if (existingKey != null && existingKey.trim().isNotEmpty) continue;
        final id = (row.data['id'] as num).toInt();
        final hid = (row.data['hospital_id'] as num?)?.toInt();

        String? assignedKey;
        if (hid != null && hid >= 0) {
          if (!existingTables.contains('hospitals') ||
              validLocalHospitalIds.contains(hid)) {
            assignedKey = 'local_id:$hid';
          }
        } else if (soleHospitalKey != null) {
          assignedKey = soleHospitalKey;
        }

        if (assignedKey != null) {
          await db.customStatement(
            'UPDATE patients SET hospital_key = ? WHERE id = ?',
            [assignedKey, id],
          );
        }
      }
    }

    // 2. Patient allergies: inherit exact integer PK FK `patient_id -> patients.id`.
    if (existingTables.contains('patient_allergies') &&
        existingTables.contains('patients')) {
      await db.customStatement('''
        UPDATE patient_allergies
        SET hospital_key = (
          SELECT p.hospital_key
          FROM patients p
          WHERE p.id = patient_allergies.patient_id
        )
        WHERE hospital_key IS NULL
      ''');
    }

    // 3. Direct operational tables without unambiguous cross-hospital FKs in v4.
    // Attribution applies ONLY in a verified single-hospital database; otherwise
    // uncertain records remain quarantined with hospital_key IS NULL.
    if (soleHospitalKey != null) {
      for (final table in const [
        'staff',
        'beds',
        'appointments',
        'opd_visits',
        'ipd_admissions',
        'lab_orders',
        'medicines',
        'medicine_batches',
        'invoices',
        'audit_logs',
        'suppliers',
        'purchases',
        'stock_adjustments',
      ]) {
        if (!existingTables.contains(table)) continue;
        await db.customStatement(
          'UPDATE $table SET hospital_key = ? WHERE hospital_key IS NULL',
          [soleHospitalKey],
        );
      }
    } else {
      // Even in multi-hospital DBs, exact numeric/UUID PK links can still safely
      // inherit from an already-attributed parent row (if any).
      if (existingTables.contains('opd_visits') &&
          existingTables.contains('appointments')) {
        await db.customStatement('''
          UPDATE opd_visits
          SET hospital_key = (
            SELECT a.hospital_key
            FROM appointments a
            WHERE a.id = opd_visits.appointment_id
              AND a.hospital_key IS NOT NULL
          )
          WHERE hospital_key IS NULL AND appointment_id IS NOT NULL
        ''');
      }

      if (existingTables.contains('ipd_admissions') &&
          existingTables.contains('opd_visits')) {
        final opdCols = await _columnNames(db, 'opd_visits');
        final admCols = await _columnNames(db, 'ipd_admissions');
        if (opdCols.contains('uuid') && admCols.contains('visit_uuid')) {
          await db.customStatement('''
            UPDATE ipd_admissions
            SET hospital_key = (
              SELECT v.hospital_key
              FROM opd_visits v
              WHERE v.uuid = ipd_admissions.visit_uuid
                AND v.hospital_key IS NOT NULL
                AND (
                  SELECT COUNT(*) FROM opd_visits v2
                  WHERE v2.uuid = ipd_admissions.visit_uuid
                ) = 1
            )
            WHERE hospital_key IS NULL
              AND visit_uuid IS NOT NULL
              AND visit_uuid != ''
          ''');
        }
      }

      if (existingTables.contains('medicine_batches') &&
          existingTables.contains('medicines')) {
        await db.customStatement('''
          UPDATE medicine_batches
          SET hospital_key = (
            SELECT m.hospital_key
            FROM medicines m
            WHERE m.id = medicine_batches.medicine_id
              AND m.hospital_key IS NOT NULL
          )
          WHERE hospital_key IS NULL AND medicine_id IS NOT NULL
        ''');
      }

      if (existingTables.contains('stock_adjustments') &&
          existingTables.contains('medicines')) {
        await db.customStatement('''
          UPDATE stock_adjustments
          SET hospital_key = (
            SELECT m.hospital_key
            FROM medicines m
            WHERE m.id = stock_adjustments.medicine_id
              AND m.hospital_key IS NOT NULL
          )
          WHERE hospital_key IS NULL AND medicine_id IS NOT NULL
        ''');
      }

      if (existingTables.contains('purchases') &&
          existingTables.contains('suppliers')) {
        await db.customStatement('''
          UPDATE purchases
          SET hospital_key = (
            SELECT s.hospital_key
            FROM suppliers s
            WHERE s.id = purchases.supplier_id
              AND s.hospital_key IS NOT NULL
          )
          WHERE hospital_key IS NULL AND supplier_id > 0
        ''');
      }
    }

    // 4. Sync state & outbox tables (never automatically replay quarantined rows).
    if (existingTables.contains('patient_sync_states') &&
        existingTables.contains('patients')) {
      await db.customStatement('''
        UPDATE patient_sync_states
        SET hospital_key = (
          SELECT p.hospital_key
          FROM patients p
          WHERE p.uuid = patient_sync_states.patient_uuid
            AND p.hospital_key IS NOT NULL
            AND (
              SELECT COUNT(*) FROM patients p2
              WHERE p2.uuid = patient_sync_states.patient_uuid
            ) = 1
        )
        WHERE hospital_key IS NULL
      ''');
    }

    if (existingTables.contains('patient_sync_outbox')) {
      if (existingTables.contains('patients')) {
        await db.customStatement('''
          UPDATE patient_sync_outbox
          SET hospital_key = (
            SELECT p.hospital_key
            FROM patients p
            WHERE p.uuid = patient_sync_outbox.patient_uuid
              AND p.hospital_key IS NOT NULL
              AND (
                SELECT COUNT(*) FROM patients p2
                WHERE p2.uuid = patient_sync_outbox.patient_uuid
              ) = 1
          )
          WHERE hospital_key IS NULL
        ''');
      }
      await db.customStatement('''
        UPDATE patient_sync_outbox
        SET state = CASE
              WHEN state IN ('PENDING', 'BLOCKED_AUTH') THEN 'QUARANTINED'
              ELSE state
            END,
            last_error_code = COALESCE(last_error_code, 'QUARANTINED_TENANT_UNKNOWN_V5')
        WHERE hospital_key IS NULL
          AND state IN ('PENDING', 'BLOCKED_AUTH')
      ''');
    }

    if (existingTables.contains('opd_sync_mappings') &&
        existingTables.contains('opd_visits')) {
      final opdCols = await _columnNames(db, 'opd_visits');
      if (opdCols.contains('uuid')) {
        await db.customStatement('''
          UPDATE opd_sync_mappings
          SET hospital_key = (
            SELECT v.hospital_key
            FROM opd_visits v
            WHERE v.uuid = opd_sync_mappings.local_visit_uuid
              AND v.hospital_key IS NOT NULL
              AND (
                SELECT COUNT(*) FROM opd_visits v2
                WHERE v2.uuid = opd_sync_mappings.local_visit_uuid
              ) = 1
          )
          WHERE hospital_key IS NULL
        ''');
      }
    }

    if (existingTables.contains('sync_outbox')) {
      if (soleHospitalKey != null) {
        await db.customStatement(
          'UPDATE sync_outbox SET hospital_key = ? WHERE hospital_key IS NULL',
          [soleHospitalKey],
        );
      }
      await db.customStatement('''
        UPDATE sync_outbox
        SET status = CASE
              WHEN status IN ('pending', 'failed') THEN 'quarantined'
              ELSE status
            END,
            last_error = COALESCE(last_error, 'QUARANTINED_TENANT_UNKNOWN_V5')
        WHERE hospital_key IS NULL
          AND status IN ('pending', 'failed')
      ''');
    }

    // 5. Settings: global keys -> '', hospital keys -> soleHospitalKey or NULL.
    if (existingTables.contains('settings')) {
      final quotedGlobalKeys =
          _globalSettingsKeys.map((k) => "'$k'").join(', ');
      await db.customStatement('''
        UPDATE settings
        SET hospital_key = ''
        WHERE hospital_key IS NULL
          AND (
            key IN ($quotedGlobalKeys)
            OR key LIKE 'custom_user_%'
          )
      ''');
      if (soleHospitalKey != null) {
        await db.customStatement(
          'UPDATE settings SET hospital_key = ? WHERE hospital_key IS NULL',
          [soleHospitalKey],
        );
      }
    }
  }

  static Future<void> _rebuildSettingsTable(DatabaseConnectionUser db) async {
    await db.customStatement('DROP TABLE IF EXISTS settings_v5');
    await db.customStatement('''
      CREATE TABLE settings_v5 (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        key TEXT NOT NULL,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(hospital_key, key)
      )
    ''');
    await db.customStatement('''
      INSERT INTO settings_v5 (id, hospital_key, key, value, updated_at)
      SELECT id, hospital_key, key, value, updated_at FROM settings
    ''');
    await db.customStatement('DROP TABLE settings');
    await db.customStatement('ALTER TABLE settings_v5 RENAME TO settings');
  }

  static Future<void> _rebuildPatientSyncStatesTable(
    DatabaseConnectionUser db,
  ) async {
    await db.customStatement('DROP TABLE IF EXISTS patient_sync_states_v5');
    await db.customStatement('''
      CREATE TABLE patient_sync_states_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        patient_uuid TEXT NOT NULL,
        server_patient_id INTEGER,
        canonical_uhid TEXT,
        server_version INTEGER,
        server_status TEXT,
        sync_state TEXT NOT NULL DEFAULT 'PENDING',
        last_error_code TEXT,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.customStatement('''
      INSERT INTO patient_sync_states_v5 (
        hospital_key,
        patient_uuid,
        server_patient_id,
        canonical_uhid,
        server_version,
        server_status,
        sync_state,
        last_error_code,
        updated_at
      )
      SELECT
        hospital_key,
        patient_uuid,
        server_patient_id,
        canonical_uhid,
        server_version,
        server_status,
        sync_state,
        last_error_code,
        updated_at
      FROM patient_sync_states
    ''');
    await db.customStatement('DROP TABLE patient_sync_states');
    await db.customStatement(
      'ALTER TABLE patient_sync_states_v5 RENAME TO patient_sync_states',
    );
  }

  static Future<void> _rebuildBedsTable(DatabaseConnectionUser db) async {
    await db.customStatement('DROP TABLE IF EXISTS beds_v5');
    await db.customStatement('''
      CREATE TABLE beds_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        bed_no TEXT NOT NULL,
        ward TEXT NOT NULL,
        bed_type TEXT NOT NULL,
        tariff_paise INTEGER DEFAULT 0,
        status TEXT NOT NULL,
        patient_name TEXT,
        uhid TEXT,
        created_at TEXT
      )
    ''');
    await db.customStatement('''
      INSERT INTO beds_v5 (
        id, hospital_key, bed_no, ward, bed_type,
        tariff_paise, status, patient_name, uhid, created_at
      )
      SELECT
        id, hospital_key, bed_no, ward, bed_type,
        tariff_paise, status, patient_name, uhid, created_at
      FROM beds
    ''');
    await db.customStatement('DROP TABLE beds');
    await db.customStatement('ALTER TABLE beds_v5 RENAME TO beds');
  }

  static Future<void> _rebuildOpdVisitsTable(DatabaseConnectionUser db) async {
    final cols = await _columnNames(db, 'opd_visits');
    final apptExpr =
        cols.contains('appointment_id') ? 'appointment_id' : 'NULL';
    final uuidExpr = cols.contains('uuid') ? 'uuid' : 'NULL';

    await db.customStatement('DROP TABLE IF EXISTS opd_visits_v5');
    await db.customStatement('''
      CREATE TABLE opd_visits_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        appointment_id INTEGER,
        uuid TEXT,
        token_no TEXT,
        patient_name TEXT NOT NULL,
        uhid TEXT NOT NULL,
        doctor_name TEXT NOT NULL,
        department TEXT NOT NULL,
        age_gender TEXT,
        status TEXT NOT NULL,
        complaint TEXT,
        history TEXT,
        examination TEXT,
        diagnosis TEXT,
        advice TEXT,
        bp_sys TEXT,
        bp_dia TEXT,
        pulse TEXT,
        temp TEXT,
        spo2 TEXT,
        weight TEXT,
        height TEXT,
        medications_json TEXT,
        created_at TEXT
      )
    ''');
    await db.customStatement('''
      INSERT INTO opd_visits_v5 (
        id, hospital_key, appointment_id, uuid, token_no, patient_name, uhid,
        doctor_name, department, age_gender, status, complaint, history,
        examination, diagnosis, advice, bp_sys, bp_dia, pulse, temp, spo2,
        weight, height, medications_json, created_at
      )
      SELECT
        id, hospital_key, $apptExpr, $uuidExpr, token_no, patient_name, uhid,
        doctor_name, department, age_gender, status, complaint, history,
        examination, diagnosis, advice, bp_sys, bp_dia, pulse, temp, spo2,
        weight, height, medications_json, created_at
      FROM opd_visits
    ''');
    await db.customStatement('DROP TABLE opd_visits');
    await db.customStatement('ALTER TABLE opd_visits_v5 RENAME TO opd_visits');
  }

  static Future<void> _rebuildLabOrdersTable(DatabaseConnectionUser db) async {
    final cols = await _columnNames(db, 'lab_orders');
    final sampleCollectedExpr =
        cols.contains('sample_collected_at') ? 'sample_collected_at' : 'NULL';
    final resultDateExpr =
        cols.contains('result_date') ? 'result_date' : 'NULL';
    final notesExpr =
        cols.contains('technician_notes') ? 'technician_notes' : 'NULL';
    final patientIdExpr = cols.contains('patient_id') ? 'patient_id' : '0';
    final testIdExpr = cols.contains('test_id') ? 'test_id' : '0';
    final updatedAtExpr = cols.contains('updated_at') ? 'updated_at' : 'NULL';

    await db.customStatement('DROP TABLE IF EXISTS lab_orders_v5');
    await db.customStatement('''
      CREATE TABLE lab_orders_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        order_no TEXT NOT NULL,
        patient_name TEXT NOT NULL,
        uhid TEXT NOT NULL,
        test_name TEXT NOT NULL,
        doctor_name TEXT NOT NULL,
        sample_type TEXT,
        priority TEXT NOT NULL,
        status TEXT NOT NULL,
        ordered_at TEXT,
        params_json TEXT,
        sample_collected_at TEXT,
        result_date TEXT,
        technician_notes TEXT,
        patient_id INTEGER DEFAULT 0,
        test_id INTEGER DEFAULT 0,
        updated_at TEXT,
        created_at TEXT
      )
    ''');
    await db.customStatement('''
      INSERT INTO lab_orders_v5 (
        id, hospital_key, order_no, patient_name, uhid, test_name, doctor_name,
        sample_type, priority, status, ordered_at, params_json,
        sample_collected_at, result_date, technician_notes,
        patient_id, test_id, updated_at, created_at
      )
      SELECT
        id, hospital_key, order_no, patient_name, uhid, test_name, doctor_name,
        sample_type, priority, status, ordered_at, params_json,
        $sampleCollectedExpr, $resultDateExpr, $notesExpr,
        $patientIdExpr, $testIdExpr, $updatedAtExpr, created_at
      FROM lab_orders
    ''');
    await db.customStatement('DROP TABLE lab_orders');
    await db.customStatement('ALTER TABLE lab_orders_v5 RENAME TO lab_orders');
  }

  static Future<void> _rebuildInvoicesTable(DatabaseConnectionUser db) async {
    await db.customStatement('DROP TABLE IF EXISTS invoices_v5');
    await db.customStatement('''
      CREATE TABLE invoices_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        invoice_no TEXT NOT NULL,
        patient_name TEXT NOT NULL,
        uhid TEXT NOT NULL,
        bill_type TEXT NOT NULL,
        subtotal_paise INTEGER DEFAULT 0,
        tax_paise INTEGER DEFAULT 0,
        total_paise INTEGER DEFAULT 0,
        paid_paise INTEGER DEFAULT 0,
        due_paise INTEGER DEFAULT 0,
        payment_mode TEXT DEFAULT 'Cash',
        status TEXT NOT NULL,
        date_time TEXT NOT NULL,
        items_json TEXT,
        created_at TEXT
      )
    ''');
    await db.customStatement('''
      INSERT INTO invoices_v5 (
        id, hospital_key, invoice_no, patient_name, uhid, bill_type,
        subtotal_paise, tax_paise, total_paise, paid_paise, due_paise,
        payment_mode, status, date_time, items_json, created_at
      )
      SELECT
        id, hospital_key, invoice_no, patient_name, uhid, bill_type,
        subtotal_paise, tax_paise, total_paise, paid_paise, due_paise,
        payment_mode, status, date_time, items_json, created_at
      FROM invoices
    ''');
    await db.customStatement('DROP TABLE invoices');
    await db.customStatement('ALTER TABLE invoices_v5 RENAME TO invoices');
  }

  static Future<void> _rebuildOpdSyncMappingsTable(
    DatabaseConnectionUser db,
  ) async {
    await db.customStatement('DROP TABLE IF EXISTS opd_sync_mappings_v5');
    await db.customStatement('''
      CREATE TABLE opd_sync_mappings_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        local_visit_uuid TEXT NOT NULL,
        local_visit_id INTEGER NOT NULL,
        server_visit_id INTEGER NOT NULL,
        server_visit_uuid TEXT NOT NULL,
        acknowledged_at TEXT NOT NULL
      )
    ''');
    await db.customStatement('''
      INSERT INTO opd_sync_mappings_v5 (
        hospital_key,
        local_visit_uuid,
        local_visit_id,
        server_visit_id,
        server_visit_uuid,
        acknowledged_at
      )
      SELECT
        hospital_key,
        local_visit_uuid,
        local_visit_id,
        server_visit_id,
        server_visit_uuid,
        acknowledged_at
      FROM opd_sync_mappings
    ''');
    await db.customStatement('DROP TABLE opd_sync_mappings');
    await db.customStatement(
      'ALTER TABLE opd_sync_mappings_v5 RENAME TO opd_sync_mappings',
    );
  }

  static Future<bool> _verifyIntegrity(DatabaseConnectionUser db) async {
    final rows = await db.customSelect('PRAGMA integrity_check').get();
    if (rows.length != 1) return false;
    final val = rows.single.data.values.first?.toString().trim().toLowerCase();
    return val == 'ok';
  }

  static Future<bool> _verifyForeignKeys(DatabaseConnectionUser db) async {
    final rows = await db.customSelect('PRAGMA foreign_key_check').get();
    return rows.isEmpty;
  }

  static Future<void> _verifySchemaColumnsAndIndexes(
    DatabaseConnectionUser db,
    Set<String> existingTables,
  ) async {
    const expectedHospitalScopedTables = [
      'patients',
      'patient_allergies',
      'settings',
      'patient_sync_states',
      'patient_sync_outbox',
      'staff',
      'beds',
      'appointments',
      'opd_visits',
      'ipd_admissions',
      'lab_orders',
      'medicines',
      'medicine_batches',
      'invoices',
      'audit_logs',
      'suppliers',
      'purchases',
      'stock_adjustments',
      'sync_outbox',
      'opd_sync_mappings',
    ];

    for (final table in expectedHospitalScopedTables) {
      if (!existingTables.contains(table)) continue;
      final cols = await _columnNames(db, table);
      if (!cols.contains('hospital_key')) {
        throw StateError(
          'Missing required hospital_key column on $table after v5 migration.',
        );
      }
    }

    const expectedIndexes = <String, List<String>>{
      'settings': ['idx_settings_hospital_key'],
      'patient_sync_states': ['idx_patient_sync_states_hospital_uuid'],
      'beds': ['idx_beds_hospital_bed_no'],
      'opd_visits': [
        'idx_opd_visits_hospital_appointment_id',
        'idx_opd_visits_hospital_uuid',
      ],
      'ipd_admissions': ['idx_ipd_admissions_hospital_uuid'],
      'lab_orders': ['idx_lab_orders_hospital_order_no'],
      'invoices': ['idx_invoices_hospital_invoice_no'],
      'opd_sync_mappings': ['idx_opd_sync_mappings_hospital_uuid'],
    };

    for (final entry in expectedIndexes.entries) {
      if (!existingTables.contains(entry.key)) continue;
      final indexRows =
          await db.customSelect('PRAGMA index_list(${entry.key})').get();
      final indexNames = indexRows.map((r) => r.data['name'] as String).toSet();
      for (final expected in entry.value) {
        if (!indexNames.contains(expected)) {
          throw StateError(
            'Missing required v5 index $expected on ${entry.key}.',
          );
        }
      }
    }
  }

  static Future<Map<String, int>> _countQuarantinedRows(
    DatabaseConnectionUser db,
    Set<String> existingTables,
  ) async {
    final result = <String, int>{};
    for (final table in const [
      'patients',
      'patient_allergies',
      'settings',
      'patient_sync_states',
      'patient_sync_outbox',
      'staff',
      'beds',
      'appointments',
      'opd_visits',
      'ipd_admissions',
      'lab_orders',
      'medicines',
      'medicine_batches',
      'invoices',
      'audit_logs',
      'suppliers',
      'purchases',
      'stock_adjustments',
      'sync_outbox',
      'opd_sync_mappings',
    ]) {
      if (!existingTables.contains(table)) continue;
      final row = await db
          .customSelect(
            'SELECT COUNT(*) AS c FROM $table WHERE hospital_key IS NULL',
          )
          .getSingle();
      final count = (row.data['c'] as num).toInt();
      if (count > 0) {
        result[table] = count;
      }
    }
    return result;
  }
}
