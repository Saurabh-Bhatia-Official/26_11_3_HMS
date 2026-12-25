import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/database_migration_v5.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:uuid/uuid.dart';

List<String> _hashPasswordsBatch(List<String> passwords) =>
    passwords.map(createPasswordHash).toList(growable: false);

/// Database Access Object for Hospital Management System core modules.
///
/// Uses direct SQLite operations via Drift to provide persistent storage
/// across desktop sessions without hardcoded mock data.
class HmsDao {
  HmsDao(this.db);
  final AppDatabase db;

  String _esc(String? s) {
    if (s == null) return '';
    return s.replaceAll("'", "''");
  }

  String _requireHospitalKey([String? explicitKey]) =>
      TenantScope.requireScopedHospitalKey(
        explicitKey ?? db.activeHospitalKey,
      );

  /// Ensure all tables exist in SQLite and populate seed data if tables are empty.
  Future<void> initTablesAndSeed() async {
    // 1. Staff Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS staff (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        uuid TEXT,
        name TEXT NOT NULL,
        role TEXT NOT NULL,
        reg_no TEXT,
        department TEXT,
        phone TEXT,
        email TEXT,
        consultation_fee INTEGER DEFAULT 0,
        status TEXT DEFAULT 'Active',
        qualification TEXT,
        server_id INTEGER,
        department_id INTEGER,
        created_at TEXT,
        updated_at TEXT
      );
    ''');
    try {
      await db
          .customStatement('ALTER TABLE staff ADD COLUMN qualification TEXT;');
    } catch (_) {}
    try {
      await db.customStatement('ALTER TABLE staff ADD COLUMN updated_at TEXT;');
    } catch (_) {}
    try {
      await db
          .customStatement('ALTER TABLE staff ADD COLUMN server_id INTEGER;');
    } catch (_) {}
    try {
      await db.customStatement(
          'ALTER TABLE staff ADD COLUMN department_id INTEGER;');
    } catch (_) {}

    // 2. Beds Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS beds (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        bed_no TEXT NOT NULL,
        ward TEXT NOT NULL,
        ward_id INTEGER,
        room_id INTEGER,
        room_no TEXT,
        floor INTEGER DEFAULT 0,
        bed_type TEXT NOT NULL,
        tariff_paise INTEGER DEFAULT 0,
        status TEXT NOT NULL,
        patient_name TEXT,
        uhid TEXT,
        created_at TEXT
      );
    ''');

    // Keep the selected backend room reference on each locally cached bed.
    // These are remote facility IDs, not local SQLite foreign keys.
    final bedColumns = await db.customSelect('PRAGMA table_info(beds)').get();
    final existingBedColumns = bedColumns
        .map((row) => row.data['name'] as String?)
        .whereType<String>()
        .toSet();
    if (!existingBedColumns.contains('room_id')) {
      await db.customStatement('ALTER TABLE beds ADD COLUMN room_id INTEGER');
    }
    if (!existingBedColumns.contains('room_no')) {
      await db.customStatement('ALTER TABLE beds ADD COLUMN room_no TEXT');
    }
    if (!existingBedColumns.contains('ward_id')) {
      await db.customStatement('ALTER TABLE beds ADD COLUMN ward_id INTEGER');
    }
    if (!existingBedColumns.contains('floor')) {
      await db.customStatement(
          'ALTER TABLE beds ADD COLUMN floor INTEGER DEFAULT 0');
    }
    if (!existingBedColumns.contains('server_id')) {
      await db.customStatement('ALTER TABLE beds ADD COLUMN server_id INTEGER');
    }
    if (!existingBedColumns.contains('server_ward_id')) {
      await db.customStatement(
          'ALTER TABLE beds ADD COLUMN server_ward_id INTEGER');
    }
    if (!existingBedColumns.contains('server_room_id')) {
      await db.customStatement(
          'ALTER TABLE beds ADD COLUMN server_room_id INTEGER');
    }

    // 2a. Wards Table (offline-first local persistence + remote cache)
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS wards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        server_id INTEGER,
        uuid TEXT,
        name TEXT NOT NULL,
        ward_code TEXT NOT NULL,
        description TEXT DEFAULT '',
        is_active INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        created_at TEXT,
        updated_at TEXT
      );
    ''');
    await db.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_wards_hospital_code
      ON wards(hospital_key, ward_code)
      WHERE hospital_key IS NOT NULL;
    ''');

    // 2b. Rooms Table (offline-first local persistence + remote cache)
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS rooms (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        server_id INTEGER,
        uuid TEXT,
        ward_id INTEGER NOT NULL,
        server_ward_id INTEGER,
        ward_name TEXT DEFAULT '',
        room_no TEXT NOT NULL,
        room_type TEXT NOT NULL DEFAULT 'General',
        floor TEXT DEFAULT '',
        description TEXT DEFAULT '',
        is_active INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        created_at TEXT,
        updated_at TEXT
      );
    ''');
    await db.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_rooms_hospital_ward_no
      ON rooms(hospital_key, ward_id, room_no)
      WHERE hospital_key IS NOT NULL;
    ''');

    // 3. Appointments Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS appointments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        uuid TEXT,
        patient_uuid TEXT,
        doctor_uuid TEXT,
        starts_at TEXT,
        token_no TEXT,
        patient_name TEXT NOT NULL,
        uhid TEXT NOT NULL,
        doctor_name TEXT NOT NULL,
        department TEXT NOT NULL,
        date TEXT NOT NULL,
        time_slot TEXT NOT NULL,
        status TEXT NOT NULL,
        visit_type TEXT NOT NULL,
        notes TEXT,
        created_at TEXT
      );
    ''');
    final appointmentColumns =
        await db.customSelect('PRAGMA table_info(appointments)').get();
    final existingApptCols = appointmentColumns
        .map((r) => r.data['name'] as String?)
        .whereType<String>()
        .toSet();
    for (final col in const [
      'uuid',
      'patient_uuid',
      'doctor_uuid',
      'starts_at'
    ]) {
      if (!existingApptCols.contains(col)) {
        await db
            .customStatement('ALTER TABLE appointments ADD COLUMN $col TEXT;');
      }
    }

    // 4. OPD Visits Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS opd_visits (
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
      );
    ''');

    final opdVisitColumns =
        await db.customSelect('PRAGMA table_info(opd_visits)').get();
    if (!opdVisitColumns.any(
      (column) => column.data['name'] == 'appointment_id',
    )) {
      await db.customStatement(
        'ALTER TABLE opd_visits ADD COLUMN appointment_id INTEGER;',
      );
    }
    if (!opdVisitColumns.any((column) => column.data['name'] == 'uuid')) {
      await db.customStatement('ALTER TABLE opd_visits ADD COLUMN uuid TEXT;');
    }
    final missingOpdVisitUuids = await db
        .customSelect(
          "SELECT id FROM opd_visits WHERE uuid IS NULL OR uuid = ''",
        )
        .get();
    for (final row in missingOpdVisitUuids) {
      await db.customStatement(
        "UPDATE opd_visits SET uuid = '${const Uuid().v4()}' WHERE id = ${row.data['id']}",
      );
    }

    // 5. IPD Admissions Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS ipd_admissions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        uuid TEXT,
        visit_uuid TEXT,
        patient_name TEXT NOT NULL,
        uhid TEXT NOT NULL,
        ward TEXT NOT NULL,
        bed_no TEXT NOT NULL,
        doctor_name TEXT NOT NULL,
        admit_date TEXT NOT NULL,
        days INTEGER DEFAULT 1,
        diagnosis TEXT,
        status TEXT NOT NULL,
        deposit_paise INTEGER DEFAULT 0,
        notes_json TEXT,
        medications_json TEXT,
        discharge_info_json TEXT,
        created_at TEXT
      );
    ''');
    final admissionColumns =
        await db.customSelect('PRAGMA table_info(ipd_admissions)').get();
    if (db.schemaVersion >= 4 &&
        !admissionColumns
            .any((column) => column.data['name'] == 'discharge_info_json')) {
      await db.customStatement(
        'ALTER TABLE ipd_admissions ADD COLUMN discharge_info_json TEXT;',
      );
    }
    if (!admissionColumns.any((column) => column.data['name'] == 'uuid')) {
      await db
          .customStatement('ALTER TABLE ipd_admissions ADD COLUMN uuid TEXT;');
    }
    if (!admissionColumns
        .any((column) => column.data['name'] == 'visit_uuid')) {
      await db.customStatement(
          'ALTER TABLE ipd_admissions ADD COLUMN visit_uuid TEXT;');
    }
    if (!admissionColumns
        .any((column) => column.data['name'] == 'admission_number')) {
      await db.customStatement(
          'ALTER TABLE ipd_admissions ADD COLUMN admission_number TEXT;');
    }
    if (!admissionColumns.any((column) => column.data['name'] == 'room_no')) {
      await db.customStatement(
          'ALTER TABLE ipd_admissions ADD COLUMN room_no TEXT;');
    }
    if (!admissionColumns
        .any((column) => column.data['name'] == 'payable_amount_paise')) {
      await db.customStatement(
          'ALTER TABLE ipd_admissions ADD COLUMN payable_amount_paise INTEGER DEFAULT 0;');
    }
    final missingAdmissionUuids = await db
        .customSelect(
          "SELECT id FROM ipd_admissions WHERE uuid IS NULL OR uuid = ''",
        )
        .get();
    for (final row in missingAdmissionUuids) {
      await db.customStatement(
        "UPDATE ipd_admissions SET uuid = '${const Uuid().v4()}' WHERE id = ${row.data['id']}",
      );
    }

    // 6. Lab Orders Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS lab_orders (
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
      );
    ''');

    final labColumns =
        await db.customSelect('PRAGMA table_info(lab_orders)').get();
    if (!labColumns.any((col) => col.data['name'] == 'result_date')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN result_date TEXT;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'sample_collected_at')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN sample_collected_at TEXT;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'technician_notes')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN technician_notes TEXT;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'patient_id')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN patient_id INTEGER DEFAULT 0;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'test_id')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN test_id INTEGER DEFAULT 0;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'updated_at')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN updated_at TEXT;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'server_id')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN server_id INTEGER;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'uuid')) {
      await db.customStatement('ALTER TABLE lab_orders ADD COLUMN uuid TEXT;');
    }
    if (!labColumns.any((col) => col.data['name'] == 'patient_uuid')) {
      await db.customStatement(
          'ALTER TABLE lab_orders ADD COLUMN patient_uuid TEXT;');
    }

    // 7. Medicines Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS medicines (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        name TEXT NOT NULL,
        generic_name TEXT,
        category TEXT,
        stock_qty INTEGER DEFAULT 0,
        reorder_level INTEGER DEFAULT 10,
        unit TEXT DEFAULT 'Tablet',
        supplier TEXT,
        uuid TEXT,
        form TEXT,
        strength TEXT,
        manufacturer TEXT,
        tax_rate_pct REAL DEFAULT 0.0,
        hsn_code TEXT,
        rack_location TEXT,
        mrp_paise INTEGER DEFAULT 0,
        created_at TEXT,
        updated_at TEXT
      );
    ''');
    try {
      await db.customStatement('ALTER TABLE medicines ADD COLUMN uuid TEXT;');
    } catch (_) {}
    try {
      await db.customStatement('ALTER TABLE medicines ADD COLUMN form TEXT;');
    } catch (_) {}
    try {
      await db
          .customStatement('ALTER TABLE medicines ADD COLUMN strength TEXT;');
    } catch (_) {}
    try {
      await db.customStatement(
          'ALTER TABLE medicines ADD COLUMN manufacturer TEXT;');
    } catch (_) {}
    try {
      await db.customStatement(
          'ALTER TABLE medicines ADD COLUMN tax_rate_pct REAL DEFAULT 0.0;');
    } catch (_) {}
    try {
      await db
          .customStatement('ALTER TABLE medicines ADD COLUMN hsn_code TEXT;');
    } catch (_) {}
    try {
      await db.customStatement(
          'ALTER TABLE medicines ADD COLUMN rack_location TEXT;');
    } catch (_) {}
    try {
      await db.customStatement(
          'ALTER TABLE medicines ADD COLUMN mrp_paise INTEGER DEFAULT 0;');
    } catch (_) {}
    try {
      await db
          .customStatement('ALTER TABLE medicines ADD COLUMN updated_at TEXT;');
    } catch (_) {}
    try {
      await db.customStatement(
          'ALTER TABLE medicines ADD COLUMN server_id INTEGER;');
    } catch (_) {}

    // 8. Medicine Batches Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS medicine_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        server_id INTEGER,
        medicine_id INTEGER,
        medicine_name TEXT NOT NULL,
        batch_no TEXT NOT NULL,
        expiry_date TEXT NOT NULL,
        stock_qty INTEGER DEFAULT 0,
        mrp_paise INTEGER DEFAULT 0,
        cost_paise INTEGER DEFAULT 0,
        created_at TEXT
      );
    ''');
    try {
      await db.customStatement(
          'ALTER TABLE medicine_batches ADD COLUMN server_id INTEGER;');
    } catch (_) {}

    // 9. Invoices Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        server_id INTEGER,
        uuid TEXT,
        patient_uuid TEXT,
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
      );
    ''');
    final invColumns =
        await db.customSelect('PRAGMA table_info(invoices)').get();
    final existingInvCols = invColumns
        .map((r) => r.data['name'] as String?)
        .whereType<String>()
        .toSet();
    if (!existingInvCols.contains('server_id')) {
      await db.customStatement(
          'ALTER TABLE invoices ADD COLUMN server_id INTEGER;');
    }
    if (!existingInvCols.contains('uuid')) {
      await db.customStatement('ALTER TABLE invoices ADD COLUMN uuid TEXT;');
    }
    if (!existingInvCols.contains('patient_uuid')) {
      await db.customStatement(
          'ALTER TABLE invoices ADD COLUMN patient_uuid TEXT;');
    }

    // 10. Audit Logs Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        user_name TEXT NOT NULL,
        action TEXT NOT NULL,
        entity TEXT NOT NULL,
        details TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        created_at TEXT
      );
    ''');
    // Ensure legacy Drift-created audit_logs tables have the columns required
    // by insertAuditLog() and getAllAuditLogs() without dropping tamper-evidence
    // columns (prev_hash, hash) or existing rows.
    final auditCols =
        (await db.customSelect('PRAGMA table_info(audit_logs)').get())
            .map((r) => (r.data['name'] ?? '').toString().toLowerCase())
            .toSet();
    if (!auditCols.contains('hospital_key')) {
      await db.customStatement(
          'ALTER TABLE audit_logs ADD COLUMN hospital_key TEXT;');
    }
    if (!auditCols.contains('user_name')) {
      await db.customStatement(
          "ALTER TABLE audit_logs ADD COLUMN user_name TEXT NOT NULL DEFAULT 'system';");
    }
    if (!auditCols.contains('details')) {
      await db.customStatement(
          "ALTER TABLE audit_logs ADD COLUMN details TEXT NOT NULL DEFAULT '';");
    }
    if (!auditCols.contains('timestamp')) {
      await db.customStatement(
          "ALTER TABLE audit_logs ADD COLUMN timestamp TEXT NOT NULL DEFAULT '';");
    }

    // 11. Suppliers Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS suppliers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        uuid TEXT,
        name TEXT NOT NULL,
        contact_person TEXT,
        phone TEXT,
        email TEXT,
        address TEXT,
        gst_no TEXT,
        created_at TEXT,
        updated_at TEXT
      );
    ''');

    // 12. Purchases Table (Stock Inward / GRN)
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS purchases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        uuid TEXT,
        invoice_no TEXT NOT NULL,
        supplier_id INTEGER DEFAULT 0,
        supplier_name TEXT NOT NULL,
        invoice_date TEXT NOT NULL,
        total_amount_paise INTEGER DEFAULT 0,
        status TEXT DEFAULT 'received',
        items_json TEXT,
        created_at TEXT
      );
    ''');

    // 13. Stock Adjustments Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS stock_adjustments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        medicine_id INTEGER,
        medicine_name TEXT NOT NULL,
        batch_no TEXT NOT NULL,
        adjustment_qty INTEGER NOT NULL,
        reason TEXT NOT NULL,
        adjusted_by TEXT DEFAULT 'Pharmacist',
        adjusted_at TEXT NOT NULL
      );
    ''');

    // 14. Hospitals Table (Multi-Hospital Management for Super Admin)
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS hospitals (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL,
        name TEXT NOT NULL,
        code TEXT NOT NULL,
        type TEXT NOT NULL,
        address TEXT,
        phone TEXT,
        email TEXT,
        tax_id TEXT,
        status TEXT DEFAULT 'Active',
        created_at TEXT
      );
    ''');

    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_outbox (
        operation_id TEXT PRIMARY KEY,
        hospital_key TEXT,
        resource_type TEXT NOT NULL,
        method TEXT NOT NULL,
        path TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at TEXT NOT NULL,
        completed_at TEXT
      );
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS opd_sync_mappings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        hospital_key TEXT,
        local_visit_uuid TEXT NOT NULL,
        local_visit_id INTEGER NOT NULL,
        server_visit_id INTEGER NOT NULL,
        server_visit_uuid TEXT NOT NULL,
        acknowledged_at TEXT NOT NULL
      );
    ''');

    // 15. App Users Table (Authentication with per-hospital scoping)
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS app_users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL,
        username TEXT NOT NULL,
        full_name TEXT NOT NULL,
        role TEXT NOT NULL,
        email TEXT,
        password_hash TEXT NOT NULL,
        hospital_id INTEGER,
        hospital_name TEXT,
        is_deleted INTEGER DEFAULT 0,
        created_at TEXT,
        updated_at TEXT
      );
    ''');
    await db.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_app_users_username_hospital
      ON app_users(username, hospital_id)
      WHERE is_deleted = 0;
    ''');

    // Ensure v5 tenant indexes exist for newly initialized tables.
    await DatabaseMigrationV5.createV5Indexes(db);

    // Seed data if empty
    await _seedIfEmpty();
  }

  void Function()? onSyncEnqueued;

  Future<void> enqueueSyncOperation({
    required String operationId,
    required String resourceType,
    required String method,
    required String path,
    required String payloadJson,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      '''
      INSERT OR IGNORE INTO sync_outbox
        (operation_id, hospital_key, resource_type, method, path, payload_json, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        operationId,
        key,
        resourceType,
        method,
        path,
        payloadJson,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
    final hook = onSyncEnqueued;
    if (hook != null) {
      unawaited(Future.microtask(hook));
    }
  }

  Future<List<Map<String, dynamic>>> getPendingSyncOperations({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      '''
      SELECT operation_id, resource_type, method, path, payload_json, attempts
      FROM sync_outbox
      WHERE status = 'pending'
        AND hospital_key = ?
        AND hospital_key IS NOT NULL
        AND hospital_key != ''
      ORDER BY created_at ASC
      LIMIT 100
      ''',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((row) => row.data).toList();
  }

  Future<String?> getSyncOperationStatus(
    String operationId, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT status FROM sync_outbox WHERE operation_id = ? AND hospital_key = ? LIMIT 1',
      variables: [Variable<String>(operationId), Variable<String>(key)],
    ).get();
    return rows.isEmpty ? null : rows.first.data['status'] as String?;
  }

  /// True while any appointment-status mutation for this server UUID is
  /// pending or failed. A linked OPD visit must wait until all are acknowledged.
  Future<bool> hasUncompletedAppointmentStatusSync(
    String appointmentUuid, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      '''
      SELECT 1 FROM sync_outbox
      WHERE hospital_key = ?
        AND resource_type = 'appointment-status'
        AND path = ?
        AND status != 'completed'
      LIMIT 1
      ''',
      variables: [
        Variable<String>(key),
        Variable<String>('/api/v1/appointments/$appointmentUuid/status'),
      ],
    ).get();
    return rows.isNotEmpty;
  }

  Future<void> markSyncOperationComplete(
    String operationId, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      '''
      UPDATE sync_outbox
      SET status = 'completed', completed_at = ?, last_error = NULL
      WHERE operation_id = ? AND hospital_key = ?
      ''',
      [DateTime.now().toUtc().toIso8601String(), operationId, key],
    );
  }

  Future<void> saveOpdServerMapping({
    required String localVisitUuid,
    required int localVisitId,
    required int serverVisitId,
    required String serverVisitUuid,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      '''
      INSERT INTO opd_sync_mappings
        (hospital_key, local_visit_uuid, local_visit_id, server_visit_id, server_visit_uuid, acknowledged_at)
      VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(hospital_key, local_visit_uuid) WHERE hospital_key IS NOT NULL DO UPDATE SET
        server_visit_id = excluded.server_visit_id,
        server_visit_uuid = excluded.server_visit_uuid,
        acknowledged_at = excluded.acknowledged_at
      ''',
      [
        key,
        localVisitUuid,
        localVisitId,
        serverVisitId,
        serverVisitUuid,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  Future<Map<String, dynamic>?> getOpdServerMapping(
    String localVisitUuid, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM opd_sync_mappings WHERE local_visit_uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(localVisitUuid), Variable<String>(key)],
    ).get();
    return rows.isEmpty ? null : rows.first.data;
  }

  Future<void> markSyncOperationFailed(
    String operationId,
    String error, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      '''
      UPDATE sync_outbox
      SET status = 'failed', attempts = attempts + 1, last_error = ?
      WHERE operation_id = ? AND hospital_key = ?
      ''',
      [error, operationId, key],
    );
  }

  Future<int> getPendingSyncCount({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await db.customSelect(
      "SELECT count(*) as count FROM sync_outbox "
      "WHERE status = 'pending' AND hospital_key = ? "
      "AND hospital_key IS NOT NULL AND hospital_key != ''",
      variables: [Variable<String>(key)],
    ).getSingle();
    return (row.data['count'] as int?) ?? 0;
  }

  Future<int> getFailedSyncCount({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await db.customSelect(
      "SELECT count(*) as count FROM sync_outbox "
      "WHERE status = 'failed' AND hospital_key = ? "
      "AND hospital_key IS NOT NULL AND hospital_key != ''",
      variables: [Variable<String>(key)],
    ).getSingle();
    return (row.data['count'] as int?) ?? 0;
  }

  Future<void> retryAllFailedSyncOperations({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      "UPDATE sync_outbox SET status = 'pending' "
      "WHERE status = 'failed' AND hospital_key = ? "
      "AND hospital_key IS NOT NULL AND hospital_key != ''",
      [key],
    );
  }

  /// Auto-retry only transient failures in background sync. Conflicts,
  /// authorization failures, and invalid state transitions remain visible in
  /// the failed list until explicitly reconciled or manually retried.
  Future<void> retryTransientFailedSyncOperations({
    String? hospitalKey,
    int maxAttempts = 5,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      '''
      UPDATE sync_outbox
      SET status = 'pending'
      WHERE status = 'failed'
        AND hospital_key = ?
        AND hospital_key IS NOT NULL
        AND hospital_key != ''
        AND attempts < ?
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%sync conflict%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%reconcile it before retrying%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%only a doctor%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%invalid opd visit status transition%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%bed is not available%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%blocked cross-hospital%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%not permitted%'
        AND LOWER(COALESCE(last_error, '')) NOT LIKE '%forbidden%'
      ''',
      [key, maxAttempts],
    );
  }

  Future<void> _seedIfEmpty() async {
    final now = DateTime.now().toIso8601String();

    const defaultHospKey = 'local_id:1';

    // Hospitals Master if empty (Default Super Admin hospital & initial Hospital 1 settings)
    final hospRes = await db
        .customSelect('SELECT count(*) as count FROM hospitals')
        .getSingle();
    if ((hospRes.data['count'] as int) == 0) {
      await db.customStatement('''
        INSERT INTO hospitals (uuid, name, code, type, address, phone, email, tax_id, status, created_at)
        VALUES ('00000000-0000-0000-0000-000000000001', 'CareSync Central Hospital', 'CS-CENTRAL', 'Multispeciality Hospital', '100 Medical Center Blvd, Health City', '+91 98765 00000', 'central@caresync.health', 'GSTIN27AABCT3518Q1Z5', 'Active', '$now')
      ''');

      // Seed default Hospital 1 settings only on initial hospital creation
      // (never into global '', and never overwriting upgraded DBs).
      for (final entry in const {
        'uhid_prefix': 'UHID',
        'uhid_sequence': '0',
        'hospital_name': 'CareSync',
        'currency_symbol': '₹',
      }.entries) {
        final existing = await db.settingsDao
            .getHospitalSetting(entry.key, hospitalKey: defaultHospKey);
        if (existing == null) {
          await db.settingsDao.upsertHospitalSetting(
            entry.key,
            entry.value,
            hospitalKey: defaultHospKey,
          );
        }
      }
    }

    // System Audit Log if empty for default Hospital 1
    final auditRes = await db
        .customSelect('SELECT count(*) as count FROM audit_logs')
        .getSingle();
    if ((auditRes.data['count'] as int) == 0) {
      await db.customStatement(
        '''
        INSERT INTO audit_logs (hospital_key, user_name, action, entity, details, timestamp, created_at)
        VALUES (?, 'System', 'INITIALIZE', 'Hospital Database', 'Database initialized ready for clinical and administrative operations.', 'Just now', ?)
        ''',
        [defaultHospKey, now],
      );
    }
  }

  // ── Queries & Mutations ───────────────────────────────────────────────────

  // Staff
  Future<List<StaffModel>> getAllStaff({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM staff WHERE hospital_key = ? ORDER BY id ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => StaffModel.fromMap(r.data)).toList();
  }

  Future<void> insertStaff(
    StaffModel staff, {
    String? hospitalKey,
    bool enqueueSync = false,
    Map<String, dynamic>? syncPayload,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      await db.customStatement(
        '''
        INSERT INTO staff (hospital_key, uuid, server_id, department_id, name, role, reg_no, department, phone, email, consultation_fee, status, qualification, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key,
          staff.uuid,
          staff.serverId,
          staff.departmentId,
          staff.name,
          staff.role,
          staff.regNo,
          staff.department,
          staff.phone,
          staff.email,
          staff.feePaise,
          staff.status,
          staff.qualification,
          now,
          now,
        ],
      );
      await insertAuditLog(
        'admin',
        'CREATE',
        'Staff #${staff.name}',
        'Added staff member ${staff.name} (${staff.role})',
        hospitalKey: key,
      );
      if (enqueueSync && syncPayload != null) {
        final opId = staff.uuid.isNotEmpty
            ? 'staff_create_${staff.uuid}'
            : 'staff_create_${const Uuid().v4()}';
        await enqueueSyncOperation(
          operationId: opId,
          resourceType: 'staff',
          method: 'POST',
          path: '/api/staff',
          payloadJson: jsonEncode(syncPayload),
          hospitalKey: key,
        );
      }
    });
  }

  Future<void> upsertRemoteStaff(
    StaffModel staff, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final serverId = staff.serverId ?? (staff.id > 0 ? staff.id : null);
    await db.transaction(() async {
      List<QueryRow> existing = const [];
      if (staff.uuid.isNotEmpty) {
        existing = await db.customSelect(
          'SELECT id FROM staff WHERE hospital_key = ? AND uuid = ? LIMIT 1',
          variables: [Variable<String>(key), Variable<String>(staff.uuid)],
        ).get();
      }
      if (existing.isEmpty && serverId != null && serverId > 0) {
        existing = await db.customSelect(
          'SELECT id FROM staff WHERE hospital_key = ? AND (server_id = ? OR id = ?) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<int>(serverId),
          ],
        ).get();
      }
      if (existing.isNotEmpty) {
        final localId = (existing.first.data['id'] as num).toInt();
        await db.customUpdate(
          '''
          UPDATE staff SET
            uuid = ?,
            server_id = ?,
            department_id = ?,
            name = ?,
            role = ?,
            reg_no = ?,
            department = ?,
            phone = ?,
            email = ?,
            consultation_fee = ?,
            status = ?,
            qualification = ?,
            updated_at = ?
          WHERE id = ? AND hospital_key = ?
          ''',
          variables: [
            Variable<String>(staff.uuid),
            Variable<int>(serverId ?? localId),
            staff.departmentId != null
                ? Variable<int>(staff.departmentId!)
                : const Variable<int>(null),
            Variable<String>(staff.name),
            Variable<String>(staff.role),
            Variable<String>(staff.regNo),
            Variable<String>(staff.department),
            Variable<String>(staff.phone),
            Variable<String>(staff.email),
            Variable<int>(staff.feePaise),
            Variable<String>(staff.status),
            Variable<String>(staff.qualification),
            Variable<String>(
              staff.updatedAt.isNotEmpty ? staff.updatedAt : now,
            ),
            Variable<int>(localId),
            Variable<String>(key),
          ],
        );
      } else {
        await db.customStatement(
          '''
          INSERT INTO staff (hospital_key, uuid, server_id, department_id, name, role, reg_no, department, phone, email, consultation_fee, status, qualification, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            key,
            staff.uuid,
            serverId,
            staff.departmentId,
            staff.name,
            staff.role,
            staff.regNo,
            staff.department,
            staff.phone,
            staff.email,
            staff.feePaise,
            staff.status,
            staff.qualification,
            staff.createdAt.isNotEmpty ? staff.createdAt : now,
            staff.updatedAt.isNotEmpty ? staff.updatedAt : now,
          ],
        );
      }
    });
  }

  Future<void> syncRemoteStaffCache(
    List<StaffModel> remoteStaff, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      final remoteUuids =
          remoteStaff.map((s) => s.uuid).where((u) => u.isNotEmpty).toSet();
      final pendingStaffRows = await db.customSelect(
        "SELECT operation_id FROM sync_outbox WHERE hospital_key = ? AND status = 'pending' AND resource_type LIKE 'staff%'",
        variables: [Variable<String>(key)],
      ).get();
      final pendingUuids = pendingStaffRows
          .map((r) => r.data['operation_id']?.toString() ?? '')
          .where((op) => op.startsWith('staff_create_'))
          .map((op) => op.substring('staff_create_'.length))
          .toSet();

      final localRows = await db.customSelect(
        'SELECT id, uuid, server_id FROM staff WHERE hospital_key = ?',
        variables: [Variable<String>(key)],
      ).get();
      for (final row in localRows) {
        final localId = (row.data['id'] as num).toInt();
        final uuid = row.data['uuid']?.toString() ?? '';
        final serverId = (row.data['server_id'] as num?)?.toInt();
        final hasServerRecord =
            (uuid.isNotEmpty && remoteUuids.contains(uuid)) ||
                (serverId != null &&
                    remoteStaff.any((s) => s.effectiveServerId == serverId));
        if (!hasServerRecord && !pendingUuids.contains(uuid)) {
          await db.customUpdate(
            'DELETE FROM staff WHERE id = ? AND hospital_key = ?',
            variables: [Variable<int>(localId), Variable<String>(key)],
          );
        }
      }
      for (final item in remoteStaff) {
        await upsertRemoteStaff(item, hospitalKey: key);
      }
    });
  }

  Future<void> updateStaff(
    StaffModel staff, {
    String? hospitalKey,
    bool enqueueSync = false,
    Map<String, dynamic>? syncPayload,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final serverId = staff.serverId ?? (staff.id > 0 ? staff.id : null);
    await db.transaction(() async {
      final affected = await db.customUpdate(
        '''
        UPDATE staff SET
          name = ?,
          role = ?,
          reg_no = ?,
          department = ?,
          department_id = ?,
          phone = ?,
          email = ?,
          consultation_fee = ?,
          status = ?,
          qualification = ?,
          updated_at = ?
        WHERE hospital_key = ?
          AND (id = ? OR (? IS NOT NULL AND server_id = ?) OR (? <> '' AND uuid = ?))
        ''',
        variables: [
          Variable<String>(staff.name),
          Variable<String>(staff.role),
          Variable<String>(staff.regNo),
          Variable<String>(staff.department),
          staff.departmentId != null
              ? Variable<int>(staff.departmentId!)
              : const Variable<int>(null),
          Variable<String>(staff.phone),
          Variable<String>(staff.email),
          Variable<int>(staff.feePaise),
          Variable<String>(staff.status),
          Variable<String>(staff.qualification),
          Variable<String>(now),
          Variable<String>(key),
          Variable<int>(staff.id),
          serverId != null
              ? Variable<int>(serverId)
              : const Variable<int>(null),
          serverId != null
              ? Variable<int>(serverId)
              : const Variable<int>(null),
          Variable<String>(staff.uuid),
          Variable<String>(staff.uuid),
        ],
      );
      if (affected > 0) {
        await insertAuditLog(
          'admin',
          'UPDATE',
          'Staff #${staff.name}',
          'Updated staff profile for ${staff.name} (${staff.role})',
          hospitalKey: key,
        );
      }
      if (enqueueSync &&
          syncPayload != null &&
          serverId != null &&
          serverId > 0) {
        await enqueueSyncOperation(
          operationId: staff.uuid.isNotEmpty
              ? 'staff_update_${staff.uuid}'
              : 'staff_update_$serverId',
          resourceType: 'staff-update',
          method: 'PUT',
          path: '/api/staff/$serverId',
          payloadJson: jsonEncode(syncPayload),
          hospitalKey: key,
        );
      }
    });
  }

  Future<void> deleteStaff(
    int id,
    String name, {
    String? hospitalKey,
    String? uuid,
    int? serverId,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final effectiveUuid = uuid?.trim() ?? '';
    await db.transaction(() async {
      final affected = await db.customUpdate(
        '''
        DELETE FROM staff
        WHERE hospital_key = ?
          AND (id = ? OR (? IS NOT NULL AND server_id = ?) OR (? <> '' AND uuid = ?))
        ''',
        variables: [
          Variable<String>(key),
          Variable<int>(id),
          serverId != null
              ? Variable<int>(serverId)
              : const Variable<int>(null),
          serverId != null
              ? Variable<int>(serverId)
              : const Variable<int>(null),
          Variable<String>(effectiveUuid),
          Variable<String>(effectiveUuid),
        ],
      );
      if (affected > 0) {
        await insertAuditLog(
          'admin',
          'DELETE',
          'Staff #$name',
          'Removed staff member $name (ID #$id)',
          hospitalKey: key,
        );
      }
      final remoteId = serverId ?? (id > 0 ? id : null);
      if (enqueueSync && remoteId != null && remoteId > 0) {
        await enqueueSyncOperation(
          operationId: effectiveUuid.isNotEmpty
              ? 'staff_delete_$effectiveUuid'
              : 'staff_delete_$remoteId',
          resourceType: 'staff-delete',
          method: 'DELETE',
          path: '/api/staff/$remoteId',
          payloadJson: jsonEncode({'id': remoteId}),
          hospitalKey: key,
        );
      }
    });
  }

  Future<StaffModel?> getStaffById(int id, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM staff WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    ).get();
    if (rows.isEmpty) return null;
    return StaffModel.fromMap(rows.first.data);
  }

  // ── Wards & Rooms (Unified SQLite persistence + remote cache) ─────────────

  Future<List<WardModel>> getAllWards({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      '''
      SELECT w.*,
             (SELECT COUNT(*) FROM beds b WHERE b.hospital_key = w.hospital_key AND (b.ward_id = w.id OR (w.server_id IS NOT NULL AND b.server_ward_id = w.server_id) OR LOWER(b.ward) = LOWER(w.name))) AS total_beds,
             (SELECT COUNT(*) FROM beds b WHERE b.hospital_key = w.hospital_key AND LOWER(b.status) = 'occupied' AND (b.ward_id = w.id OR (w.server_id IS NOT NULL AND b.server_ward_id = w.server_id) OR LOWER(b.ward) = LOWER(w.name))) AS occupied_beds
      FROM wards w
      WHERE w.hospital_key = ?
      ORDER BY w.name ASC, w.id ASC
      ''',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => WardModel.fromMap(r.data)).toList();
  }

  Future<WardModel?> getWardById(int wardId, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM wards WHERE (id = ? OR server_id = ?) AND hospital_key = ? LIMIT 1',
      variables: [
        Variable<int>(wardId),
        Variable<int>(wardId),
        Variable<String>(key),
      ],
    ).get();
    return rows.isEmpty ? null : WardModel.fromMap(rows.first.data);
  }

  Future<WardModel> insertWard({
    required String name,
    required String wardCode,
    String description = '',
    bool isActive = true,
    int? serverId,
    String? uuid,
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toUtc().toIso8601String();
    final normName = name.trim();
    final normCode = wardCode.trim().toUpperCase();
    final normDesc = description.trim();
    final effectiveUuid =
        (uuid != null && uuid.isNotEmpty) ? uuid : const Uuid().v4();
    final syncStatus = enqueueSync ? 'pending' : 'synced';

    final existing = await db.customSelect(
      'SELECT id FROM wards WHERE hospital_key = ? AND (UPPER(ward_code) = ? OR LOWER(name) = LOWER(?)) LIMIT 1',
      variables: [
        Variable<String>(key),
        Variable<String>(normCode),
        Variable<String>(normName),
      ],
    ).get();
    if (existing.isNotEmpty) {
      throw StateError('A ward with this name or code already exists.');
    }

    final id = await db.customInsert(
      '''
      INSERT INTO wards (hospital_key, server_id, uuid, name, ward_code, description, is_active, sync_status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      variables: [
        Variable<String>(key),
        serverId != null ? Variable<int>(serverId) : const Variable<int>(null),
        Variable<String>(effectiveUuid),
        Variable<String>(normName),
        Variable<String>(normCode),
        Variable<String>(normDesc),
        Variable<int>(isActive ? 1 : 0),
        Variable<String>(syncStatus),
        Variable<String>(now),
        Variable<String>(now),
      ],
    );

    if (enqueueSync) {
      await enqueueSyncOperation(
        operationId: 'ward_create_$effectiveUuid',
        resourceType: 'ward-create',
        method: 'POST',
        path: '/api/v1/facilities/wards',
        payloadJson: jsonEncode({
          'localWardId': id,
          'uuid': effectiveUuid,
          'name': normName,
          'wardCode': normCode,
          'description': normDesc.isEmpty ? null : normDesc,
        }),
        hospitalKey: key,
      );
    }

    return WardModel(
      id: id,
      serverId: serverId,
      uuid: effectiveUuid,
      name: normName,
      wardCode: normCode,
      description: normDesc,
      isActive: isActive,
      syncStatus: syncStatus,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<WardModel> updateWard({
    required int wardId,
    required String name,
    required String wardCode,
    String description = '',
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final existing = await getWardById(wardId, hospitalKey: key);
    if (existing == null) {
      throw StateError('Ward not found.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final normName = name.trim();
    final normCode = wardCode.trim().toUpperCase();
    final normDesc = description.trim();
    final duplicate = await db.customSelect(
      'SELECT id FROM wards WHERE hospital_key = ? AND id != ? AND (UPPER(ward_code) = ? OR LOWER(name) = LOWER(?)) LIMIT 1',
      variables: [
        Variable<String>(key),
        Variable<int>(existing.id),
        Variable<String>(normCode),
        Variable<String>(normName),
      ],
    ).get();
    if (duplicate.isNotEmpty) {
      throw StateError('A ward with this name or code already exists.');
    }
    final syncStatus = enqueueSync ? 'pending' : existing.syncStatus;

    await db.customUpdate(
      '''
      UPDATE wards
      SET name = ?, ward_code = ?, description = ?, sync_status = ?, updated_at = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<String>(normName),
        Variable<String>(normCode),
        Variable<String>(normDesc),
        Variable<String>(syncStatus),
        Variable<String>(now),
        Variable<int>(existing.id),
        Variable<String>(key),
      ],
    );

    // Keep cached room/bed ward display names aligned.
    await db.customUpdate(
      'UPDATE rooms SET ward_name = ? WHERE ward_id = ? AND hospital_key = ?',
      variables: [
        Variable<String>(normName),
        Variable<int>(existing.id),
        Variable<String>(key),
      ],
    );
    await db.customUpdate(
      'UPDATE beds SET ward = ? WHERE ward_id = ? AND hospital_key = ?',
      variables: [
        Variable<String>(normName),
        Variable<int>(existing.id),
        Variable<String>(key),
      ],
    );

    if (enqueueSync) {
      final serverId = existing.serverId;
      await enqueueSyncOperation(
        operationId:
            'ward_update_${existing.id}_${DateTime.now().toUtc().microsecondsSinceEpoch}',
        resourceType: 'ward-update',
        method: 'PUT',
        path: serverId != null && serverId > 0
            ? '/api/v1/facilities/wards/$serverId'
            : '/api/v1/facilities/wards/resolve',
        payloadJson: jsonEncode({
          'localWardId': existing.id,
          'serverWardId': serverId,
          'wardCode': normCode,
          'name': normName,
          'description': normDesc.isEmpty ? null : normDesc,
        }),
        hospitalKey: key,
      );
    }

    return existing.copyWith(
      name: normName,
      wardCode: normCode,
      description: normDesc,
      syncStatus: syncStatus,
      updatedAt: now,
    );
  }

  Future<WardModel> setWardActive({
    required int wardId,
    required bool active,
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final existing = await getWardById(wardId, hospitalKey: key);
    if (existing == null) throw StateError('Ward not found.');
    final now = DateTime.now().toUtc().toIso8601String();
    final syncStatus = enqueueSync ? 'pending' : existing.syncStatus;

    await db.customUpdate(
      'UPDATE wards SET is_active = ?, sync_status = ?, updated_at = ? WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<int>(active ? 1 : 0),
        Variable<String>(syncStatus),
        Variable<String>(now),
        Variable<int>(existing.id),
        Variable<String>(key),
      ],
    );

    if (enqueueSync) {
      final serverId = existing.serverId;
      await enqueueSyncOperation(
        operationId:
            'ward_status_${existing.id}_${DateTime.now().toUtc().microsecondsSinceEpoch}',
        resourceType: 'ward-status',
        method: 'PATCH',
        path: serverId != null && serverId > 0
            ? '/api/v1/facilities/wards/$serverId/status'
            : '/api/v1/facilities/wards/resolve/status',
        payloadJson: jsonEncode({
          'localWardId': existing.id,
          'serverWardId': serverId,
          'wardCode': existing.wardCode,
          'active': active,
        }),
        hospitalKey: key,
      );
    }

    return existing.copyWith(
      isActive: active,
      syncStatus: syncStatus,
      updatedAt: now,
    );
  }

  Future<void> saveWardServerMapping({
    required int localWardId,
    required int serverWardId,
    String? uuid,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      await db.customUpdate(
        '''
        UPDATE wards
        SET server_id = ?, uuid = COALESCE(?, uuid), sync_status = 'synced', updated_at = ?
        WHERE id = ? AND hospital_key = ?
        ''',
        variables: [
          Variable<int>(serverWardId),
          uuid != null && uuid.isNotEmpty
              ? Variable<String>(uuid)
              : const Variable<String>(null),
          Variable<String>(DateTime.now().toUtc().toIso8601String()),
          Variable<int>(localWardId),
          Variable<String>(key),
        ],
      );
      await db.customUpdate(
        'UPDATE rooms SET server_ward_id = ? WHERE ward_id = ? AND hospital_key = ?',
        variables: [
          Variable<int>(serverWardId),
          Variable<int>(localWardId),
          Variable<String>(key),
        ],
      );
      await db.customUpdate(
        'UPDATE beds SET server_ward_id = ? WHERE ward_id = ? AND hospital_key = ?',
        variables: [
          Variable<int>(serverWardId),
          Variable<int>(localWardId),
          Variable<String>(key),
        ],
      );
    });
  }

  Future<void> upsertRemoteWardsCache(
    List<WardModel> wards, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction(() async {
      for (final ward in wards) {
        final serverId = ward.effectiveServerId;
        final existing = await db.customSelect(
          'SELECT id, sync_status FROM wards WHERE hospital_key = ? AND (server_id = ? OR UPPER(ward_code) = UPPER(?)) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<String>(ward.wardCode),
          ],
        ).get();
        if (existing.isEmpty) {
          await db.customInsert(
            '''
            INSERT INTO wards (hospital_key, server_id, uuid, name, ward_code, description, is_active, sync_status, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, 'synced', ?, ?)
            ''',
            variables: [
              Variable<String>(key),
              Variable<int>(serverId),
              Variable<String>(ward.uuid),
              Variable<String>(ward.name),
              Variable<String>(ward.wardCode.toUpperCase()),
              Variable<String>(ward.description),
              Variable<int>(ward.isActive ? 1 : 0),
              Variable<String>(
                  ward.createdAt.isNotEmpty ? ward.createdAt : now),
              Variable<String>(
                  ward.updatedAt.isNotEmpty ? ward.updatedAt : now),
            ],
          );
        } else {
          final localId = existing.first.data['id'] as int;
          final syncStatus = existing.first.data['sync_status'] as String?;
          // Never blindly overwrite a pending local edit with stale server data.
          if (syncStatus == 'pending') continue;
          await db.customUpdate(
            '''
            UPDATE wards
            SET server_id = ?, uuid = ?, name = ?, ward_code = ?, description = ?, is_active = ?, sync_status = 'synced', updated_at = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(serverId),
              Variable<String>(ward.uuid),
              Variable<String>(ward.name),
              Variable<String>(ward.wardCode.toUpperCase()),
              Variable<String>(ward.description),
              Variable<int>(ward.isActive ? 1 : 0),
              Variable<String>(
                  ward.updatedAt.isNotEmpty ? ward.updatedAt : now),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        }
      }
    });
  }

  Future<List<RoomModel>> getAllRooms({
    int? wardId,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = wardId == null
        ? await db.customSelect(
            '''
            SELECT r.*, COALESCE(NULLIF(r.ward_name, ''), w.name, '') AS resolved_ward_name
            FROM rooms r
            LEFT JOIN wards w ON (w.id = r.ward_id OR (r.server_ward_id IS NOT NULL AND w.server_id = r.server_ward_id)) AND w.hospital_key = r.hospital_key
            WHERE r.hospital_key = ?
            ORDER BY r.room_no ASC, r.id ASC
            ''',
            variables: [Variable<String>(key)],
          ).get()
        : await db.customSelect(
            '''
            SELECT r.*, COALESCE(NULLIF(r.ward_name, ''), w.name, '') AS resolved_ward_name
            FROM rooms r
            LEFT JOIN wards w ON (w.id = r.ward_id OR (r.server_ward_id IS NOT NULL AND w.server_id = r.server_ward_id)) AND w.hospital_key = r.hospital_key
            WHERE r.hospital_key = ? AND (r.ward_id = ? OR r.server_ward_id = ?)
            ORDER BY r.room_no ASC, r.id ASC
            ''',
            variables: [
              Variable<String>(key),
              Variable<int>(wardId),
              Variable<int>(wardId),
            ],
          ).get();
    return rows.map((r) {
      final map = Map<String, dynamic>.from(r.data);
      map['ward_name'] = map['resolved_ward_name'] ?? map['ward_name'] ?? '';
      return RoomModel.fromMap(map);
    }).toList();
  }

  Future<RoomModel?> getRoomById(int roomId, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM rooms WHERE (id = ? OR server_id = ?) AND hospital_key = ? LIMIT 1',
      variables: [
        Variable<int>(roomId),
        Variable<int>(roomId),
        Variable<String>(key),
      ],
    ).get();
    return rows.isEmpty ? null : RoomModel.fromMap(rows.first.data);
  }

  Future<RoomModel> insertRoom({
    required int wardId,
    required String roomNumber,
    required String roomType,
    String floor = '',
    String description = '',
    bool active = true,
    int? serverId,
    int? serverWardId,
    String? uuid,
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final ward = await getWardById(wardId, hospitalKey: key);
    if (ward == null) throw StateError('Selected ward was not found.');
    if (!ward.isActive) throw StateError('Selected ward is inactive.');

    final now = DateTime.now().toUtc().toIso8601String();
    final normNo = roomNumber.trim().toUpperCase();
    final normType = roomType.trim();
    final normFloor = floor.trim();
    final normDesc = description.trim();
    final effectiveUuid =
        (uuid != null && uuid.isNotEmpty) ? uuid : const Uuid().v4();
    final effectiveServerWardId = serverWardId ?? ward.serverId;
    final syncStatus = enqueueSync ? 'pending' : 'synced';

    final existing = await db.customSelect(
      'SELECT id FROM rooms WHERE hospital_key = ? AND ward_id = ? AND UPPER(room_no) = ? LIMIT 1',
      variables: [
        Variable<String>(key),
        Variable<int>(ward.id),
        Variable<String>(normNo),
      ],
    ).get();
    if (existing.isNotEmpty) {
      throw StateError('Room number already exists in this ward.');
    }

    final id = await db.customInsert(
      '''
      INSERT INTO rooms (hospital_key, server_id, uuid, ward_id, server_ward_id, ward_name, room_no, room_type, floor, description, is_active, sync_status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      variables: [
        Variable<String>(key),
        serverId != null ? Variable<int>(serverId) : const Variable<int>(null),
        Variable<String>(effectiveUuid),
        Variable<int>(ward.id),
        effectiveServerWardId != null
            ? Variable<int>(effectiveServerWardId)
            : const Variable<int>(null),
        Variable<String>(ward.name),
        Variable<String>(normNo),
        Variable<String>(normType),
        Variable<String>(normFloor),
        Variable<String>(normDesc),
        Variable<int>(active ? 1 : 0),
        Variable<String>(syncStatus),
        Variable<String>(now),
        Variable<String>(now),
      ],
    );

    if (enqueueSync) {
      await enqueueSyncOperation(
        operationId: 'room_create_$effectiveUuid',
        resourceType: 'room-create',
        method: 'POST',
        path: '/api/v1/facilities/rooms',
        payloadJson: jsonEncode({
          'localRoomId': id,
          'localWardId': ward.id,
          'serverWardId': effectiveServerWardId,
          'wardCode': ward.wardCode,
          'uuid': effectiveUuid,
          'roomNumber': normNo,
          'roomType': normType,
          'floor': normFloor.isEmpty ? null : normFloor,
          'description': normDesc.isEmpty ? null : normDesc,
        }),
        hospitalKey: key,
      );
    }

    return RoomModel(
      id: id,
      serverId: serverId,
      serverWardId: effectiveServerWardId,
      uuid: effectiveUuid,
      wardId: ward.id,
      wardName: ward.name,
      roomNumber: normNo,
      roomType: normType,
      floor: normFloor,
      description: normDesc,
      active: active,
      syncStatus: syncStatus,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<RoomModel> updateRoom({
    required int roomId,
    required int wardId,
    required String roomNumber,
    required String roomType,
    String floor = '',
    String description = '',
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final existing = await getRoomById(roomId, hospitalKey: key);
    if (existing == null) throw StateError('Room not found.');
    final ward = await getWardById(wardId, hospitalKey: key);
    if (ward == null) throw StateError('Selected ward was not found.');
    if (!ward.isActive) throw StateError('Selected ward is inactive.');

    final now = DateTime.now().toUtc().toIso8601String();
    final normNo = roomNumber.trim().toUpperCase();
    final normType = roomType.trim();
    final normFloor = floor.trim();
    final normDesc = description.trim();
    final duplicate = await db.customSelect(
      'SELECT id FROM rooms WHERE hospital_key = ? AND ward_id = ? AND UPPER(room_no) = ? AND id != ? LIMIT 1',
      variables: [
        Variable<String>(key),
        Variable<int>(ward.id),
        Variable<String>(normNo),
        Variable<int>(existing.id),
      ],
    ).get();
    if (duplicate.isNotEmpty) {
      throw StateError('Room number already exists in this ward.');
    }
    final syncStatus = enqueueSync ? 'pending' : existing.syncStatus;

    await db.customUpdate(
      '''
      UPDATE rooms
      SET ward_id = ?, server_ward_id = ?, ward_name = ?, room_no = ?, room_type = ?, floor = ?, description = ?, sync_status = ?, updated_at = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<int>(ward.id),
        ward.serverId != null
            ? Variable<int>(ward.serverId!)
            : const Variable<int>(null),
        Variable<String>(ward.name),
        Variable<String>(normNo),
        Variable<String>(normType),
        Variable<String>(normFloor),
        Variable<String>(normDesc),
        Variable<String>(syncStatus),
        Variable<String>(now),
        Variable<int>(existing.id),
        Variable<String>(key),
      ],
    );

    if (enqueueSync) {
      final serverId = existing.serverId;
      await enqueueSyncOperation(
        operationId:
            'room_update_${existing.id}_${DateTime.now().toUtc().microsecondsSinceEpoch}',
        resourceType: 'room-update',
        method: 'PUT',
        path: serverId != null && serverId > 0
            ? '/api/v1/facilities/rooms/$serverId'
            : '/api/v1/facilities/rooms/resolve',
        payloadJson: jsonEncode({
          'localRoomId': existing.id,
          'serverRoomId': serverId,
          'localWardId': ward.id,
          'serverWardId': ward.serverId,
          'wardCode': ward.wardCode,
          'roomNumber': normNo,
          'roomType': normType,
          'floor': normFloor.isEmpty ? null : normFloor,
          'description': normDesc.isEmpty ? null : normDesc,
        }),
        hospitalKey: key,
      );
    }

    return existing.copyWith(
      wardId: ward.id,
      wardName: ward.name,
      roomNumber: normNo,
      roomType: normType,
      floor: normFloor,
      description: normDesc,
      syncStatus: syncStatus,
      updatedAt: now,
    );
  }

  Future<RoomModel> setRoomActive({
    required int roomId,
    required bool active,
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final existing = await getRoomById(roomId, hospitalKey: key);
    if (existing == null) throw StateError('Room not found.');
    final now = DateTime.now().toUtc().toIso8601String();
    final syncStatus = enqueueSync ? 'pending' : existing.syncStatus;

    await db.customUpdate(
      'UPDATE rooms SET is_active = ?, sync_status = ?, updated_at = ? WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<int>(active ? 1 : 0),
        Variable<String>(syncStatus),
        Variable<String>(now),
        Variable<int>(existing.id),
        Variable<String>(key),
      ],
    );

    if (enqueueSync) {
      final serverId = existing.serverId;
      await enqueueSyncOperation(
        operationId:
            'room_status_${existing.id}_${DateTime.now().toUtc().microsecondsSinceEpoch}',
        resourceType: 'room-status',
        method: 'PATCH',
        path: serverId != null && serverId > 0
            ? '/api/v1/facilities/rooms/$serverId/status'
            : '/api/v1/facilities/rooms/resolve/status',
        payloadJson: jsonEncode({
          'localRoomId': existing.id,
          'serverRoomId': serverId,
          'localWardId': existing.wardId,
          'serverWardId': existing.serverWardId,
          'roomNumber': existing.roomNumber,
          'active': active,
        }),
        hospitalKey: key,
      );
    }

    return existing.copyWith(
      active: active,
      syncStatus: syncStatus,
      updatedAt: now,
    );
  }

  Future<void> saveRoomServerMapping({
    required int localRoomId,
    required int serverRoomId,
    int? serverWardId,
    String? uuid,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      await db.customUpdate(
        '''
        UPDATE rooms
        SET server_id = ?, server_ward_id = COALESCE(?, server_ward_id), uuid = COALESCE(?, uuid), sync_status = 'synced', updated_at = ?
        WHERE id = ? AND hospital_key = ?
        ''',
        variables: [
          Variable<int>(serverRoomId),
          serverWardId != null
              ? Variable<int>(serverWardId)
              : const Variable<int>(null),
          uuid != null && uuid.isNotEmpty
              ? Variable<String>(uuid)
              : const Variable<String>(null),
          Variable<String>(DateTime.now().toUtc().toIso8601String()),
          Variable<int>(localRoomId),
          Variable<String>(key),
        ],
      );
      await db.customUpdate(
        'UPDATE beds SET server_room_id = ?, server_ward_id = COALESCE(?, server_ward_id) WHERE room_id = ? AND hospital_key = ?',
        variables: [
          Variable<int>(serverRoomId),
          serverWardId != null
              ? Variable<int>(serverWardId)
              : const Variable<int>(null),
          Variable<int>(localRoomId),
          Variable<String>(key),
        ],
      );
    });
  }

  Future<void> upsertRemoteRoomsCache(
    List<RoomModel> rooms, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction(() async {
      for (final room in rooms) {
        final serverId = room.effectiveServerId;
        final serverWardId = room.wardId;
        // Resolve local ward row matching this remote ward ID so FKs stay linked.
        final wardRows = await db.customSelect(
          'SELECT id, name FROM wards WHERE hospital_key = ? AND server_id = ? LIMIT 1',
          variables: [Variable<String>(key), Variable<int>(serverWardId)],
        ).get();
        final localWardId = wardRows.isNotEmpty
            ? wardRows.first.data['id'] as int
            : serverWardId;
        final resolvedWardName = wardRows.isNotEmpty
            ? (wardRows.first.data['name'] as String? ?? room.wardName)
            : room.wardName;

        final existing = await db.customSelect(
          'SELECT id, sync_status FROM rooms WHERE hospital_key = ? AND (server_id = ? OR (ward_id = ? AND UPPER(room_no) = UPPER(?))) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<int>(localWardId),
            Variable<String>(room.roomNumber),
          ],
        ).get();
        if (existing.isEmpty) {
          await db.customInsert(
            '''
            INSERT INTO rooms (hospital_key, server_id, uuid, ward_id, server_ward_id, ward_name, room_no, room_type, floor, description, is_active, sync_status, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'synced', ?, ?)
            ''',
            variables: [
              Variable<String>(key),
              Variable<int>(serverId),
              Variable<String>(room.uuid),
              Variable<int>(localWardId),
              Variable<int>(serverWardId),
              Variable<String>(resolvedWardName),
              Variable<String>(room.roomNumber.toUpperCase()),
              Variable<String>(room.roomType),
              Variable<String>(room.floor),
              Variable<String>(room.description),
              Variable<int>(room.active ? 1 : 0),
              Variable<String>(
                  room.createdAt.isNotEmpty ? room.createdAt : now),
              Variable<String>(
                  room.updatedAt.isNotEmpty ? room.updatedAt : now),
            ],
          );
        } else {
          final localId = existing.first.data['id'] as int;
          final syncStatus = existing.first.data['sync_status'] as String?;
          if (syncStatus == 'pending') continue;
          await db.customUpdate(
            '''
            UPDATE rooms
            SET server_id = ?, uuid = ?, ward_id = ?, server_ward_id = ?, ward_name = ?, room_no = ?, room_type = ?, floor = ?, description = ?, is_active = ?, sync_status = 'synced', updated_at = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(serverId),
              Variable<String>(room.uuid),
              Variable<int>(localWardId),
              Variable<int>(serverWardId),
              Variable<String>(resolvedWardName),
              Variable<String>(room.roomNumber.toUpperCase()),
              Variable<String>(room.roomType),
              Variable<String>(room.floor),
              Variable<String>(room.description),
              Variable<int>(room.active ? 1 : 0),
              Variable<String>(
                  room.updatedAt.isNotEmpty ? room.updatedAt : now),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        }
      }
    });
  }

  // Beds
  Future<List<BedModel>> getAllBeds({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM beds WHERE hospital_key = ? ORDER BY id ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => BedModel.fromMap(r.data)).toList();
  }

  Future<int> insertBed(
    BedModel bed, {
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    return db.transaction(() async {
      final id = await db.customInsert(
        '''
        INSERT INTO beds (hospital_key, server_id, bed_no, ward, ward_id, room_id, room_no, floor, bed_type, tariff_paise, status, patient_name, uhid, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        variables: [
          Variable<String>(key),
          bed.serverId != null
              ? Variable<int>(bed.serverId!)
              : const Variable<int>(null),
          Variable<String>(bed.bedNo),
          Variable<String>(bed.ward),
          Variable<int>(bed.wardId),
          Variable<int>(bed.roomId),
          Variable<String>(bed.roomNo),
          Variable<int>(bed.floor),
          Variable<String>(bed.type),
          Variable<int>(bed.tariffPaise),
          Variable<String>(bed.status),
          bed.patientName != null
              ? Variable<String>(bed.patientName!)
              : const Variable<String>(null),
          bed.uhid != null
              ? Variable<String>(bed.uhid!)
              : const Variable<String>(null),
          Variable<String>(now),
        ],
      );
      await insertAuditLog(
        'admin',
        'CREATE',
        'Bed #${bed.bedNo}',
        'Added bed ${bed.bedNo} (${bed.ward} - ${bed.roomNo} - ${bed.type})',
        hospitalKey: key,
      );
      if (enqueueSync && bed.roomId > 0) {
        await enqueueSyncOperation(
          operationId: 'bed_create_${bed.roomId}_${bed.bedNo}',
          resourceType: 'bed-create',
          method: 'POST',
          path: '/api/v1/facilities/beds',
          payloadJson: jsonEncode({
            'localBedId': id,
            'localRoomId': bed.roomId,
            'localWardId': bed.wardId,
            'roomNo': bed.roomNo,
            'roomId': bed.roomId,
            'bedNo': bed.bedNo,
            'bedType': bed.type,
            'dailyTariffPaise': bed.tariffPaise,
            'status': bed.status.trim().toUpperCase(),
          }),
          hospitalKey: key,
        );
      }
      return id;
    });
  }

  Future<void> updateBed(
    BedModel bed, {
    String? hospitalKey,
    bool enqueueSync = false,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      final serverId = bed.effectiveServerId;
      final affected = await db.customUpdate(
        '''
        UPDATE beds SET
          bed_no = ?,
          ward = ?,
          ward_id = ?,
          room_id = ?,
          room_no = ?,
          floor = ?,
          bed_type = ?,
          tariff_paise = ?,
          status = ?
        WHERE hospital_key = ? AND (id = ? OR server_id = ?)
        ''',
        variables: [
          Variable<String>(bed.bedNo),
          Variable<String>(bed.ward),
          Variable<int>(bed.wardId),
          Variable<int>(bed.roomId),
          Variable<String>(bed.roomNo),
          Variable<int>(bed.floor),
          Variable<String>(bed.type),
          Variable<int>(bed.tariffPaise),
          Variable<String>(bed.status),
          Variable<String>(key),
          Variable<int>(bed.id),
          Variable<int>(serverId),
        ],
      );
      if (affected > 0) {
        await insertAuditLog(
          'admin',
          'UPDATE',
          'Bed #${bed.bedNo}',
          'Updated bed details for ${bed.bedNo} in room ${bed.roomNo}',
          hospitalKey: key,
        );
        if (enqueueSync && bed.roomId > 0 && serverId > 0) {
          await enqueueSyncOperation(
            operationId:
                'bed_update_${serverId}_${DateTime.now().millisecondsSinceEpoch}',
            resourceType: 'bed-update',
            method: 'PUT',
            path: '/api/v1/facilities/beds/$serverId',
            payloadJson: jsonEncode({
              'localRoomId': bed.roomId,
              'localWardId': bed.wardId,
              'roomNo': bed.roomNo,
              'roomId': bed.roomId,
              'bedNo': bed.bedNo,
              'bedType': bed.type,
              'dailyTariffPaise': bed.tariffPaise,
              'status': bed.status.trim().toUpperCase(),
            }),
            hospitalKey: key,
          );
        }
      }
    });
  }

  Future<void> upsertRemoteBedsCache(
    List<BedModel> remoteBeds, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final bed in remoteBeds) {
        final serverId = bed.effectiveServerId;
        var existing = await db.customSelect(
          'SELECT id FROM beds WHERE hospital_key = ? AND (server_id = ? OR (room_id = ? AND bed_no = ?)) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<int>(bed.roomId),
            Variable<String>(bed.bedNo),
          ],
        ).get();
        if (existing.isEmpty && bed.roomNo.isNotEmpty) {
          existing = await db.customSelect(
            'SELECT id FROM beds WHERE hospital_key = ? AND room_no = ? AND bed_no = ? LIMIT 1',
            variables: [
              Variable<String>(key),
              Variable<String>(bed.roomNo),
              Variable<String>(bed.bedNo),
            ],
          ).get();
        }
        if (existing.isNotEmpty) {
          final localId = (existing.first.data['id'] as num).toInt();
          await db.customUpdate(
            '''
            UPDATE beds SET
              server_id = ?,
              bed_no = ?,
              ward = ?,
              ward_id = ?,
              room_id = ?,
              room_no = ?,
              bed_type = ?,
              tariff_paise = ?,
              status = ?,
              patient_name = ?,
              uhid = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(serverId),
              Variable<String>(bed.bedNo),
              Variable<String>(bed.ward),
              Variable<int>(bed.wardId),
              Variable<int>(bed.roomId),
              Variable<String>(bed.roomNo),
              Variable<String>(bed.type),
              Variable<int>(bed.tariffPaise),
              Variable<String>(bed.status),
              bed.patientName != null
                  ? Variable<String>(bed.patientName!)
                  : const Variable<String>(null),
              bed.uhid != null
                  ? Variable<String>(bed.uhid!)
                  : const Variable<String>(null),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO beds (hospital_key, server_id, bed_no, ward, ward_id, room_id, room_no, floor, bed_type, tariff_paise, status, patient_name, uhid, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              serverId,
              bed.bedNo,
              bed.ward,
              bed.wardId,
              bed.roomId,
              bed.roomNo,
              bed.floor,
              bed.type,
              bed.tariffPaise,
              bed.status,
              bed.patientName,
              bed.uhid,
              now,
            ],
          );
        }
      }
    });
  }

  Future<void> deleteBed(int id, String bedNo, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'DELETE FROM beds WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    );
    if (affected > 0) {
      await insertAuditLog(
        'admin',
        'DELETE',
        'Bed #$bedNo',
        'Deleted bed $bedNo',
        hospitalKey: key,
      );
    }
  }

  Future<void> deleteAllBeds({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customStatement(
      'DELETE FROM beds WHERE hospital_key = ?',
      [key],
    );
    await insertAuditLog(
      'admin',
      'DELETE_ALL',
      'Beds Master',
      'Cleared all bed and ward records',
      hospitalKey: key,
    );
  }

  // Hospitals (Multi-Hospital Management for Super Admin)
  Future<List<HospitalModel>> getAllHospitals() async {
    final rows =
        await db.customSelect('SELECT * FROM hospitals ORDER BY id ASC').get();
    return rows.map((r) => HospitalModel.fromMap(r.data)).toList();
  }

  Future<HospitalModel?> getHospitalById(int id) async {
    final rows =
        await db.customSelect('SELECT * FROM hospitals WHERE id = $id').get();
    if (rows.isEmpty) return null;
    return HospitalModel.fromMap(rows.first.data);
  }

  Future<int> insertHospital(HospitalModel hospital) async {
    final now = DateTime.now().toIso8601String();
    final uuid = hospital.uuid.isNotEmpty
        ? hospital.uuid
        : 'hosp-${DateTime.now().millisecondsSinceEpoch}';
    final id = await db.customInsert('''
      INSERT INTO hospitals (uuid, name, code, type, address, phone, email, tax_id, status, created_at)
      VALUES ('${_esc(uuid)}', '${_esc(hospital.name)}', '${_esc(hospital.code)}', '${_esc(hospital.type)}', '${_esc(hospital.address)}', '${_esc(hospital.phone)}', '${_esc(hospital.email)}', '${_esc(hospital.taxId)}', '${_esc(hospital.status)}', '$now')
    ''');
    await insertAuditLog(
      'superadmin',
      'CREATE',
      'Hospital #${hospital.name}',
      'Added hospital entity ${hospital.name} (${hospital.code})',
      hospitalKey: 'local_id:$id',
    );
    return id;
  }

  /// Creates a hospital and automatically provisions Super Admin, Admin, Doctor, Nurse,
  /// Staff, Lab Technician, and Pharmacist accounts with separate credentials and staff records.
  Future<int> createHospitalWithDefaultStaff({
    required HospitalModel hospital,
    required String superAdminUsername,
    required String superAdminFullName,
    required String superAdminEmail,
    required String superAdminPassword,
    required String adminUsername,
    required String adminPassword,
    required String doctorUsername,
    required String doctorPassword,
    required String nurseUsername,
    required String nursePassword,
    required String staffUsername,
    required String staffPassword,
    String? labUsername,
    String? labPassword,
    String? pharmacyUsername,
    String? pharmacyPassword,
  }) async {
    final code = hospital.code.trim();
    final effectiveLabUser = labUsername?.trim().isNotEmpty == true
        ? labUsername!.trim()
        : '${code.toLowerCase()}_lab';
    final effectiveLabPass =
        labPassword?.isNotEmpty == true ? labPassword! : 'Lab@1234';
    final effectivePharUser = pharmacyUsername?.trim().isNotEmpty == true
        ? pharmacyUsername!.trim()
        : '${code.toLowerCase()}_pharmacy';
    final effectivePharPass = pharmacyPassword?.isNotEmpty == true
        ? pharmacyPassword!
        : 'Pharmacy@1234';

    // Preserve full PBKDF2-SHA256 (60k iterations) security while keeping the
    // UI responsive: background isolate on native platforms, yielding between
    // hashes on web where compute() executes on the main JS thread.
    final rawPasswords = [
      superAdminPassword,
      adminPassword,
      doctorPassword,
      nursePassword,
      staffPassword,
      effectiveLabPass,
      effectivePharPass,
    ];
    final List<String> hashes;
    if (kIsWeb) {
      hashes = <String>[];
      for (final pwd in rawPasswords) {
        await Future<void>.delayed(Duration.zero);
        hashes.add(createPasswordHash(pwd));
      }
    } else {
      hashes = await compute(_hashPasswordsBatch, rawPasswords);
    }

    final now = DateTime.now().toIso8601String();
    final ts = DateTime.now().microsecondsSinceEpoch;
    late final int hospId;

    await db.transaction(() async {
      hospId = await insertHospital(hospital);

      // 1. Hospital Super Admin (never platform SUPER_ADMIN)
      await insertUser(
        uuid: 'user-$ts-sa',
        username: superAdminUsername.trim(),
        fullName: superAdminFullName.trim(),
        role: 'HOSPITAL_SUPER_ADMIN',
        passwordHash: hashes[0],
        email: superAdminEmail.trim(),
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // 2. Hospital Admin
      await insertUser(
        uuid: 'user-$ts-adm',
        username: adminUsername.trim(),
        fullName: '${hospital.name} Administrator',
        role: 'Admin',
        passwordHash: hashes[1],
        email: 'admin@${code.toLowerCase()}.local',
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // 3. Doctor
      await insertUser(
        uuid: 'user-$ts-doc',
        username: doctorUsername.trim(),
        fullName: 'Dr. ${hospital.name} Physician',
        role: 'Doctor',
        passwordHash: hashes[2],
        email: 'doctor@${code.toLowerCase()}.local',
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // 4. Nurse
      await insertUser(
        uuid: 'user-$ts-nur',
        username: nurseUsername.trim(),
        fullName: 'Staff Nurse ($code)',
        role: 'Nurse',
        passwordHash: hashes[3],
        email: 'nurse@${code.toLowerCase()}.local',
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // 5. Staff / Receptionist
      await insertUser(
        uuid: 'user-$ts-stf',
        username: staffUsername.trim(),
        fullName: 'Front Desk Staff ($code)',
        role: 'Receptionist',
        passwordHash: hashes[4],
        email: 'staff@${code.toLowerCase()}.local',
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // 6. Lab Technician
      await insertUser(
        uuid: 'user-$ts-lab',
        username: effectiveLabUser,
        fullName: 'Laboratory Technician ($code)',
        role: 'Lab Technician',
        passwordHash: hashes[5],
        email: 'lab@${code.toLowerCase()}.local',
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // 7. Pharmacist
      await insertUser(
        uuid: 'user-$ts-phr',
        username: effectivePharUser,
        fullName: 'Chief Pharmacist ($code)',
        role: 'Pharmacist',
        passwordHash: hashes[6],
        email: 'pharmacy@${code.toLowerCase()}.local',
        hospitalId: hospId,
        hospitalName: hospital.name,
      );

      // Seed initial hospital settings and default staff scoped to newHospKey.
      final newHospKey = 'local_id:$hospId';
      await db.settingsDao.upsertHospitalSetting(
        'hospital_name',
        hospital.name,
        hospitalKey: newHospKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'uhid_prefix',
        code.isNotEmpty ? code : 'UHID',
        hospitalKey: newHospKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'uhid_sequence',
        '0',
        hospitalKey: newHospKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'currency_symbol',
        '₹',
        hospitalKey: newHospKey,
      );

      final lowerCode = code.toLowerCase();
      final staffSeeds = [
        [
          'staff-$ts-1',
          'Dr. ${hospital.name} Physician',
          'Doctor',
          'REG-$code-01',
          'General Medicine',
          'doctor@$lowerCode.local',
          50000,
          'MBBS, MD'
        ],
        [
          'staff-$ts-2',
          'Staff Nurse ($code)',
          'Nurse',
          'REG-$code-02',
          'Nursing',
          'nurse@$lowerCode.local',
          0,
          'B.Sc Nursing'
        ],
        [
          'staff-$ts-3',
          'Front Desk Staff ($code)',
          'Receptionist',
          'REG-$code-03',
          'Administration',
          'staff@$lowerCode.local',
          0,
          'B.Com'
        ],
        [
          'staff-$ts-4',
          'Laboratory Technician ($code)',
          'Lab Technician',
          'REG-$code-04',
          'Pathology & Lab',
          'lab@$lowerCode.local',
          0,
          'DMLT'
        ],
        [
          'staff-$ts-5',
          'Chief Pharmacist ($code)',
          'Pharmacist',
          'REG-$code-05',
          'Pharmacy',
          'pharmacy@$lowerCode.local',
          0,
          'B.Pharm'
        ],
      ];
      for (final s in staffSeeds) {
        await db.customStatement(
          '''
          INSERT INTO staff (hospital_key, uuid, name, role, reg_no, department, phone, email, consultation_fee, status, qualification, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'Active', ?, ?, ?)
          ''',
          [
            newHospKey,
            s[0],
            s[1],
            s[2],
            s[3],
            s[4],
            hospital.phone,
            s[5],
            s[6],
            s[7],
            now,
            now,
          ],
        );
      }
    });

    return hospId;
  }

  /// Reconciles an offline-created hospital (`local_id:<localHospitalId>`) to
  /// its canonical server-assigned 12-digit Hospital ID and UUID after online
  /// provisioning succeeds. Runs inside a single transaction so no local
  /// clinical, facility, or queued sync records are lost or orphaned.
  Future<void> reconcileHospitalProvisioning({
    required int localHospitalId,
    required String canonicalHospitalId,
    required String canonicalHospitalUuid,
    String status = 'APPROVED',
  }) async {
    final oldKey = 'local_id:$localHospitalId';
    final normalizedUuid = canonicalHospitalUuid.trim().toLowerCase();
    final newKey = 'uuid:$normalizedUuid';
    if (!TenantScope.isValidHospitalUuid(normalizedUuid)) {
      throw ArgumentError.value(
        canonicalHospitalUuid,
        'canonicalHospitalUuid',
        'A valid canonical hospital UUID is required.',
      );
    }
    if (!RegExp(r'^\d{12}$').hasMatch(canonicalHospitalId.trim())) {
      throw ArgumentError.value(
        canonicalHospitalId,
        'canonicalHospitalId',
        'A valid 12-digit canonical Hospital ID is required.',
      );
    }
    await db.transaction(() async {
      await db.customUpdate(
        'UPDATE hospitals SET uuid = ?, status = ? WHERE id = ?',
        variables: [
          Variable<String>(normalizedUuid),
          Variable<String>(status),
          Variable<int>(localHospitalId),
        ],
      );
      for (final table in const [
        'wards',
        'rooms',
        'beds',
        'staff',
        'patients',
        'patient_allergies',
        'patient_sync_states',
        'patient_sync_outbox',
        'appointments',
        'opd_visits',
        'opd_sync_mappings',
        'ipd_admissions',
        'lab_orders',
        'medicines',
        'medicine_batches',
        'suppliers',
        'purchases',
        'stock_adjustments',
        'invoices',
        'audit_logs',
        'sync_outbox',
      ]) {
        try {
          await db.customUpdate(
            'UPDATE $table SET hospital_key = ? WHERE hospital_key = ?',
            variables: [Variable<String>(newKey), Variable<String>(oldKey)],
          );
        } catch (_) {
          // Skip optional tables that may not exist on legacy databases.
        }
      }
      await db.settingsDao.upsertHospitalSetting(
        'hospital_sync_status',
        'SYNCED',
        hospitalKey: newKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'canonical_hospital_id',
        canonicalHospitalId.trim(),
        hospitalKey: newKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'canonical_hospital_uuid',
        normalizedUuid,
        hospitalKey: newKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'hospital_sync_status',
        'RECONCILED',
        hospitalKey: oldKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'canonical_hospital_id',
        canonicalHospitalId.trim(),
        hospitalKey: oldKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'canonical_hospital_uuid',
        normalizedUuid,
        hospitalKey: oldKey,
      );
    });
  }

  // ── App Users (Authentication with per-hospital scoping) ──────────────────

  Future<List<Map<String, dynamic>>> getAllUsers({
    int? hospitalId,
  }) async {
    // Hospital-scoped accounts plus global Super Admin accounts (hospital_id IS NULL).
    final filter = hospitalId != null
        ? " WHERE (hospital_id = $hospitalId OR (hospital_id IS NULL AND LOWER(role) LIKE '%super%')) AND is_deleted = 0"
        : ' WHERE is_deleted = 0';

    final rows = await db
        .customSelect(
          'SELECT * FROM app_users$filter ORDER BY CASE WHEN hospital_id IS NULL THEN 0 ELSE 1 END, id ASC',
        )
        .get();

    return rows.map((r) {
      final row = Map<String, dynamic>.from(r.data);

      row['passwordHash'] = row['password_hash'] ?? row['passwordHash'];
      row['password_hash'] = row['passwordHash'];

      row['fullName'] = row['full_name'] ?? row['fullName'];
      row['full_name'] = row['fullName'];

      row['hospitalId'] = row['hospital_id'] ?? row['hospitalId'];
      row['hospital_id'] = row['hospitalId'];

      row['hospitalName'] = row['hospital_name'] ?? row['hospitalName'];
      row['hospital_name'] = row['hospitalName'];

      return row;
    }).toList();
  }

  Future<Map<String, dynamic>?> getUserByUsernameAndHospital(
    String username, {
    int? hospitalId,
  }) async {
    final lower = _esc(username.trim().toLowerCase());

    final filter = hospitalId != null
        ? '''
        WHERE LOWER(TRIM(username)) = '$lower'
        AND (hospital_id = $hospitalId OR (hospital_id IS NULL AND REPLACE(UPPER(TRIM(role)), ' ', '_') = 'SUPER_ADMIN'))
        AND is_deleted = 0
        ORDER BY CASE WHEN hospital_id = $hospitalId THEN 0 ELSE 1 END, id ASC
      '''
        : '''
        WHERE LOWER(TRIM(username)) = '$lower'
        AND is_deleted = 0
        ORDER BY id ASC
      ''';

    final rows =
        await db.customSelect('SELECT * FROM app_users $filter LIMIT 2').get();

    if (rows.isEmpty || (hospitalId == null && rows.length != 1)) return null;

    final row = Map<String, dynamic>.from(rows.first.data);

    row['passwordHash'] = row['password_hash'] ?? row['passwordHash'];
    row['password_hash'] = row['passwordHash'];

    row['fullName'] = row['full_name'] ?? row['fullName'];
    row['full_name'] = row['fullName'];

    row['hospitalId'] = row['hospital_id'] ?? row['hospitalId'];
    row['hospital_id'] = row['hospitalId'];

    row['hospitalName'] = row['hospital_name'] ?? row['hospitalName'];
    row['hospital_name'] = row['hospitalName'];

    return row;
  }

  Future<bool> isUsernameTaken(String username, {int? hospitalId}) async {
    final lower = username.trim().toLowerCase();
    final filter = hospitalId != null
        ? " WHERE LOWER(TRIM(username)) = LOWER(TRIM('$lower')) AND hospital_id = $hospitalId AND is_deleted = 0"
        : " WHERE LOWER(TRIM(username)) = LOWER(TRIM('$lower')) AND is_deleted = 0";
    final rows =
        await db.customSelect('SELECT id FROM app_users$filter LIMIT 1').get();
    return rows.isNotEmpty;
  }

  Future<int> insertUser({
    required String uuid,
    required String username,
    required String fullName,
    required String role,
    required String passwordHash,
    String? email,
    int? hospitalId,
    String? hospitalName,
  }) async {
    final now = DateTime.now().toIso8601String();
    final id = await db.customInsert('''
      INSERT INTO app_users (uuid, username, full_name, role, email, password_hash, hospital_id, hospital_name, is_deleted, created_at, updated_at)
      VALUES ('${_esc(uuid)}', '${_esc(username)}', '${_esc(fullName)}', '${_esc(role)}', '${_esc(email ?? '')}', '${_esc(passwordHash)}', ${hospitalId ?? 'NULL'}, '${_esc(hospitalName ?? '')}', 0, '$now', '$now')
    ''');
    if (hospitalId != null && hospitalId >= 0) {
      await insertAuditLog(
        'superadmin',
        'CREATE',
        'User #$username',
        'Created user account $username (role: $role) for hospital: ${hospitalName ?? 'None'}',
        hospitalKey: 'local_id:$hospitalId',
      );
    }
    return id;
  }

  Future<int> updateUser({
    required int id,
    required String username,
    required String fullName,
    required String role,
    required String passwordHash,
    String? email,
    int? hospitalId,
    String? hospitalName,
  }) async {
    final now = DateTime.now().toIso8601String();
    final affected = hospitalId != null
        ? await db.customUpdate(
            '''
            UPDATE app_users SET
              username = ?,
              full_name = ?,
              role = ?,
              email = ?,
              password_hash = ?,
              hospital_id = ?,
              hospital_name = ?,
              updated_at = ?
            WHERE id = ? AND hospital_id = ?
            ''',
            variables: [
              Variable<String>(username),
              Variable<String>(fullName),
              Variable<String>(role),
              Variable<String>(email ?? ''),
              Variable<String>(passwordHash),
              Variable<int>(hospitalId),
              Variable<String>(hospitalName ?? ''),
              Variable<String>(now),
              Variable<int>(id),
              Variable<int>(hospitalId),
            ],
          )
        : await db.customUpdate(
            '''
            UPDATE app_users SET
              username = ?,
              full_name = ?,
              role = ?,
              email = ?,
              password_hash = ?,
              hospital_id = NULL,
              hospital_name = ?,
              updated_at = ?
            WHERE id = ?
            ''',
            variables: [
              Variable<String>(username),
              Variable<String>(fullName),
              Variable<String>(role),
              Variable<String>(email ?? ''),
              Variable<String>(passwordHash),
              Variable<String>(hospitalName ?? ''),
              Variable<String>(now),
              Variable<int>(id),
            ],
          );
    if (affected > 0 && hospitalId != null && hospitalId >= 0) {
      await insertAuditLog(
        'superadmin',
        'UPDATE',
        'User #$username',
        'Updated user account $username (role: $role)',
        hospitalKey: 'local_id:$hospitalId',
      );
    }
    return id;
  }

  Future<void> deleteUser(int id, String username, {int? hospitalId}) async {
    final affected = hospitalId != null
        ? await db.customUpdate(
            'DELETE FROM app_users WHERE id = ? AND hospital_id = ?',
            variables: [Variable<int>(id), Variable<int>(hospitalId)],
          )
        : await db.customUpdate(
            'DELETE FROM app_users WHERE id = ?',
            variables: [Variable<int>(id)],
          );
    if (affected > 0 && hospitalId != null && hospitalId >= 0) {
      await insertAuditLog(
        'superadmin',
        'DELETE',
        'User #$username',
        'Deleted user account $username',
        hospitalKey: 'local_id:$hospitalId',
      );
    }
  }

  Future<void> updateHospital(HospitalModel hospital) async {
    await db.customStatement('''
      UPDATE hospitals SET
        name = '${_esc(hospital.name)}',
        code = '${_esc(hospital.code)}',
        type = '${_esc(hospital.type)}',
        address = '${_esc(hospital.address)}',
        phone = '${_esc(hospital.phone)}',
        email = '${_esc(hospital.email)}',
        tax_id = '${_esc(hospital.taxId)}',
        status = '${_esc(hospital.status)}'
      WHERE id = ${hospital.id}
    ''');
    await insertAuditLog(
      'superadmin',
      'UPDATE',
      'Hospital #${hospital.name}',
      'Updated hospital profile for ${hospital.name}',
      hospitalKey: 'local_id:${hospital.id}',
    );
  }

  Future<void> deleteHospital(int id, String name) async {
    await db.customStatement('DELETE FROM hospitals WHERE id = $id');
    await insertAuditLog(
      'superadmin',
      'DELETE',
      'Hospital #$name',
      'Deleted hospital entity $name',
      hospitalKey: 'local_id:$id',
    );
  }

  Future<void> updateBedStatus(
    String bedNo,
    String status, {
    String? patientName,
    String? uhid,
    int? serverBedId,
    int? roomId,
    String? roomNo,
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      final rows = await db.customSelect(
        'SELECT id, server_id, room_id, room_no FROM beds '
        'WHERE bed_no = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<String>(bedNo), Variable<String>(key)],
      ).get();
      final affected = await db.customUpdate(
        'UPDATE beds SET status = ?, patient_name = ?, uhid = ? '
        'WHERE bed_no = ? AND hospital_key = ?',
        variables: [
          Variable<String>(status),
          patientName != null
              ? Variable<String>(patientName)
              : const Variable<String>(null),
          uhid != null ? Variable<String>(uhid) : const Variable<String>(null),
          Variable<String>(bedNo),
          Variable<String>(key),
        ],
      );
      if (affected <= 0) return;

      await insertAuditLog(
        'admin',
        'UPDATE',
        'Bed #$bedNo',
        'Changed bed status to $status',
        hospitalKey: key,
      );
      if (!enqueueSync) return;

      final existingServerId = serverBedId ??
          (rows.isNotEmpty
              ? (rows.first.data['server_id'] as num?)?.toInt()
              : null);
      final existingRoomId = roomId ??
          (rows.isNotEmpty
              ? (rows.first.data['room_id'] as num?)?.toInt()
              : null);
      final existingRoomNo = roomNo ??
          (rows.isNotEmpty ? rows.first.data['room_no']?.toString() : null);
      final backendStatus = status.trim().toUpperCase();
      final path = (existingServerId != null && existingServerId > 0)
          ? '/api/v1/facilities/beds/$existingServerId/status'
          : '/api/v1/facilities/beds/resolve/status';
      await enqueueSyncOperation(
        operationId: 'bed_${bedNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'bed-status',
        method: 'PATCH',
        path: path,
        payloadJson: jsonEncode({
          'bedNo': bedNo,
          if (existingServerId != null && existingServerId > 0)
            'bedId': existingServerId,
          if (existingRoomId != null && existingRoomId > 0)
            'roomId': existingRoomId,
          if (existingRoomNo != null && existingRoomNo.isNotEmpty)
            'roomNo': existingRoomNo,
          'status': backendStatus,
        }),
        hospitalKey: key,
      );
    });
  }

  // Appointments
  Future<List<AppointmentModel>> getAllAppointments({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM appointments WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => AppointmentModel.fromMap(r.data)).toList();
  }

  Future<void> _checkDuplicateAppointment(
    AppointmentModel appointment, {
    int excludeId = 0,
    required String hospitalKey,
  }) async {
    final patientCondition = appointment.uhid.trim().toUpperCase() == 'WALK-IN'
        ? '''
            UPPER(TRIM(uhid)) = 'WALK-IN'
            AND LOWER(TRIM(patient_name)) =
                LOWER(TRIM('${_esc(appointment.patientName)}'))
          '''
        : '''
            LOWER(TRIM(uhid)) =
                LOWER(TRIM('${_esc(appointment.uhid)}'))
          ''';

    final rows = await db.customSelect(
      '''
      SELECT id
      FROM appointments
      WHERE hospital_key = ?
        AND LOWER(TRIM(doctor_name)) = LOWER(TRIM(?))
        AND LOWER(TRIM(date)) = LOWER(TRIM(?))
        AND LOWER(TRIM(time_slot)) = LOWER(TRIM(?))
        AND $patientCondition
        AND id != ?
      LIMIT 1
      ''',
      variables: [
        Variable<String>(hospitalKey),
        Variable<String>(appointment.doctorName),
        Variable<String>(appointment.date),
        Variable<String>(appointment.timeSlot),
        Variable<int>(excludeId),
      ],
    ).get();

    if (rows.isNotEmpty) {
      throw StateError(
        'This patient already has an appointment with this doctor '
        'at the selected date and time.',
      );
    }
  }

  Future<int> insertAppointment(
    AppointmentModel appointment, {
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final effectiveUuid =
        appointment.uuid.isNotEmpty ? appointment.uuid : const Uuid().v4();
    return db.transaction(() async {
      await _checkDuplicateAppointment(appointment, hospitalKey: key);
      final now = DateTime.now().toIso8601String();
      final localId = await db.customInsert(
        '''
        INSERT INTO appointments (hospital_key, uuid, patient_uuid, doctor_uuid, starts_at, token_no, patient_name, uhid, doctor_name, department, date, time_slot, status, visit_type, notes, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        variables: [
          Variable<String>(key),
          Variable<String>(effectiveUuid),
          Variable<String>(appointment.patientUuid),
          Variable<String>(appointment.doctorUuid),
          Variable<String>(appointment.startsAt),
          Variable<String>(appointment.tokenNo),
          Variable<String>(appointment.patientName),
          Variable<String>(appointment.uhid),
          Variable<String>(appointment.doctorName),
          Variable<String>(appointment.department),
          Variable<String>(appointment.date),
          Variable<String>(appointment.timeSlot),
          Variable<String>(appointment.status),
          Variable<String>(appointment.visitType),
          Variable<String>(appointment.notes),
          Variable<String>(now),
        ],
      );
      await insertAuditLog(
        'reception',
        'BOOK',
        'Appointment #${appointment.patientName}',
        'Booked appointment for ${appointment.patientName} with ${appointment.doctorName}',
        hospitalKey: key,
      );
      if (enqueueSync) {
        await enqueueSyncOperation(
          operationId: 'apt_$effectiveUuid',
          resourceType: 'appointment',
          method: 'POST',
          path: '/api/v1/appointments',
          payloadJson: jsonEncode({
            'localAppointmentId': localId,
            'localUuid': effectiveUuid,
            'patientUuid': appointment.patientUuid,
            'doctorUuid': appointment.doctorUuid,
            'startsAt': appointment.startsAt,
            'uhid': appointment.uhid,
            'doctorName': appointment.doctorName,
            'department': appointment.department,
            'appointmentType': appointment.visitType,
            'reason': appointment.notes,
            'notes': appointment.notes,
          }),
          hospitalKey: key,
        );
      }
      return localId;
    });
  }

  Future<void> saveAppointmentUuid(
    int localId,
    String appointmentUuid, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.customUpdate(
      'UPDATE appointments SET uuid = ? WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<String>(appointmentUuid),
        Variable<int>(localId),
        Variable<String>(key),
      ],
    );
  }

  Future<void> upsertRemoteAppointmentsCache(
    List<AppointmentModel> remoteAppointments, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final apt in remoteAppointments) {
        if (apt.uuid.isEmpty) continue;
        final existing = await db.customSelect(
          'SELECT id, token_no, department, status FROM appointments WHERE hospital_key = ? AND uuid = ? LIMIT 1',
          variables: [Variable<String>(key), Variable<String>(apt.uuid)],
        ).get();
        if (existing.isNotEmpty) {
          final row = existing.first.data;
          final localId = (row['id'] as num).toInt();
          final existingToken = row['token_no']?.toString() ?? apt.tokenNo;
          final existingDept = row['department']?.toString() ?? '';
          await db.customUpdate(
            '''
            UPDATE appointments SET
              patient_uuid = ?,
              doctor_uuid = ?,
              starts_at = ?,
              patient_name = ?,
              uhid = ?,
              doctor_name = ?,
              department = ?,
              date = ?,
              time_slot = ?,
              status = CASE WHEN EXISTS (
                SELECT 1 FROM sync_outbox
                WHERE sync_outbox.hospital_key = ?
                  AND sync_outbox.resource_type = 'appointment-status'
                  AND sync_outbox.path = ?
                  AND sync_outbox.status IN ('pending', 'failed')
              ) THEN appointments.status ELSE ? END,
              visit_type = ?,
              notes = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<String>(apt.patientUuid),
              Variable<String>(apt.doctorUuid),
              Variable<String>(apt.startsAt),
              Variable<String>(apt.patientName),
              Variable<String>(apt.uhid),
              Variable<String>(apt.doctorName),
              Variable<String>(
                  apt.department.isNotEmpty ? apt.department : existingDept),
              Variable<String>(apt.date),
              Variable<String>(apt.timeSlot),
              Variable<String>(key),
              Variable<String>('/api/v1/appointments/${apt.uuid}/status'),
              Variable<String>(apt.status),
              Variable<String>(apt.visitType),
              Variable<String>(apt.notes),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
          if (existingToken.isEmpty && apt.tokenNo.isNotEmpty) {
            await db.customUpdate(
              'UPDATE appointments SET token_no = ? WHERE id = ? AND hospital_key = ?',
              variables: [
                Variable<String>(apt.tokenNo),
                Variable<int>(localId),
                Variable<String>(key),
              ],
            );
          }
        } else {
          await db.customStatement(
            '''
            INSERT INTO appointments (hospital_key, uuid, patient_uuid, doctor_uuid, starts_at, token_no, patient_name, uhid, doctor_name, department, date, time_slot, status, visit_type, notes, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              apt.uuid,
              apt.patientUuid,
              apt.doctorUuid,
              apt.startsAt,
              apt.tokenNo,
              apt.patientName,
              apt.uhid,
              apt.doctorName,
              apt.department,
              apt.date,
              apt.timeSlot,
              apt.status,
              apt.visitType,
              apt.notes,
              apt.createdAt.isNotEmpty ? apt.createdAt : now,
            ],
          );
        }
      }
    });
  }

  /// Converts the locally displayed appointment status to the backend enum.
  ///
  /// Do not silently map unknown values to SCHEDULED: that can overwrite a
  /// real backend state with an unintended transition.
  static String _backendAppointmentStatus(String status) {
    final normalized =
        status.trim().toLowerCase().replaceAll('_', ' ').replaceAll('-', ' ');
    return switch (normalized) {
      'scheduled' => 'SCHEDULED',
      'confirmed' => 'CONFIRMED',
      'checked in' => 'CHECKED_IN',
      'in consultation' => 'IN_CONSULTATION',
      'completed' => 'COMPLETED',
      'cancelled' || 'canceled' => 'CANCELLED',
      _ => throw ArgumentError.value(
          status,
          'status',
          'Unsupported appointment status. No local update or sync operation was created.',
        ),
    };
  }

  Future<void> updateAppointmentStatus(
    int id,
    String status, {
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    // Validate before changing SQLite, not after the local update.
    final backendStatus = _backendAppointmentStatus(status);
    await db.transaction(() async {
      final rows = await db.customSelect(
        'SELECT uuid FROM appointments WHERE id = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<int>(id), Variable<String>(key)],
      ).get();
      final affected = await db.customUpdate(
        'UPDATE appointments SET status = ? WHERE id = ? AND hospital_key = ?',
        variables: [
          Variable<String>(status),
          Variable<int>(id),
          Variable<String>(key),
        ],
      );
      if (affected <= 0) return;

      await insertAuditLog(
        'reception',
        'UPDATE',
        'Appointment #$id',
        'Changed appointment status to $status',
        hospitalKey: key,
      );
      if (!enqueueSync) return;
      final uuid =
          rows.isNotEmpty ? (rows.first.data['uuid']?.toString() ?? '') : '';
      if (uuid.isEmpty) return;
      await enqueueSyncOperation(
        operationId:
            'apt_status_${uuid}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'appointment-status',
        method: 'PATCH',
        path: '/api/v1/appointments/$uuid/status',
        payloadJson: jsonEncode({'status': backendStatus}),
        hospitalKey: key,
      );
    });
  }

  Future<int> startOpdForAppointment(
    AppointmentModel appointment, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (appointment.id <= 0) {
      throw ArgumentError('Invalid appointment ID');
    }

    final ownedAppt = await db.customSelect(
      'SELECT id FROM appointments WHERE id = ? AND hospital_key = ? LIMIT 1',
      variables: [Variable<int>(appointment.id), Variable<String>(key)],
    ).get();
    if (ownedAppt.isEmpty) {
      throw const TenantContextException(
        'Cannot start OPD visit for an appointment outside the active hospital.',
      );
    }

    final normalizedStatus = appointment.status
        .trim()
        .toLowerCase()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ');

    // A previously-created visit is resumable, but never create or repair one
    // by bypassing the backend's appointment lifecycle.
    final existing = await db.customSelect(
      'SELECT id FROM opd_visits WHERE appointment_id = ? AND hospital_key = ?',
      variables: [Variable<int>(appointment.id), Variable<String>(key)],
    ).get();
    if (existing.isNotEmpty) {
      if (normalizedStatus != 'in consultation' &&
          normalizedStatus != 'completed') {
        throw StateError(
          'An OPD visit already exists, but the appointment is not In Consultation or Completed.',
        );
      }
      return existing.first.data['id'] as int;
    }

    if (normalizedStatus != 'checked in') {
      throw StateError(
        'OPD can start only when the appointment is Checked In. Current status: ${appointment.status}.',
      );
    }

    final now = DateTime.now().toIso8601String();
    final visitUuid = const Uuid().v4();
    final visitId = await db.customInsert(
      '''
      INSERT INTO opd_visits (
        hospital_key, uuid, appointment_id, token_no, patient_name, uhid,
        doctor_name, department, age_gender, status,
        complaint, history, examination, diagnosis, advice,
        bp_sys, bp_dia, pulse, temp, spo2, weight, height,
        medications_json, created_at
      ) VALUES (
        ?, ?, ?, ?, ?, ?, ?, ?, '', 'Waiting',
        '', '', '', '', '', '', '', '', '', '', '', '', '[]', ?
      )
      ''',
      variables: [
        Variable<String>(key),
        Variable<String>(visitUuid),
        Variable<int>(appointment.id),
        Variable<String>(appointment.tokenNo),
        Variable<String>(appointment.patientName),
        Variable<String>(appointment.uhid),
        Variable<String>(appointment.doctorName),
        Variable<String>(appointment.department),
        Variable<String>(now),
      ],
    );

    // This is a server-owned transition performed atomically by the OPD
    // visit endpoint. Update only the local projection; do not enqueue the
    // generic appointment-status PATCH (the backend intentionally rejects it).
    await updateAppointmentStatus(
      appointment.id,
      'In Consultation',
      hospitalKey: key,
      enqueueSync: false,
    );
    await insertAuditLog(
      'reception',
      'CREATE',
      'OPD Visit #$visitId',
      'Started OPD for appointment #${appointment.id} (${appointment.patientName})',
      hospitalKey: key,
    );

    return visitId;
  }

  Future<void> updateAppointment(
    AppointmentModel appointment, {
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      await _checkDuplicateAppointment(
        appointment,
        excludeId: appointment.id,
        hospitalKey: key,
      );

      final affected = await db.customUpdate(
        '''
        UPDATE appointments SET
          patient_name = ?,
          uhid = ?,
          doctor_name = ?,
          department = ?,
          date = ?,
          time_slot = ?,
          starts_at = ?,
          status = ?,
          visit_type = ?,
          notes = ?
        WHERE id = ? AND hospital_key = ?
        ''',
        variables: [
          Variable<String>(appointment.patientName),
          Variable<String>(appointment.uhid),
          Variable<String>(appointment.doctorName),
          Variable<String>(appointment.department),
          Variable<String>(appointment.date),
          Variable<String>(appointment.timeSlot),
          Variable<String>(appointment.startsAt),
          Variable<String>(appointment.status),
          Variable<String>(appointment.visitType),
          Variable<String>(appointment.notes),
          Variable<int>(appointment.id),
          Variable<String>(key),
        ],
      );

      if (affected > 0) {
        await insertAuditLog(
          'reception',
          'UPDATE',
          'Appointment #${appointment.patientName}',
          'Updated appointment details for ${appointment.patientName}',
          hospitalKey: key,
        );
        if (enqueueSync &&
            appointment.uuid.isNotEmpty &&
            appointment.startsAt.isNotEmpty) {
          await enqueueSyncOperation(
            operationId:
                'apt_resched_${appointment.uuid}_${DateTime.now().millisecondsSinceEpoch}',
            resourceType: 'appointment-reschedule',
            method: 'PATCH',
            path: '/api/v1/appointments/${appointment.uuid}/reschedule',
            payloadJson: jsonEncode({'startsAt': appointment.startsAt}),
            hospitalKey: key,
          );
        }
      }
    });
  }

  Future<void> deleteAppointment(
    int id,
    String patientName, {
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      final rows = await db.customSelect(
        'SELECT uuid FROM appointments WHERE id = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<int>(id), Variable<String>(key)],
      ).get();
      final affected = await db.customUpdate(
        'DELETE FROM appointments WHERE id = ? AND hospital_key = ?',
        variables: [Variable<int>(id), Variable<String>(key)],
      );
      if (affected > 0) {
        await insertAuditLog(
          'reception',
          'CANCEL',
          'Appointment #$id',
          'Cancelled/Deleted appointment for $patientName',
          hospitalKey: key,
        );
        final uuid =
            rows.isNotEmpty ? (rows.first.data['uuid']?.toString() ?? '') : '';
        if (enqueueSync && uuid.isNotEmpty) {
          await enqueueSyncOperation(
            operationId: 'apt_cancel_$uuid',
            resourceType: 'appointment-status',
            method: 'PATCH',
            path: '/api/v1/appointments/$uuid/status',
            payloadJson: jsonEncode({'status': 'CANCELLED'}),
            hospitalKey: key,
          );
        }
      }
    });
  }

  // OPD Visits
  Future<List<OpdVisitModel>> getAllOpdVisits({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM opd_visits WHERE hospital_key = ? ORDER BY id ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => OpdVisitModel.fromMap(r.data)).toList();
  }

  Future<OpdVisitModel?> getOpdVisitById(
    int id, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM opd_visits WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    ).get();
    if (rows.isEmpty) return null;
    return OpdVisitModel.fromMap(rows.first.data);
  }

  Future<void> updateOpdVisit(
    OpdVisitModel visit, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final medsJson = jsonEncode(visit.medications);
    final affected = await db.customUpdate(
      '''
      UPDATE opd_visits SET
        status = ?,
        complaint = ?,
        history = ?,
        examination = ?,
        diagnosis = ?,
        advice = ?,
        bp_sys = ?,
        bp_dia = ?,
        pulse = ?,
        temp = ?,
        spo2 = ?,
        weight = ?,
        height = ?,
        medications_json = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<String>(visit.status),
        Variable<String>(visit.complaint),
        Variable<String>(visit.history),
        Variable<String>(visit.examination),
        Variable<String>(visit.diagnosis),
        Variable<String>(visit.advice),
        Variable<String>(visit.bpSys),
        Variable<String>(visit.bpDia),
        Variable<String>(visit.pulse),
        Variable<String>(visit.temp),
        Variable<String>(visit.spo2),
        Variable<String>(visit.weight),
        Variable<String>(visit.height),
        Variable<String>(medsJson),
        Variable<int>(visit.id),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'doctor',
        'UPDATE',
        'OPD Visit #${visit.id}',
        'Consultation updated for ${visit.patientName}: ${visit.diagnosis}',
        hospitalKey: key,
      );
    }
  }

  Future<int> insertOpdVisit(
    OpdVisitModel visit, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final medsJson = jsonEncode(visit.medications);
    final visitUuid = visit.uuid.isEmpty ? const Uuid().v4() : visit.uuid;
    final id = await db.customInsert(
      '''
      INSERT INTO opd_visits (
        hospital_key, uuid, token_no, patient_name, uhid, doctor_name, department, age_gender, status,
        complaint, history, examination, diagnosis, advice,
        bp_sys, bp_dia, pulse, temp, spo2, weight, height, medications_json, created_at
      ) VALUES (
        ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?, ?
      )
      ''',
      variables: [
        Variable<String>(key),
        Variable<String>(visitUuid),
        Variable<String>(visit.tokenNo),
        Variable<String>(visit.patientName),
        Variable<String>(visit.uhid),
        Variable<String>(visit.doctorName),
        Variable<String>(visit.department),
        Variable<String>(visit.ageGender),
        Variable<String>(visit.status),
        Variable<String>(visit.complaint),
        Variable<String>(visit.history),
        Variable<String>(visit.examination),
        Variable<String>(visit.diagnosis),
        Variable<String>(visit.advice),
        Variable<String>(visit.bpSys),
        Variable<String>(visit.bpDia),
        Variable<String>(visit.pulse),
        Variable<String>(visit.temp),
        Variable<String>(visit.spo2),
        Variable<String>(visit.weight),
        Variable<String>(visit.height),
        Variable<String>(medsJson),
        Variable<String>(now),
      ],
    );
    await insertAuditLog(
      'reception',
      'CREATE',
      'OPD Visit #$id',
      'Registered OPD visit for ${visit.patientName} (${visit.uhid})',
      hospitalKey: key,
    );
    return id;
  }

  Future<void> deleteOpdVisit(
    int id,
    String patientName, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'DELETE FROM opd_visits WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    );
    if (affected > 0) {
      await insertAuditLog(
        'admin',
        'DELETE',
        'OPD Visit #$id',
        'Deleted OPD visit for $patientName',
        hospitalKey: key,
      );
    }
  }

  // IPD Admissions
  Future<List<IpdAdmissionModel>> getAllIpdAdmissions({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM ipd_admissions WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => IpdAdmissionModel.fromMap(r.data)).toList();
  }

  Future<IpdAdmissionModel?> getIpdAdmissionById(
    int id, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM ipd_admissions WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    ).get();
    if (rows.isEmpty) return null;
    return IpdAdmissionModel.fromMap(rows.first.data);
  }

  /// Mirrors acknowledged server admissions into the existing local-first table.
  /// INSERT OR IGNORE leaves locally-created or pending rows untouched.
  Future<void> insertRemoteIpdAdmission(
    Map<String, dynamic> remote, {
    bool nurse = false,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (!TenantScope.snapshotMatchesHospitalKey(remote, key)) {
      throw const TenantContextException(
        'Rejected remote IPD admission snapshot belonging to another hospital.',
      );
    }
    final uuid = remote['uuid']?.toString() ?? '';
    if (uuid.isEmpty) return;
    final bed = remote['bed'] is Map
        ? Map<String, dynamic>.from(remote['bed'] as Map)
        : <String, dynamic>{};
    final admitRaw = remote['admitDate']?.toString() ?? '';
    final parsedDate = DateTime.tryParse(admitRaw);
    final admitDate = parsedDate == null
        ? admitRaw
        : '${parsedDate.day.toString().padLeft(2, '0')}/${parsedDate.month.toString().padLeft(2, '0')}/${parsedDate.year}';
    final notes = (remote['nursingNotes'] is List
            ? remote['nursingNotes'] as List
            : const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final medications =
        (remote['treatments'] is List ? remote['treatments'] as List : const [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((row) => row['recordType'] == 'MEDICATION')
            .toList();
    final status =
        switch ((remote['status']?.toString() ?? 'ADMITTED').toUpperCase()) {
      'DISCHARGED' => 'Discharged',
      'CANCELLED' => 'CANCELLED',
      _ => 'Admitted',
    };
    final admissionNumber = remote['admissionNumber']?.toString() ?? '';
    final roomNo = bed['roomNumber']?.toString() ?? '';
    final depositPaise = remote['depositPaise'] is num
        ? (remote['depositPaise'] as num).toInt()
        : 0;
    final payableAmountPaise = remote['payableAmountPaise'] is num
        ? (remote['payableAmountPaise'] as num).toInt()
        : 0;
    final existingRows = await db.customSelect(
      'SELECT id, status FROM ipd_admissions WHERE uuid = ? AND hospital_key = ? LIMIT 1',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).get();
    if (existingRows.isEmpty) {
      await db.customStatement(
        '''
        INSERT INTO ipd_admissions (
          hospital_key, uuid, visit_uuid, admission_number, patient_name, uhid,
          ward, room_no, bed_no, doctor_name, admit_date, days, diagnosis,
          status, deposit_paise, payable_amount_paise, notes_json,
          medications_json, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key,
          uuid,
          remote['visitUuid']?.toString() ?? '',
          admissionNumber,
          remote['patientName']?.toString() ?? '',
          remote['uhid']?.toString() ?? '',
          bed['wardName']?.toString() ?? '',
          roomNo,
          bed['bedNo']?.toString() ?? '',
          remote['doctorName']?.toString() ?? '',
          admitDate,
          remote['reason']?.toString() ?? '',
          status,
          depositPaise,
          payableAmountPaise,
          jsonEncode(notes),
          jsonEncode(medications),
          remote['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
        ],
      );
    } else {
      // Refresh server-authoritative identifiers, bed/room/ward transfer, and
      // terminal status while avoiding overwriting pending local discharge/cancel ops.
      final hasPendingMutation = await db.customSelect(
        '''
        SELECT 1 FROM sync_outbox
        WHERE hospital_key = ? AND status = 'pending'
          AND (operation_id = ? OR operation_id = ? OR path LIKE ?)
        LIMIT 1
        ''',
        variables: [
          Variable<String>(key),
          Variable<String>(uuid),
          Variable<String>('ipd_discharge_$uuid'),
          Variable<String>('/api/ipd/admissions/$uuid/%'),
        ],
      ).get();
      await db.customUpdate(
        '''
        UPDATE ipd_admissions SET
          admission_number = CASE WHEN ? != '' THEN ? ELSE admission_number END,
          ward = CASE WHEN ? != '' THEN ? ELSE ward END,
          room_no = CASE WHEN ? != '' THEN ? ELSE room_no END,
          bed_no = CASE WHEN ? != '' THEN ? ELSE bed_no END,
          doctor_name = CASE WHEN ? != '' THEN ? ELSE doctor_name END,
          deposit_paise = CASE WHEN ? > 0 THEN ? ELSE deposit_paise END,
          payable_amount_paise = CASE WHEN ? > 0 THEN ? ELSE payable_amount_paise END,
          status = CASE
            WHEN ? = 'CANCELLED' THEN 'CANCELLED'
            WHEN ? AND UPPER(COALESCE(status, '')) NOT IN ('CANCELLED', 'DISCHARGED') THEN ?
            ELSE status
          END
        WHERE uuid = ? AND hospital_key = ?
        ''',
        variables: [
          Variable<String>(admissionNumber),
          Variable<String>(admissionNumber),
          Variable<String>(bed['wardName']?.toString() ?? ''),
          Variable<String>(bed['wardName']?.toString() ?? ''),
          Variable<String>(roomNo),
          Variable<String>(roomNo),
          Variable<String>(bed['bedNo']?.toString() ?? ''),
          Variable<String>(bed['bedNo']?.toString() ?? ''),
          Variable<String>(remote['doctorName']?.toString() ?? ''),
          Variable<String>(remote['doctorName']?.toString() ?? ''),
          Variable<int>(depositPaise),
          Variable<int>(depositPaise),
          Variable<int>(payableAmountPaise),
          Variable<int>(payableAmountPaise),
          Variable<String>(status),
          Variable<bool>(hasPendingMutation.isEmpty),
          Variable<String>(status),
          Variable<String>(uuid),
          Variable<String>(key),
        ],
      );
    }
    if (status == 'CANCELLED') {
      // A server cancellation is terminal. Update only the state on an existing
      // local row in the active hospital, retaining its UUID and local history.
      await db.customStatement(
        "UPDATE ipd_admissions SET status='CANCELLED' WHERE uuid = ? AND hospital_key = ?",
        [uuid, key],
      );
      final nowUtc = DateTime.now().toUtc().toIso8601String();
      await db.customStatement(
        "UPDATE sync_outbox SET status='completed', completed_at = ? "
        "WHERE operation_id = ? AND hospital_key = ? AND status IN ('pending','failed')",
        [nowUtc, uuid, key],
      );
      await db.customStatement(
        "UPDATE sync_outbox SET status='completed', completed_at = ? "
        "WHERE operation_id = ? AND hospital_key = ? AND status IN ('pending','failed')",
        [nowUtc, 'ipd-cancel-$uuid', key],
      );
      await db.customStatement(
        '''
        UPDATE sync_outbox SET status='cancelled'
        WHERE hospital_key = ?
          AND status IN ('pending','failed')
          AND resource_type IN ('ipd-nursing-note','ipd-treatment','ipd-discharge')
          AND path LIKE ?
        ''',
        [key, '/api/ipd/admissions/$uuid/%'],
      );
      final bedNo = bed['bedNo']?.toString() ?? '';
      final patientName = remote['patientName']?.toString() ?? '';
      final uhid = remote['uhid']?.toString() ?? '';
      if (bedNo.isNotEmpty) {
        await db.customStatement(
          '''
          UPDATE beds SET status='Available', patient_name=NULL, uhid=NULL
          WHERE hospital_key = ? AND bed_no = ? AND LOWER(status)='occupied'
            AND COALESCE(patient_name,'') = ?
            AND COALESCE(uhid,'') = ?
          ''',
          [key, bedNo, patientName, uhid],
        );
      }
    }
    if (remote['discharge'] is Map) {
      await mergeRemoteIpdDischarge(
        uuid,
        Map<String, dynamic>.from(remote['discharge'] as Map),
        treatments: remote['treatments'] is List
            ? (remote['treatments'] as List)
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList()
            : const [],
        nurse: nurse,
        hospitalKey: key,
      );
    }
  }

  /// Merge an authorized server response into the existing local admission.
  /// Core admission fields and pending sync operations are left untouched.
  Future<void> mergeRemoteIpdDischarge(
    String admissionUuid,
    Map<String, dynamic> discharge, {
    List<Map<String, dynamic>> treatments = const [],
    bool nurse = false,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT id, discharge_info_json FROM ipd_admissions WHERE uuid = ? AND hospital_key = ?',
      variables: [Variable.withString(admissionUuid), Variable.withString(key)],
    ).get();
    if (rows.isEmpty) return;
    final rawExisting = rows.first.data['discharge_info_json'] as String?;
    Map<String, dynamic> existing = {};
    if (rawExisting != null && rawExisting.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawExisting);
        if (decoded is Map) existing = Map<String, dynamic>.from(decoded);
      } catch (_) {
        // Keep usable remote fields if an older/corrupt optional cache exists.
      }
    }
    final merged = <String, dynamic>{...existing};
    final permittedDischarge = nurse
        ? <String, dynamic>{
            for (final k in const ['dischargeDate', 'disposition', 'followUp'])
              if (discharge.containsKey(k)) k: discharge[k],
          }
        : discharge;
    for (final entry in permittedDischarge.entries) {
      if (entry.value != null) merged[entry.key] = entry.value;
    }
    if (treatments.isNotEmpty) {
      if (nurse) {
        final existingTreatments = merged['treatments'] is List
            ? (merged['treatments'] as List).whereType<Map>()
            : const <Map>[];
        merged['treatments'] = [
          ...existingTreatments,
          ...treatments.where(
            (item) => item['recordType']?.toString() == 'MEDICATION',
          ),
        ];
      } else {
        merged['treatments'] = treatments;
      }
    }
    await db.customStatement(
      'UPDATE ipd_admissions SET discharge_info_json = ? WHERE id = ? AND hospital_key = ?',
      [jsonEncode(merged), rows.first.data['id'] as int, key],
    );
  }

  Future<void> insertIpdAdmission(
    IpdAdmissionModel admission, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final uhid = admission.uhid.trim();
    final patientName = admission.patientName.trim();
    final ward = admission.ward.trim();
    final hasSpecificWard = ward.isNotEmpty && ward.toLowerCase() != 'all';

    await db.transaction(() async {
      // 1. Check whether this patient already has an active admission in this hospital.
      final patientCondition = uhid.isEmpty || uhid.toUpperCase() == 'WALK-IN'
          ? 'LOWER(TRIM(patient_name)) = LOWER(TRIM(?))'
          : 'LOWER(TRIM(uhid)) = LOWER(TRIM(?))';
      final patientArg =
          uhid.isEmpty || uhid.toUpperCase() == 'WALK-IN' ? patientName : uhid;

      final existingAdmission = await db.customSelect(
        '''
        SELECT bed_no
        FROM ipd_admissions
        WHERE hospital_key = ?
          AND $patientCondition
          AND LOWER(TRIM(status)) = 'admitted'
        LIMIT 1
        ''',
        variables: [Variable<String>(key), Variable<String>(patientArg)],
      ).get();

      if (existingAdmission.isNotEmpty) {
        final existingBed = existingAdmission.first.data['bed_no'];
        throw StateError(
          'This patient is already admitted in Bed $existingBed. '
          'Please discharge the existing admission before admitting again.',
        );
      }

      // 2. Atomically locate and verify availability of the selected bed.
      final bedRows = hasSpecificWard
          ? await db.customSelect(
              '''
              SELECT id, status, room_id, room_no
              FROM beds
              WHERE hospital_key = ?
                AND LOWER(TRIM(bed_no)) = LOWER(TRIM(?))
                AND LOWER(TRIM(ward)) = LOWER(TRIM(?))
              LIMIT 1
              ''',
              variables: [
                Variable<String>(key),
                Variable<String>(admission.bedNo),
                Variable<String>(ward),
              ],
            ).get()
          : await db.customSelect(
              '''
              SELECT id, status, room_id, room_no
              FROM beds
              WHERE hospital_key = ?
                AND LOWER(TRIM(bed_no)) = LOWER(TRIM(?))
              LIMIT 1
              ''',
              variables: [
                Variable<String>(key),
                Variable<String>(admission.bedNo),
              ],
            ).get();

      if (bedRows.isEmpty) {
        throw StateError('Selected bed does not exist.');
      }

      final bedRow = bedRows.first.data;
      final bedId = bedRow['id'] as int;
      final bedStatus = (bedRow['status'] as String? ?? '').trim();

      if (bedStatus.toLowerCase() != 'available') {
        throw StateError(
          'Bed ${admission.bedNo} is not available. '
          'Please select another bed.',
        );
      }

      // 3. Atomically claim the bed before inserting the admission so concurrent
      // admissions cannot double-allocate the same bed.
      final claimed = await db.customUpdate(
        '''
        UPDATE beds
        SET status = 'Occupied', patient_name = ?, uhid = ?
        WHERE id = ? AND hospital_key = ? AND LOWER(TRIM(status)) = 'available'
        ''',
        variables: [
          Variable<String>(admission.patientName),
          Variable<String>(admission.uhid),
          Variable<int>(bedId),
          Variable<String>(key),
        ],
      );
      if (claimed != 1) {
        throw StateError(
          'Bed ${admission.bedNo} is not available. '
          'Please select another bed.',
        );
      }

      // 4. Insert the admission.
      final now = DateTime.now().toIso8601String();
      final admissionUuid =
          admission.uuid.isEmpty ? const Uuid().v4() : admission.uuid;
      final visitUuid =
          admission.visitUuid.isEmpty ? const Uuid().v4() : admission.visitUuid;
      final notesJson = jsonEncode(admission.notes);
      final medsJson = jsonEncode(admission.medications);

      final bedRoomNo = bedRow['room_no']?.toString() ?? admission.roomNo;
      final effectiveAdmissionNumber = admission.admissionNumber.isNotEmpty
          ? admission.admissionNumber
          : 'IPD-${admissionUuid.replaceAll('-', '').substring(0, 8).toUpperCase()}';

      await db.customStatement(
        '''
        INSERT INTO ipd_admissions (
          hospital_key, uuid, visit_uuid, admission_number, patient_name, uhid,
          ward, room_no, bed_no, doctor_name, admit_date, days, diagnosis,
          status, deposit_paise, payable_amount_paise, notes_json,
          medications_json, created_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key,
          admissionUuid,
          visitUuid,
          effectiveAdmissionNumber,
          admission.patientName,
          admission.uhid,
          admission.ward,
          bedRoomNo,
          admission.bedNo,
          admission.doctorName,
          admission.admitDate,
          admission.days,
          admission.diagnosis,
          admission.status,
          admission.depositPaise,
          admission.payableAmountPaise,
          notesJson,
          medsJson,
          now,
        ],
      );

      await insertAuditLog(
        'admin',
        'ADMIT',
        'Admission #${admission.patientName}',
        'Admitted ${admission.patientName} to ${admission.ward} Bed ${admission.bedNo}',
        hospitalKey: key,
      );
    });
  }

  Future<void> updateIpdMedicationStatus(
    int admissionId,
    int medIndex,
    String status,
    String givenBy, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final adm = await getIpdAdmissionById(admissionId, hospitalKey: key);
    if (adm == null) return;
    final meds = List<Map<String, dynamic>>.from(adm.medications);
    if (medIndex >= 0 && medIndex < meds.length) {
      meds[medIndex]['status'] = status;
      meds[medIndex]['givenBy'] = givenBy;
      final medsJson = jsonEncode(meds);
      await db.customUpdate(
        'UPDATE ipd_admissions SET medications_json = ? WHERE id = ? AND hospital_key = ?',
        variables: [
          Variable<String>(medsJson),
          Variable<int>(admissionId),
          Variable<String>(key),
        ],
      );
      await insertAuditLog(
        'nurse',
        'ADMINISTER',
        'Medication #${meds[medIndex]["medicine"]}',
        'Administered ${meds[medIndex]["medicine"]} to ${adm.patientName}',
        hospitalKey: key,
      );
    }
  }

  Future<void> addIpdNursingNote(
    int admissionId,
    Map<String, dynamic> note, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final adm = await getIpdAdmissionById(admissionId, hospitalKey: key);
    if (adm == null) return;
    final notes = List<Map<String, dynamic>>.from(adm.notes);
    notes.insert(0, note);
    final notesJson = jsonEncode(notes);
    await db.customUpdate(
      'UPDATE ipd_admissions SET notes_json = ? WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<String>(notesJson),
        Variable<int>(admissionId),
        Variable<String>(key),
      ],
    );
    await insertAuditLog(
      'nurse',
      'NOTE',
      'Inpatient Note',
      'Added nursing note for ${adm.patientName}',
      hospitalKey: key,
    );
  }

  // Lab Orders
  Future<List<LabOrderModel>> getAllLabOrders({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM lab_orders WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => LabOrderModel.fromMap(r.data)).toList();
  }

  Future<LabOrderModel?> getLabOrderById(
    String orderNo, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM lab_orders WHERE order_no = ? AND hospital_key = ?',
      variables: [Variable<String>(orderNo), Variable<String>(key)],
    ).get();
    if (rows.isEmpty) return null;
    return LabOrderModel.fromMap(rows.first.data);
  }

  Future<void> updateLabOrderResults(
    String orderNo,
    List<Map<String, dynamic>> parameters,
    String status, {
    String? notes,
    String? resultDate,
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final paramsJson = jsonEncode(parameters);
    final now = DateTime.now().toIso8601String();
    final effectiveResultDate = resultDate ?? now;
    await db.transaction(() async {
      final existing = await db.customSelect(
        'SELECT id, server_id, uuid, test_name FROM lab_orders '
        'WHERE order_no = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<String>(orderNo), Variable<String>(key)],
      ).get();
      final affected = notes != null
          ? await db.customUpdate(
              'UPDATE lab_orders SET status = ?, params_json = ?, result_date = ?, technician_notes = ?, updated_at = ? '
              'WHERE order_no = ? AND hospital_key = ?',
              variables: [
                Variable<String>(status),
                Variable<String>(paramsJson),
                Variable<String>(effectiveResultDate),
                Variable<String>(notes),
                Variable<String>(now),
                Variable<String>(orderNo),
                Variable<String>(key),
              ],
            )
          : await db.customUpdate(
              'UPDATE lab_orders SET status = ?, params_json = ?, result_date = ?, updated_at = ? '
              'WHERE order_no = ? AND hospital_key = ?',
              variables: [
                Variable<String>(status),
                Variable<String>(paramsJson),
                Variable<String>(effectiveResultDate),
                Variable<String>(now),
                Variable<String>(orderNo),
                Variable<String>(key),
              ],
            );
      if (affected <= 0) return;

      await insertAuditLog(
        'lab',
        'UPDATE',
        'Lab Order #$orderNo',
        'Results recorded, status set to $status',
        hospitalKey: key,
      );
      if (!enqueueSync) return;

      final serverId = existing.isNotEmpty
          ? (existing.first.data['server_id'] as num?)?.toInt()
          : null;
      final testName = existing.isNotEmpty
          ? (existing.first.data['test_name']?.toString() ?? '')
          : '';
      final normalizedStatus = status.trim().toLowerCase();
      if (normalizedStatus == 'collected') {
        await enqueueSyncOperation(
          operationId: 'lab_collect_$orderNo',
          resourceType: 'lab-collect',
          method: 'POST',
          path: (serverId != null && serverId > 0)
              ? '/api/lab/orders/$serverId/collect'
              : '/api/lab/orders/resolve/collect',
          payloadJson: jsonEncode({
            'orderNo': orderNo,
            if (serverId != null && serverId > 0) 'serverId': serverId,
          }),
          hospitalKey: key,
        );
      } else if (normalizedStatus == 'processing') {
        await enqueueSyncOperation(
          operationId: 'lab_start_$orderNo',
          resourceType: 'lab-start',
          method: 'POST',
          path: (serverId != null && serverId > 0)
              ? '/api/lab/orders/$serverId/start'
              : '/api/lab/orders/resolve/start',
          payloadJson: jsonEncode({
            'orderNo': orderNo,
            if (serverId != null && serverId > 0) 'serverId': serverId,
          }),
          hospitalKey: key,
        );
      } else if (normalizedStatus == 'completed' ||
          normalizedStatus == 'resulted' ||
          normalizedStatus == 'verified') {
        await enqueueSyncOperation(
          operationId:
              'lab_res_${orderNo}_${DateTime.now().millisecondsSinceEpoch}',
          resourceType: 'lab-results',
          method: 'POST',
          path: (serverId != null && serverId > 0)
              ? '/api/lab/orders/$serverId/results'
              : '/api/lab/orders/resolve/results',
          payloadJson: jsonEncode({
            'orderNo': orderNo,
            if (serverId != null && serverId > 0) 'serverId': serverId,
            'testName': testName,
            'status': status,
            'parameters': parameters,
            'notes': notes,
            'resultDate': effectiveResultDate,
          }),
          hospitalKey: key,
        );
      }
    });
  }

  Future<int> insertLabOrder(
    LabOrderModel order, {
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final paramsJson = jsonEncode(order.parameters);
    final effectiveUuid =
        order.uuid.isNotEmpty ? order.uuid : const Uuid().v4();
    return db.transaction(() async {
      final localId = await db.customInsert(
        '''
        INSERT INTO lab_orders (hospital_key, server_id, uuid, patient_uuid, order_no, patient_name, uhid, test_name, doctor_name, sample_type, priority, status, ordered_at, params_json, patient_id, test_id, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        variables: [
          Variable<String>(key),
          order.serverId != null
              ? Variable<int>(order.serverId!)
              : const Variable<int>(null),
          Variable<String>(effectiveUuid),
          Variable<String>(order.patientUuid),
          Variable<String>(order.orderNo),
          Variable<String>(order.patientName),
          Variable<String>(order.uhid),
          Variable<String>(order.testName),
          Variable<String>(order.doctorName),
          Variable<String>(order.sampleType),
          Variable<String>(order.priority),
          Variable<String>(order.status),
          Variable<String>(order.orderedAt),
          Variable<String>(paramsJson),
          Variable<int>(order.patientId),
          Variable<int>(order.testId),
          Variable<String>(now),
          Variable<String>(now),
        ],
      );
      await insertAuditLog(
        'lab',
        'CREATE',
        'Lab Order #${order.orderNo}',
        'Ordered investigation ${order.testName} for ${order.patientName}',
        hospitalKey: key,
      );
      if (enqueueSync) {
        final prio = order.priority.toLowerCase().contains('stat')
            ? 'stat'
            : order.priority.toLowerCase().contains('urgent')
                ? 'urgent'
                : 'routine';
        await enqueueSyncOperation(
          operationId: 'lab_new_$effectiveUuid',
          resourceType: 'lab-order',
          method: 'POST',
          path: '/api/lab/orders',
          payloadJson: jsonEncode({
            'localOrderId': localId,
            'uuid': effectiveUuid,
            'orderNo': order.orderNo,
            'patientId': order.patientId,
            'patientUuid': order.patientUuid,
            'patientName': order.patientName,
            'uhid': order.uhid,
            'testId': order.testId,
            'testName': order.testName,
            'doctorName': order.doctorName,
            'sampleType': order.sampleType,
            'priority': prio,
            'notes': order.technicianNotes,
          }),
          hospitalKey: key,
        );
      }
      return localId;
    });
  }

  Future<void> saveLabOrderServerMapping({
    required String localOrderNo,
    required int serverId,
    required String serverOrderNo,
    String? serverUuid,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      await db.customUpdate(
        '''
        UPDATE lab_orders SET
          server_id = ?,
          order_no = ?,
          uuid = CASE WHEN ? <> '' THEN ? ELSE uuid END
        WHERE order_no = ? AND hospital_key = ?
        ''',
        variables: [
          Variable<int>(serverId),
          Variable<String>(serverOrderNo),
          Variable<String>(serverUuid ?? ''),
          Variable<String>(serverUuid ?? ''),
          Variable<String>(localOrderNo),
          Variable<String>(key),
        ],
      );
      // Update any queued follow-up sync ops referencing the provisional orderNo.
      final followUps = await db.customSelect(
        "SELECT operation_id, payload_json FROM sync_outbox WHERE hospital_key = ? AND status = 'pending' AND resource_type IN ('lab-collect','lab-start','lab-results')",
        variables: [Variable<String>(key)],
      ).get();
      for (final op in followUps) {
        try {
          final decoded = jsonDecode(op.data['payload_json'] as String);
          if (decoded is Map && decoded['orderNo'] == localOrderNo) {
            decoded['orderNo'] = serverOrderNo;
            decoded['serverId'] = serverId;
            final opId = op.data['operation_id'] as String;
            final newPath = opId.startsWith('lab_collect_')
                ? '/api/lab/orders/$serverId/collect'
                : opId.startsWith('lab_start_')
                    ? '/api/lab/orders/$serverId/start'
                    : '/api/lab/orders/$serverId/results';
            await db.customUpdate(
              'UPDATE sync_outbox SET path = ?, payload_json = ? WHERE operation_id = ? AND hospital_key = ?',
              variables: [
                Variable<String>(newPath),
                Variable<String>(jsonEncode(decoded)),
                Variable<String>(opId),
                Variable<String>(key),
              ],
            );
          }
        } catch (_) {}
      }
    });
  }

  Future<void> upsertRemoteLabOrdersCache(
    List<LabOrderModel> remoteOrders, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final order in remoteOrders) {
        final serverId = order.effectiveServerId;
        final existing = await db.customSelect(
          'SELECT id FROM lab_orders WHERE hospital_key = ? AND (server_id = ? OR order_no = ?) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<String>(order.orderNo),
          ],
        ).get();
        final paramsJson = jsonEncode(order.parameters);
        if (existing.isNotEmpty) {
          final localId = (existing.first.data['id'] as num).toInt();
          await db.customUpdate(
            '''
            UPDATE lab_orders SET
              server_id = ?,
              uuid = ?,
              order_no = ?,
              patient_name = ?,
              uhid = ?,
              test_name = ?,
              doctor_name = ?,
              sample_type = ?,
              priority = ?,
              status = ?,
              ordered_at = ?,
              params_json = ?,
              patient_id = ?,
              test_id = ?,
              sample_collected_at = ?,
              result_date = ?,
              technician_notes = ?,
              updated_at = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(serverId),
              Variable<String>(order.uuid),
              Variable<String>(order.orderNo),
              Variable<String>(order.patientName),
              Variable<String>(order.uhid),
              Variable<String>(order.testName),
              Variable<String>(order.doctorName),
              Variable<String>(order.sampleType),
              Variable<String>(order.priority),
              Variable<String>(order.status),
              Variable<String>(order.orderedAt),
              Variable<String>(paramsJson),
              Variable<int>(order.patientId),
              Variable<int>(order.testId),
              Variable<String>(order.sampleCollectedAt),
              Variable<String>(order.resultDate),
              Variable<String>(order.technicianNotes),
              Variable<String>(
                  order.updatedAt.isNotEmpty ? order.updatedAt : now),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO lab_orders (hospital_key, server_id, uuid, patient_uuid, order_no, patient_name, uhid, test_name, doctor_name, sample_type, priority, status, ordered_at, params_json, patient_id, test_id, sample_collected_at, result_date, technician_notes, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              serverId,
              order.uuid,
              order.patientUuid,
              order.orderNo,
              order.patientName,
              order.uhid,
              order.testName,
              order.doctorName,
              order.sampleType,
              order.priority,
              order.status,
              order.orderedAt,
              paramsJson,
              order.patientId,
              order.testId,
              order.sampleCollectedAt,
              order.resultDate,
              order.technicianNotes,
              order.createdAt.isNotEmpty ? order.createdAt : now,
              order.updatedAt.isNotEmpty ? order.updatedAt : now,
            ],
          );
        }
      }
    });
  }

  Future<void> deleteLabOrder(
    String orderNo,
    String testName, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'DELETE FROM lab_orders WHERE order_no = ? AND hospital_key = ?',
      variables: [Variable<String>(orderNo), Variable<String>(key)],
    );
    if (affected > 0) {
      await insertAuditLog(
        'lab',
        'DELETE',
        'Lab Order #$orderNo',
        'Cancelled/Deleted lab order for $testName',
        hospitalKey: key,
      );
    }
  }

  // Pharmacy
  Future<List<MedicineModel>> getAllMedicines({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM medicines WHERE hospital_key = ? ORDER BY name ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => MedicineModel.fromMap(r.data)).toList();
  }

  Future<List<MedicineModel>> getLowStockMedicines({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM medicines WHERE hospital_key = ? AND stock_qty <= reorder_level ORDER BY stock_qty ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => MedicineModel.fromMap(r.data)).toList();
  }

  Future<List<MedicineBatchModel>> getNearExpiryBatches({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM medicine_batches WHERE hospital_key = ? ORDER BY id ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => MedicineBatchModel.fromMap(r.data)).toList();
  }

  Future<void> dispenseMedicine(
    int medicineId,
    int quantity,
    String patientName, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'UPDATE medicines SET stock_qty = MAX(0, stock_qty - ?) WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<int>(quantity),
        Variable<int>(medicineId),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'DISPENSE',
        'Medicine #$medicineId',
        'Dispensed $quantity units for patient $patientName',
        hospitalKey: key,
      );
    }
  }

  Future<void> restockMedicine(
    int medicineId,
    int quantity, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'UPDATE medicines SET stock_qty = stock_qty + ? WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<int>(quantity),
        Variable<int>(medicineId),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'RESTOCK',
        'Medicine #$medicineId',
        'Restocked $quantity units',
        hospitalKey: key,
      );
    }
  }

  Future<int> insertMedicine(
    MedicineModel medicine, {
    String? batchNo,
    String? expiryDate,
    int? mrpPaise,
    int? costPaise,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    _validateMedicineQuantities(
      medicine.stockQty,
      medicine.reorderLevel,
      mrpPaise ?? medicine.mrpPaise,
    );
    final now = DateTime.now().toIso8601String();
    final uuid = medicine.uuid.isNotEmpty
        ? medicine.uuid
        : 'med-${DateTime.now().millisecondsSinceEpoch}';
    final effectiveMrp = mrpPaise ?? medicine.mrpPaise;

    final newId = await db.customInsert(
      '''
      INSERT INTO medicines (
        hospital_key, name, generic_name, category, stock_qty, reorder_level, unit, supplier,
        uuid, form, strength, manufacturer, tax_rate_pct, hsn_code, rack_location,
        mrp_paise, created_at, updated_at
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      variables: [
        Variable<String>(key),
        Variable<String>(medicine.name),
        Variable<String>(medicine.genericName),
        Variable<String>(medicine.category),
        Variable<int>(medicine.stockQty),
        Variable<int>(medicine.reorderLevel),
        Variable<String>(medicine.unit),
        Variable<String>(medicine.supplier),
        Variable<String>(uuid),
        Variable<String>(medicine.form),
        Variable<String>(medicine.strength),
        Variable<String>(medicine.manufacturer.isNotEmpty
            ? medicine.manufacturer
            : medicine.supplier),
        Variable<double>(medicine.taxRatePct),
        Variable<String>(medicine.hsnCode),
        Variable<String>(medicine.rackLocation),
        Variable<int>(effectiveMrp),
        Variable<String>(now),
        Variable<String>(now),
      ],
    );

    if (batchNo != null &&
        batchNo.trim().isNotEmpty &&
        expiryDate != null &&
        expiryDate.trim().isNotEmpty) {
      final safeCost = costPaise ?? (effectiveMrp * 0.7).round();
      await db.customStatement(
        '''
        INSERT INTO medicine_batches (hospital_key, medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key,
          newId,
          medicine.name,
          batchNo.trim(),
          expiryDate.trim(),
          medicine.stockQty,
          effectiveMrp,
          safeCost,
          now,
        ],
      );
    }

    await insertAuditLog(
      'pharmacy',
      'CREATE',
      'Medicine #${medicine.name}',
      'Added new medicine ${medicine.name} to pharmacy inventory (${medicine.stockQty} ${medicine.unit}s)',
      hospitalKey: key,
    );
    return newId;
  }

  Future<void> upsertRemoteMedicinesCache(
    List<MedicineModel> remoteMedicines, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final med in remoteMedicines) {
        final serverId = med.id;
        final existing = await db.customSelect(
          "SELECT id FROM medicines WHERE hospital_key = ? AND (server_id = ? OR (uuid <> '' AND uuid = ?) OR (LOWER(name) = LOWER(?) AND LOWER(COALESCE(form,'')) = LOWER(?) AND LOWER(COALESCE(strength,'')) = LOWER(?))) LIMIT 1",
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<String>(med.uuid),
            Variable<String>(med.name),
            Variable<String>(med.form),
            Variable<String>(med.strength),
          ],
        ).get();
        if (existing.isNotEmpty) {
          final localId = (existing.first.data['id'] as num).toInt();
          await db.customUpdate(
            '''
            UPDATE medicines SET
              server_id = ?,
              uuid = CASE WHEN ? <> '' THEN ? ELSE uuid END,
              name = ?,
              generic_name = ?,
              category = ?,
              stock_qty = ?,
              reorder_level = ?,
              unit = ?,
              form = ?,
              strength = ?,
              manufacturer = ?,
              tax_rate_pct = ?,
              hsn_code = ?,
              updated_at = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(serverId),
              Variable<String>(med.uuid),
              Variable<String>(med.uuid),
              Variable<String>(med.name),
              Variable<String>(med.genericName),
              Variable<String>(med.category),
              Variable<int>(med.stockQty),
              Variable<int>(med.reorderLevel),
              Variable<String>(med.unit),
              Variable<String>(med.form),
              Variable<String>(med.strength),
              Variable<String>(med.manufacturer),
              Variable<double>(med.taxRatePct),
              Variable<String>(med.hsnCode),
              Variable<String>(med.updatedAt.isNotEmpty ? med.updatedAt : now),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO medicines (
              hospital_key, server_id, name, generic_name, category, stock_qty, reorder_level, unit, supplier,
              uuid, form, strength, manufacturer, tax_rate_pct, hsn_code, rack_location,
              mrp_paise, created_at, updated_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              serverId,
              med.name,
              med.genericName,
              med.category,
              med.stockQty,
              med.reorderLevel,
              med.unit,
              med.supplier,
              med.uuid,
              med.form,
              med.strength,
              med.manufacturer,
              med.taxRatePct,
              med.hsnCode,
              med.rackLocation,
              med.mrpPaise,
              med.createdAt.isNotEmpty ? med.createdAt : now,
              med.updatedAt.isNotEmpty ? med.updatedAt : now,
            ],
          );
        }
      }
    });
  }

  Future<void> upsertRemoteBatchesCache(
    List<MedicineBatchModel> remoteBatches, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final batch in remoteBatches) {
        final existing = await db.customSelect(
          'SELECT id FROM medicine_batches WHERE hospital_key = ? AND (server_id = ? OR (batch_no = ? AND LOWER(medicine_name) = LOWER(?))) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(batch.id),
            Variable<String>(batch.batchNo),
            Variable<String>(batch.medicineName),
          ],
        ).get();
        if (existing.isNotEmpty) {
          final localId = (existing.first.data['id'] as num).toInt();
          await db.customUpdate(
            '''
            UPDATE medicine_batches SET
              server_id = ?,
              medicine_id = ?,
              medicine_name = ?,
              batch_no = ?,
              expiry_date = ?,
              stock_qty = ?,
              mrp_paise = ?,
              cost_paise = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(batch.id),
              Variable<int>(batch.medicineId),
              Variable<String>(batch.medicineName),
              Variable<String>(batch.batchNo),
              Variable<String>(batch.expiryDate),
              Variable<int>(batch.stockQty),
              Variable<int>(batch.mrpPaise),
              Variable<int>(batch.costPaise),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO medicine_batches (hospital_key, server_id, medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              batch.id,
              batch.medicineId,
              batch.medicineName,
              batch.batchNo,
              batch.expiryDate,
              batch.stockQty,
              batch.mrpPaise,
              batch.costPaise,
              batch.createdAt.isNotEmpty ? batch.createdAt : now,
            ],
          );
        }
      }
    });
  }

  Future<void> upsertRemoteSuppliersCache(
    List<SupplierModel> remoteSuppliers, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final sup in remoteSuppliers) {
        final existing = await db.customSelect(
          "SELECT id FROM suppliers WHERE hospital_key = ? AND ((uuid <> '' AND uuid = ?) OR LOWER(name) = LOWER(?)) LIMIT 1",
          variables: [
            Variable<String>(key),
            Variable<String>(sup.uuid),
            Variable<String>(sup.name),
          ],
        ).get();
        if (existing.isNotEmpty) {
          final localId = (existing.first.data['id'] as num).toInt();
          await db.customUpdate(
            '''
            UPDATE suppliers SET
              uuid = ?,
              name = ?,
              contact_person = ?,
              phone = ?,
              email = ?,
              address = ?,
              gst_no = ?,
              updated_at = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<String>(sup.uuid),
              Variable<String>(sup.name),
              Variable<String>(sup.contactPerson),
              Variable<String>(sup.phone),
              Variable<String>(sup.email),
              Variable<String>(sup.address),
              Variable<String>(sup.gstNo),
              Variable<String>(sup.updatedAt.isNotEmpty ? sup.updatedAt : now),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO suppliers (hospital_key, uuid, name, contact_person, phone, email, address, gst_no, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              sup.uuid,
              sup.name,
              sup.contactPerson,
              sup.phone,
              sup.email,
              sup.address,
              sup.gstNo,
              sup.createdAt.isNotEmpty ? sup.createdAt : now,
              sup.updatedAt.isNotEmpty ? sup.updatedAt : now,
            ],
          );
        }
      }
    });
  }

  Future<void> updateMedicine(
    MedicineModel medicine, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    _validateMedicineQuantities(
      medicine.stockQty,
      medicine.reorderLevel,
      medicine.mrpPaise,
    );
    final now = DateTime.now().toIso8601String();
    final affected = await db.customUpdate(
      '''
      UPDATE medicines SET
        name = ?,
        generic_name = ?,
        category = ?,
        stock_qty = ?,
        reorder_level = ?,
        unit = ?,
        supplier = ?,
        form = ?,
        strength = ?,
        manufacturer = ?,
        rack_location = ?,
        mrp_paise = ?,
        updated_at = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<String>(medicine.name),
        Variable<String>(medicine.genericName),
        Variable<String>(medicine.category),
        Variable<int>(medicine.stockQty),
        Variable<int>(medicine.reorderLevel),
        Variable<String>(medicine.unit),
        Variable<String>(medicine.supplier),
        Variable<String>(medicine.form),
        Variable<String>(medicine.strength),
        Variable<String>(medicine.manufacturer.isNotEmpty
            ? medicine.manufacturer
            : medicine.supplier),
        Variable<String>(medicine.rackLocation),
        Variable<int>(medicine.mrpPaise),
        Variable<String>(now),
        Variable<int>(medicine.id),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'UPDATE',
        'Medicine #${medicine.name}',
        'Updated medicine information for ${medicine.name}',
        hospitalKey: key,
      );
    }
  }

  void _validateMedicineQuantities(
      int stockQty, int reorderLevel, int mrpPaise) {
    if (stockQty < 0) {
      throw ArgumentError.value(
          stockQty, 'stockQty', 'Must be zero or greater');
    }
    if (reorderLevel < 0) {
      throw ArgumentError.value(
          reorderLevel, 'reorderLevel', 'Must be zero or greater');
    }
    if (mrpPaise < 0) {
      throw ArgumentError.value(
          mrpPaise, 'mrpPaise', 'Must be zero or greater');
    }
  }

  Future<void> deleteMedicine(
    int id,
    String name, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'DELETE FROM medicines WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    );
    await db.customUpdate(
      'DELETE FROM medicine_batches WHERE medicine_id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    );
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'DELETE',
        'Medicine #$name',
        'Removed medicine #$id ($name) from inventory',
        hospitalKey: key,
      );
    }
  }

  // Pharmacy Batches Management
  Future<List<MedicineBatchModel>> getAllBatches({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM medicine_batches WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => MedicineBatchModel.fromMap(r.data)).toList();
  }

  Future<void> insertBatch(
    MedicineBatchModel batch, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final medCheck = await db.customSelect(
      'SELECT id FROM medicines WHERE id = ? AND hospital_key = ? LIMIT 1',
      variables: [Variable<int>(batch.medicineId), Variable<String>(key)],
    ).get();
    if (medCheck.isEmpty) {
      throw const TenantContextException(
        'Cannot add batch for a medicine outside the active hospital.',
      );
    }
    final now = DateTime.now().toIso8601String();
    await db.customStatement(
      '''
      INSERT INTO medicine_batches (hospital_key, medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        key,
        batch.medicineId,
        batch.medicineName,
        batch.batchNo,
        batch.expiryDate,
        batch.stockQty,
        batch.mrpPaise,
        batch.costPaise,
        now,
      ],
    );
    await db.customUpdate(
      'UPDATE medicines SET stock_qty = stock_qty + ?, updated_at = ? WHERE id = ? AND hospital_key = ?',
      variables: [
        Variable<int>(batch.stockQty),
        Variable<String>(now),
        Variable<int>(batch.medicineId),
        Variable<String>(key),
      ],
    );
    await insertAuditLog(
      'pharmacy',
      'BATCH_ADD',
      'Batch #${batch.batchNo}',
      'Added new batch ${batch.batchNo} for ${batch.medicineName} (${batch.stockQty} units)',
      hospitalKey: key,
    );
  }

  Future<void> updateBatch(
    MedicineBatchModel batch, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      '''
      UPDATE medicine_batches SET
        batch_no = ?,
        expiry_date = ?,
        stock_qty = ?,
        mrp_paise = ?,
        cost_paise = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<String>(batch.batchNo),
        Variable<String>(batch.expiryDate),
        Variable<int>(batch.stockQty),
        Variable<int>(batch.mrpPaise),
        Variable<int>(batch.costPaise),
        Variable<int>(batch.id),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'BATCH_UPDATE',
        'Batch #${batch.batchNo}',
        'Updated batch details for ${batch.batchNo}',
        hospitalKey: key,
      );
    }
  }

  Future<void> deleteBatch(
    int id,
    String batchNo,
    int medicineId, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT stock_qty FROM medicine_batches WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    ).get();
    if (rows.isEmpty) return;

    final qty = (rows.first.data['stock_qty'] as int?) ?? 0;
    final affected = await db.customUpdate(
      'DELETE FROM medicine_batches WHERE id = ? AND hospital_key = ?',
      variables: [Variable<int>(id), Variable<String>(key)],
    );
    if (affected > 0 && qty > 0 && medicineId > 0) {
      await db.customUpdate(
        'UPDATE medicines SET stock_qty = MAX(0, stock_qty - ?) WHERE id = ? AND hospital_key = ?',
        variables: [
          Variable<int>(qty),
          Variable<int>(medicineId),
          Variable<String>(key),
        ],
      );
    }
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'BATCH_DELETE',
        'Batch #$batchNo',
        'Removed batch $batchNo (deducted $qty units from master stock)',
        hospitalKey: key,
      );
    }
  }

  // Suppliers & Vendors
  Future<List<SupplierModel>> getAllSuppliers({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM suppliers WHERE hospital_key = ? ORDER BY id ASC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => SupplierModel.fromMap(r.data)).toList();
  }

  Future<void> insertSupplier(
    SupplierModel supplier, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final uuid = supplier.uuid.isNotEmpty
        ? supplier.uuid
        : 'sup-${DateTime.now().millisecondsSinceEpoch}';
    await db.customStatement(
      '''
      INSERT INTO suppliers (hospital_key, uuid, name, contact_person, phone, email, address, gst_no, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        key,
        uuid,
        supplier.name,
        supplier.contactPerson,
        supplier.phone,
        supplier.email,
        supplier.address,
        supplier.gstNo,
        now,
        now,
      ],
    );
    await insertAuditLog(
      'pharmacy',
      'SUPPLIER_ADD',
      'Supplier #${supplier.name}',
      'Added pharmaceutical vendor ${supplier.name}',
      hospitalKey: key,
    );
  }

  Future<void> updateSupplier(
    SupplierModel supplier, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (supplier.id <= 0 ||
        supplier.name.trim().isEmpty ||
        supplier.phone.trim().isEmpty) {
      throw ArgumentError('Supplier ID, name, and phone are required.');
    }
    final now = DateTime.now().toIso8601String();
    final affected = await db.customUpdate(
      '''
      UPDATE suppliers SET name = ?,
        contact_person = ?,
        phone = ?,
        email = ?,
        address = ?,
        gst_no = ?, updated_at = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<String>(supplier.name.trim()),
        Variable<String>(supplier.contactPerson.trim()),
        Variable<String>(supplier.phone.trim()),
        Variable<String>(supplier.email.trim()),
        Variable<String>(supplier.address.trim()),
        Variable<String>(supplier.gstNo.trim()),
        Variable<String>(now),
        Variable<int>(supplier.id),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'pharmacy',
        'SUPPLIER_UPDATE',
        'Supplier #${supplier.name}',
        'Updated pharmaceutical vendor ${supplier.name}',
        hospitalKey: key,
      );
    }
  }

  // Purchases / Stock Inward (GRN)
  Future<List<PurchaseOrderModel>> getAllPurchases({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM purchases WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) {
      final data = Map<String, dynamic>.from(r.data);
      if (data['items_json'] != null && data['items_json'] is String) {
        try {
          data['items'] = jsonDecode(data['items_json'] as String);
        } catch (_) {}
      }
      return PurchaseOrderModel.fromMap(data);
    }).toList();
  }

  Future<void> recordStockInward(
    PurchaseOrderModel po, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (po.invoiceNo.trim().isEmpty ||
        po.items.isEmpty ||
        po.totalAmountPaise < 0) {
      throw ArgumentError(
          'A GRN number, at least one item, and a valid total are required.');
    }
    for (final item in po.items) {
      if (item.qty <= 0 ||
          item.unitPricePaise < 0 ||
          item.mrpPaise < 0 ||
          item.batchNo.trim().isEmpty ||
          item.expiryDate.trim().isEmpty ||
          item.medicineId <= 0) {
        throw ArgumentError(
            'Each stock-inward line must have a medicine, batch, expiry, positive quantity, and valid prices.');
      }
    }
    final now = DateTime.now().toIso8601String();
    final itemsJson = jsonEncode(po.items.map((i) => i.toMap()).toList());
    await db.transaction(() async {
      final duplicate = await db.customSelect(
        'SELECT id FROM purchases WHERE hospital_key = ? AND lower(invoice_no) = lower(?) LIMIT 1',
        variables: [
          Variable<String>(key),
          Variable<String>(po.invoiceNo.trim())
        ],
      ).get();
      if (duplicate.isNotEmpty) {
        throw StateError(
            'A stock inward record already exists for this invoice number.');
      }
      if (po.supplierId > 0) {
        final supplierCheck = await db.customSelect(
          'SELECT hospital_key FROM suppliers WHERE id = ? LIMIT 1',
          variables: [Variable<int>(po.supplierId)],
        ).get();
        if (supplierCheck.isNotEmpty &&
            supplierCheck.first.data['hospital_key'] != key) {
          throw const TenantContextException(
            'Cannot record stock inward for a supplier belonging to another hospital.',
          );
        }
      }
      await db.customStatement(
        '''
        INSERT INTO purchases (hospital_key, invoice_no, supplier_id, supplier_name, invoice_date, total_amount_paise, status, items_json, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key,
          po.invoiceNo,
          po.supplierId,
          po.supplierName,
          po.invoiceDate,
          po.totalAmountPaise,
          po.status,
          itemsJson,
          now,
        ],
      );

      for (final item in po.items) {
        final medicine = await db.customSelect(
          'SELECT id FROM medicines WHERE id = ? AND hospital_key = ? LIMIT 1',
          variables: [Variable<int>(item.medicineId), Variable<String>(key)],
        ).get();
        if (medicine.isEmpty) {
          throw StateError('The selected medicine no longer exists.');
        }
        await db.customUpdate(
          'UPDATE medicines SET stock_qty = stock_qty + ?, mrp_paise = ?, updated_at = ? '
          'WHERE id = ? AND hospital_key = ?',
          variables: [
            Variable<int>(item.qty),
            Variable<int>(item.mrpPaise),
            Variable<String>(now),
            Variable<int>(item.medicineId),
            Variable<String>(key),
          ],
        );

        final batchRes = await db.customSelect(
          'SELECT id, stock_qty FROM medicine_batches '
          'WHERE hospital_key = ? AND medicine_id = ? AND batch_no = ?',
          variables: [
            Variable<String>(key),
            Variable<int>(item.medicineId),
            Variable<String>(item.batchNo),
          ],
        ).get();
        if (batchRes.isNotEmpty) {
          final batchId = batchRes.first.data['id'] as int;
          await db.customUpdate(
            'UPDATE medicine_batches SET stock_qty = stock_qty + ?, mrp_paise = ?, cost_paise = ?, expiry_date = ? '
            'WHERE id = ? AND hospital_key = ?',
            variables: [
              Variable<int>(item.qty),
              Variable<int>(item.mrpPaise),
              Variable<int>(item.unitPricePaise),
              Variable<String>(item.expiryDate),
              Variable<int>(batchId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO medicine_batches (hospital_key, medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              item.medicineId,
              item.medicineName,
              item.batchNo,
              item.expiryDate,
              item.qty,
              item.mrpPaise,
              item.unitPricePaise,
              now,
            ],
          );
        }
      }

      await insertAuditLog(
        'pharmacy',
        'STOCK_INWARD',
        'Inward #${po.invoiceNo}',
        'Stock inward recorded from ${po.supplierName} (${po.items.length} lines, ${po.totalFormatted})',
        hospitalKey: key,
      );
    });
  }

  // Stock Adjustments (Wastage / Breakage / Physical Count Audit)
  Future<List<StockAdjustmentModel>> getAllStockAdjustments({
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM stock_adjustments WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => StockAdjustmentModel.fromMap(r.data)).toList();
  }

  Future<void> recordStockAdjustment({
    required int medicineId,
    required int batchId,
    required String medicineName,
    required int adjustmentQty,
    required String reason,
    String adjustedBy = 'Pharmacist',
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (adjustmentQty == 0 || reason.trim().isEmpty) {
      throw ArgumentError('A non-zero adjustment and reason are required.');
    }
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      final medicineRows = await db.customSelect(
        'SELECT stock_qty FROM medicines WHERE id = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<int>(medicineId), Variable<String>(key)],
      ).get();
      if (medicineRows.isEmpty) {
        throw StateError('The selected medicine no longer exists.');
      }
      final medicineQty = medicineRows.first.data['stock_qty'] as int? ?? 0;
      if (adjustmentQty < 0 && adjustmentQty.abs() > medicineQty) {
        throw StateError('Adjustment exceeds the recorded medicine stock.');
      }

      final batchRows = await db.customSelect(
        'SELECT batch_no, stock_qty FROM medicine_batches '
        'WHERE id = ? AND medicine_id = ? AND hospital_key = ? LIMIT 1',
        variables: [
          Variable<int>(batchId),
          Variable<int>(medicineId),
          Variable<String>(key),
        ],
      ).get();
      if (batchRows.isEmpty) {
        throw StateError('The selected stock batch was not found.');
      }
      final batchNo = batchRows.first.data['batch_no'] as String? ?? '';
      final batchQty = batchRows.first.data['stock_qty'] as int? ?? 0;
      if (adjustmentQty < 0 && adjustmentQty.abs() > batchQty) {
        throw StateError('Adjustment exceeds the recorded batch stock.');
      }

      await db.customStatement(
        '''
        INSERT INTO stock_adjustments
          (hospital_key, medicine_id, medicine_name, batch_no, adjustment_qty, reason, adjusted_by, adjusted_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key,
          medicineId,
          medicineName,
          batchNo,
          adjustmentQty,
          reason,
          adjustedBy,
          now
        ],
      );

      if (adjustmentQty < 0) {
        await db.customUpdate(
          'UPDATE medicines SET stock_qty = MAX(0, stock_qty - ?), updated_at = ? '
          'WHERE id = ? AND hospital_key = ?',
          variables: [
            Variable<int>(adjustmentQty.abs()),
            Variable<String>(now),
            Variable<int>(medicineId),
            Variable<String>(key),
          ],
        );
        await db.customUpdate(
          'UPDATE medicine_batches SET stock_qty = MAX(0, stock_qty - ?) '
          'WHERE id = ? AND medicine_id = ? AND hospital_key = ?',
          variables: [
            Variable<int>(adjustmentQty.abs()),
            Variable<int>(batchId),
            Variable<int>(medicineId),
            Variable<String>(key),
          ],
        );
      } else {
        await db.customUpdate(
          'UPDATE medicines SET stock_qty = stock_qty + ?, updated_at = ? '
          'WHERE id = ? AND hospital_key = ?',
          variables: [
            Variable<int>(adjustmentQty),
            Variable<String>(now),
            Variable<int>(medicineId),
            Variable<String>(key),
          ],
        );
        await db.customUpdate(
          'UPDATE medicine_batches SET stock_qty = stock_qty + ? '
          'WHERE id = ? AND medicine_id = ? AND hospital_key = ?',
          variables: [
            Variable<int>(adjustmentQty),
            Variable<int>(batchId),
            Variable<int>(medicineId),
            Variable<String>(key),
          ],
        );
      }

      await insertAuditLog(
        'pharmacy',
        'ADJUSTMENT',
        'Stock Adjustment #$medicineName',
        'Adjusted $adjustmentQty units of $medicineName (Batch: $batchNo). Reason: $reason',
        hospitalKey: key,
      );
    });
  }

  // Billing
  Future<List<InvoiceModel>> getAllInvoices({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM invoices WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => InvoiceModel.fromMap(r.data)).toList();
  }

  Future<InvoiceModel?> getInvoiceById(
    String invoiceNo, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM invoices WHERE hospital_key = ? AND (invoice_no = ? OR CAST(id AS TEXT) = ?)',
      variables: [
        Variable<String>(key),
        Variable<String>(invoiceNo),
        Variable<String>(invoiceNo),
      ],
    ).get();
    if (rows.isEmpty) return null;
    return InvoiceModel.fromMap(rows.first.data);
  }

  Future<void> quickDischargePatient(
    int admissionId,
    String bedNo, {
    String admissionUuid = '',
    String summary = '',
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      "UPDATE ipd_admissions SET status = 'Discharged' WHERE id = ? AND hospital_key = ?",
      variables: [Variable<int>(admissionId), Variable<String>(key)],
    );
    if (affected <= 0) return;

    if (bedNo.isNotEmpty) {
      await updateBedStatus(bedNo, 'Cleaning', hospitalKey: key);
    }
    await insertAuditLog(
      'ipd',
      'DISCHARGE',
      'Admission #$admissionId',
      'Patient discharged from bed $bedNo. Bed marked for cleaning.',
      hospitalKey: key,
    );
    if (admissionUuid.isNotEmpty) {
      final stableOperationId = 'ipd_discharge_$admissionUuid';
      await enqueueSyncOperation(
        operationId: stableOperationId,
        resourceType: 'ipd-discharge',
        method: 'POST',
        path: '/api/ipd/admissions/$admissionUuid/discharge',
        payloadJson: jsonEncode({
          'uuid': admissionUuid,
          'disposition': 'HOME',
          'summary': summary.isEmpty
              ? 'Discharge processed from CareSync IPD.'
              : summary,
        }),
        hospitalKey: key,
      );
    }
  }

  Future<void> updateIpdAdmission(
    IpdAdmissionModel admission, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final notesJson = jsonEncode(admission.notes);
    final medsJson = jsonEncode(admission.medications);
    final affected = await db.customUpdate(
      '''
      UPDATE ipd_admissions SET
        patient_name = ?,
        uhid = ?,
        ward = ?,
        bed_no = ?,
        doctor_name = ?,
        admit_date = ?,
        days = ?,
        diagnosis = ?,
        status = ?,
        deposit_paise = ?,
        notes_json = ?,
        medications_json = ?
      WHERE id = ? AND hospital_key = ?
      ''',
      variables: [
        Variable<String>(admission.patientName),
        Variable<String>(admission.uhid),
        Variable<String>(admission.ward),
        Variable<String>(admission.bedNo),
        Variable<String>(admission.doctorName),
        Variable<String>(admission.admitDate),
        Variable<int>(admission.days),
        Variable<String>(admission.diagnosis),
        Variable<String>(admission.status),
        Variable<int>(admission.depositPaise),
        Variable<String>(notesJson),
        Variable<String>(medsJson),
        Variable<int>(admission.id),
        Variable<String>(key),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'ipd',
        'UPDATE',
        'Admission #${admission.patientName}',
        'Updated IPD admission record for ${admission.patientName}',
        hospitalKey: key,
      );
    }
  }

  Future<void> cancelIpdAdmission({
    required IpdAdmissionModel admission,
    required String reason,
    required String actor,
    required bool remoteSession,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty) {
      throw ArgumentError('Cancellation reason is required');
    }
    await db.transaction(() async {
      final rows = await db.customSelect(
        'SELECT * FROM ipd_admissions WHERE id = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<int>(admission.id), Variable<String>(key)],
      ).get();
      if (rows.isEmpty) throw StateError('Admission not found');
      final local = rows.first.data;
      final status = (local['status']?.toString() ?? '').toUpperCase();
      if (status == 'DISCHARGED') {
        throw StateError('Discharged admissions cannot be cancelled');
      }
      if (status == 'CANCELLED') return;
      final noteData = IpdAdmissionModel.fromMap(local);
      if (noteData.notes.isNotEmpty || noteData.medications.isNotEmpty) {
        throw StateError(
            'Admissions with nursing or treatment records cannot be cancelled');
      }

      final uuid = local['uuid']?.toString() ?? '';
      final careSyncRows = uuid.isEmpty
          ? <QueryRow>[]
          : await db.customSelect(
              '''
              SELECT status, attempts FROM sync_outbox
              WHERE hospital_key = ?
                AND resource_type IN ('ipd-nursing-note','ipd-treatment','ipd-discharge')
                AND path LIKE ?
              ''',
              variables: [
                Variable<String>(key),
                Variable<String>('/api/ipd/admissions/$uuid/%'),
              ],
            ).get();
      if (careSyncRows.any((row) =>
          row.data['status'] == 'completed' ||
          (row.data['attempts'] as int? ?? 0) > 0)) {
        throw StateError(
            'A care operation may already have reached the server; synchronize before cancelling.');
      }
      final createRows = uuid.isEmpty
          ? <QueryRow>[]
          : await db.customSelect(
              'SELECT status, attempts FROM sync_outbox WHERE operation_id = ? AND hospital_key = ? LIMIT 1',
              variables: [Variable<String>(uuid), Variable<String>(key)],
            ).get();
      final createPending =
          createRows.isNotEmpty && createRows.first.data['status'] == 'pending';
      final attempts = createRows.isEmpty
          ? 0
          : (createRows.first.data['attempts'] as int? ?? 0);
      final definitelyUnsent = (createPending && attempts == 0) ||
          (!remoteSession && createRows.isEmpty);

      await db.customUpdate(
        "UPDATE ipd_admissions SET status = 'CANCELLED' WHERE id = ? AND hospital_key = ?",
        variables: [Variable<int>(admission.id), Variable<String>(key)],
      );
      if (uuid.isNotEmpty) {
        await db.customUpdate(
          '''
          UPDATE sync_outbox SET status = 'cancelled'
          WHERE hospital_key = ? AND status = 'pending' AND attempts = 0
            AND resource_type IN ('ipd-nursing-note','ipd-treatment','ipd-discharge')
            AND path LIKE ?
          ''',
          variables: [
            Variable<String>(key),
            Variable<String>('/api/ipd/admissions/$uuid/%'),
          ],
        );
        if (definitelyUnsent) {
          await db.customUpdate(
            "UPDATE sync_outbox SET status = 'cancelled' "
            "WHERE operation_id = ? AND hospital_key = ? AND status = 'pending' AND attempts = 0",
            variables: [Variable<String>(uuid), Variable<String>(key)],
          );
          if (createRows.isNotEmpty &&
              createRows.first.data['status'] == 'failed' &&
              attempts == 0) {
            await db.customUpdate(
              "UPDATE sync_outbox SET status='cancelled' WHERE operation_id = ? AND hospital_key = ?",
              variables: [Variable<String>(uuid), Variable<String>(key)],
            );
          }
        } else {
          await db.customUpdate(
            "UPDATE sync_outbox SET status='pending' WHERE operation_id = ? AND hospital_key = ? AND status='failed'",
            variables: [Variable<String>(uuid), Variable<String>(key)],
          );
          final cancelId = 'ipd-cancel-$uuid';
          final payload = jsonEncode({'reason': trimmedReason});
          await db.customStatement(
            '''
            INSERT OR IGNORE INTO sync_outbox
              (operation_id, hospital_key, resource_type, method, path, payload_json, created_at)
            VALUES (?, ?, 'ipd-cancel', 'POST', ?, ?, ?)
            ''',
            [
              cancelId,
              key,
              '/api/ipd/admissions/$uuid/cancel',
              payload,
              DateTime.now().toUtc().toIso8601String(),
            ],
          );
          await db.customUpdate(
            "UPDATE sync_outbox SET status='pending', last_error=NULL WHERE operation_id = ? AND hospital_key = ? AND status='failed'",
            variables: [Variable<String>(cancelId), Variable<String>(key)],
          );
        }
      }

      final bedNo = local['bed_no']?.toString() ?? '';
      final patientName = local['patient_name']?.toString() ?? '';
      final uhid = local['uhid']?.toString() ?? '';
      if (bedNo.isNotEmpty) {
        await db.customUpdate(
          '''
          UPDATE beds SET status='Available', patient_name=NULL, uhid=NULL
          WHERE hospital_key = ? AND bed_no = ? AND LOWER(status)='occupied'
            AND COALESCE(patient_name,'') = ?
            AND COALESCE(uhid,'') = ?
          ''',
          variables: [
            Variable<String>(key),
            Variable<String>(bedNo),
            Variable<String>(patientName),
            Variable<String>(uhid),
          ],
        );
      }
      await insertAuditLog(
        actor,
        'CANCEL',
        'Admission #${admission.id}',
        'Cancelled IPD admission for $patientName; reason: $trimmedReason',
        hospitalKey: key,
      );
    });
  }

  Future<void> deleteIpdAdmission(
    int id,
    String bedNo,
    String patientName, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      final rows = await db.customSelect(
        'SELECT * FROM ipd_admissions WHERE id = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<int>(id), Variable<String>(key)],
      ).get();

      if (rows.isEmpty) {
        throw StateError('IPD admission not found: $id');
      }

      final admission = rows.first.data;
      final actualBedNo = admission['bed_no']?.toString() ?? '';
      final actualPatientName = admission['patient_name']?.toString() ?? '';
      final uhid = admission['uhid']?.toString() ?? '';

      if (actualBedNo != bedNo || actualPatientName != patientName) {
        throw StateError('IPD admission details do not match');
      }

      if (actualBedNo.isNotEmpty) {
        await db.customUpdate(
          '''
          UPDATE beds
          SET status = 'Available', patient_name = NULL, uhid = NULL
          WHERE hospital_key = ?
            AND bed_no = ?
            AND LOWER(status) = 'occupied'
            AND COALESCE(patient_name, '') = ?
            AND COALESCE(uhid, '') = ?
          ''',
          variables: [
            Variable<String>(key),
            Variable<String>(actualBedNo),
            Variable<String>(actualPatientName),
            Variable<String>(uhid),
          ],
        );
      }

      await db.customUpdate(
        'DELETE FROM ipd_admissions WHERE id = ? AND hospital_key = ?',
        variables: [Variable<int>(id), Variable<String>(key)],
      );

      await insertAuditLog(
        'admin',
        'DELETE',
        'IPD Admission #$id',
        'Deleted admission for $actualPatientName and released bed $actualBedNo',
        hospitalKey: key,
      );
    });
  }

  Future<void> insertInvoice(
    InvoiceModel invoice, {
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final itemsJson = jsonEncode(invoice.items);
    final effectiveUuid =
        invoice.uuid.isNotEmpty ? invoice.uuid : const Uuid().v4();
    await db.transaction(() async {
      // Idempotently avoid duplicate local rows when mirroring canonical server
      // invoices or retrying an already-saved receipt.
      final existing = (invoice.serverId != null && invoice.serverId! > 0)
          ? await db.customSelect(
              '''
              SELECT id FROM invoices
              WHERE hospital_key = ?
                AND (server_id = ? OR invoice_no = ? OR (uuid IS NOT NULL AND uuid != '' AND uuid = ?))
              LIMIT 1
              ''',
              variables: [
                Variable<String>(key),
                Variable<int>(invoice.serverId!),
                Variable<String>(invoice.invoiceNo),
                Variable<String>(effectiveUuid),
              ],
            ).get()
          : await db.customSelect(
              '''
              SELECT id FROM invoices
              WHERE hospital_key = ?
                AND (invoice_no = ? OR (uuid IS NOT NULL AND uuid != '' AND uuid = ?))
              LIMIT 1
              ''',
              variables: [
                Variable<String>(key),
                Variable<String>(invoice.invoiceNo),
                Variable<String>(effectiveUuid),
              ],
            ).get();

      if (existing.isNotEmpty) {
        final localId = (existing.first.data['id'] as num).toInt();
        await db.customUpdate(
          '''
          UPDATE invoices SET
            server_id = CASE WHEN ? > 0 THEN ? ELSE server_id END,
            uuid = ?,
            patient_uuid = CASE WHEN ? != '' THEN ? ELSE patient_uuid END,
            invoice_no = ?,
            patient_name = ?,
            uhid = ?,
            bill_type = ?,
            subtotal_paise = ?,
            tax_paise = ?,
            total_paise = ?,
            paid_paise = ?,
            due_paise = ?,
            payment_mode = ?,
            status = ?,
            date_time = ?,
            items_json = ?
          WHERE id = ? AND hospital_key = ?
          ''',
          variables: [
            Variable<int>(invoice.serverId ?? 0),
            Variable<int>(invoice.serverId ?? 0),
            Variable<String>(effectiveUuid),
            Variable<String>(invoice.patientUuid),
            Variable<String>(invoice.patientUuid),
            Variable<String>(invoice.invoiceNo),
            Variable<String>(invoice.patientName),
            Variable<String>(invoice.uhid),
            Variable<String>(invoice.billType),
            Variable<int>(invoice.subtotalPaise),
            Variable<int>(invoice.taxPaise),
            Variable<int>(invoice.totalPaise),
            Variable<int>(invoice.paidPaise),
            Variable<int>(invoice.duePaise),
            Variable<String>(invoice.paymentMode),
            Variable<String>(invoice.status),
            Variable<String>(invoice.dateTime),
            Variable<String>(itemsJson),
            Variable<int>(localId),
            Variable<String>(key),
          ],
        );
      } else {
        await db.customStatement(
          '''
          INSERT INTO invoices (hospital_key, server_id, uuid, patient_uuid, invoice_no, patient_name, uhid, bill_type, subtotal_paise, tax_paise, total_paise, paid_paise, due_paise, payment_mode, status, date_time, items_json, created_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            key,
            invoice.serverId,
            effectiveUuid,
            invoice.patientUuid,
            invoice.invoiceNo,
            invoice.patientName,
            invoice.uhid,
            invoice.billType,
            invoice.subtotalPaise,
            invoice.taxPaise,
            invoice.totalPaise,
            invoice.paidPaise,
            invoice.duePaise,
            invoice.paymentMode,
            invoice.status,
            invoice.dateTime,
            itemsJson,
            now,
          ],
        );
        await insertAuditLog(
          'accounts',
          'INVOICE',
          'Invoice #${invoice.invoiceNo}',
          'Generated invoice ${invoice.invoiceNo} for ${invoice.patientName} total ₹${(invoice.totalPaise / 100).toStringAsFixed(2)}',
          hospitalKey: key,
        );
      }
      if (!enqueueSync) return;
      final lowerBillType = invoice.billType.toLowerCase();
      final invoiceType = lowerBillType.contains('lab')
          ? 'lab'
          : lowerBillType.contains('pharmacy')
              ? 'pharmacy'
              : lowerBillType.contains('ipd')
                  ? 'ipd'
                  : 'opd';
      num parseLooseNum(dynamic raw, num fallback) {
        if (raw is num) return raw;
        if (raw is String) {
          final cleaned = raw.replaceAll(RegExp(r'[^0-9.\-]'), '');
          if (cleaned.isNotEmpty) {
            return num.tryParse(cleaned) ?? fallback;
          }
        }
        return fallback;
      }

      final normalizedItems = invoice.items.map((item) {
        final qty = parseLooseNum(item['qty'] ?? item['quantity'], 1)
            .toInt()
            .clamp(1, 1000000);
        final ratePaise = item['unit_price_paise'] != null ||
                item['unitPricePaise'] != null ||
                item['ratePaise'] != null
            ? parseLooseNum(
                item['unit_price_paise'] ??
                    item['unitPricePaise'] ??
                    item['ratePaise'],
                invoice.totalPaise,
              ).toInt()
            : item['rate'] != null
                ? (parseLooseNum(item['rate'], invoice.totalPaise / 100.0)
                            .toDouble() *
                        100)
                    .round()
                : invoice.totalPaise;
        return {
          'itemType': item['item_type']?.toString() ??
              item['itemType']?.toString() ??
              'service',
          'itemId': item['item_id'] ?? item['itemId'],
          'description':
              (item['description'] ?? item['desc'] ?? '${invoice.billType} Fee')
                  .toString(),
          'qty': qty,
          'unitPricePaise': ratePaise.clamp(0, 1000000000000),
          'discountPaise':
              parseLooseNum(item['discount_paise'] ?? item['discountPaise'], 0)
                  .toInt(),
          'taxRatePct':
              parseLooseNum(item['tax_rate_pct'] ?? item['taxRatePct'], 0.0)
                  .toDouble(),
        };
      }).toList();
      if (normalizedItems.isEmpty) {
        normalizedItems.add({
          'itemType': 'service',
          'itemId': null,
          'description': '${invoice.billType} Fee',
          'qty': 1,
          'unitPricePaise': invoice.totalPaise,
          'discountPaise': 0,
          'taxRatePct': 0.0,
        });
      }
      await enqueueSyncOperation(
        operationId: effectiveUuid,
        resourceType: 'invoice',
        method: 'POST',
        path: '/api/billing/invoices',
        payloadJson: jsonEncode({
          'uuid': effectiveUuid,
          'invoiceNo': invoice.invoiceNo,
          'patientId': invoice.patientId,
          'patientUuid': invoice.patientUuid,
          'patientName': invoice.patientName,
          'uhid': invoice.uhid,
          'invoiceType': invoiceType,
          'discountPaise': invoice.discountPaise,
          'discountReason':
              invoice.discountReason.isEmpty ? null : invoice.discountReason,
          'notes': invoice.notes.isEmpty ? null : invoice.notes,
          'items': normalizedItems,
          if (invoice.paidPaise > 0) 'initialPaidPaise': invoice.paidPaise,
          if (invoice.paidPaise > 0) 'initialPaymentMode': invoice.paymentMode,
          if (invoice.paidPaise > 0) 'paymentIdempotencyKey': const Uuid().v4(),
        }),
        hospitalKey: key,
      );
    });
  }

  Future<void> saveInvoiceServerMapping({
    required String localInvoiceNo,
    required int serverId,
    required String serverInvoiceNo,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      await db.customUpdate(
        'UPDATE invoices SET server_id = ?, invoice_no = ? WHERE invoice_no = ? AND hospital_key = ?',
        variables: [
          Variable<int>(serverId),
          Variable<String>(serverInvoiceNo),
          Variable<String>(localInvoiceNo),
          Variable<String>(key),
        ],
      );
      final followUps = await db.customSelect(
        "SELECT operation_id, payload_json FROM sync_outbox WHERE hospital_key = ? AND status = 'pending' AND resource_type = 'payment'",
        variables: [Variable<String>(key)],
      ).get();
      for (final op in followUps) {
        try {
          final decoded = jsonDecode(op.data['payload_json'] as String);
          if (decoded is Map && decoded['invoiceNo'] == localInvoiceNo) {
            decoded['invoiceNo'] = serverInvoiceNo;
            decoded['serverId'] = serverId;
            final opId = op.data['operation_id'] as String;
            await db.customUpdate(
              'UPDATE sync_outbox SET path = ?, payload_json = ? WHERE operation_id = ? AND hospital_key = ?',
              variables: [
                Variable<String>('/api/billing/invoices/$serverId/payments'),
                Variable<String>(jsonEncode(decoded)),
                Variable<String>(opId),
                Variable<String>(key),
              ],
            );
          }
        } catch (_) {}
      }
    });
  }

  Future<void> upsertRemoteInvoicesCache(
    List<InvoiceModel> remoteInvoices, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
      for (final inv in remoteInvoices) {
        final serverId = inv.effectiveServerId;
        final existing = await db.customSelect(
          'SELECT id FROM invoices WHERE hospital_key = ? AND (server_id = ? OR invoice_no = ?) LIMIT 1',
          variables: [
            Variable<String>(key),
            Variable<int>(serverId),
            Variable<String>(inv.invoiceNo),
          ],
        ).get();
        final itemsJson = jsonEncode(inv.items);
        if (existing.isNotEmpty) {
          final localId = (existing.first.data['id'] as num).toInt();
          await db.customUpdate(
            '''
            UPDATE invoices SET
              server_id = ?,
              uuid = ?,
              invoice_no = ?,
              patient_name = ?,
              uhid = ?,
              bill_type = ?,
              subtotal_paise = ?,
              tax_paise = ?,
              total_paise = ?,
              paid_paise = ?,
              due_paise = ?,
              payment_mode = ?,
              status = ?,
              date_time = ?,
              items_json = ?
            WHERE id = ? AND hospital_key = ?
            ''',
            variables: [
              Variable<int>(serverId),
              Variable<String>(inv.uuid),
              Variable<String>(inv.invoiceNo),
              Variable<String>(inv.patientName),
              Variable<String>(inv.uhid),
              Variable<String>(inv.billType),
              Variable<int>(inv.subtotalPaise),
              Variable<int>(inv.taxPaise),
              Variable<int>(inv.totalPaise),
              Variable<int>(inv.paidPaise),
              Variable<int>(inv.duePaise),
              Variable<String>(inv.paymentMode),
              Variable<String>(inv.status),
              Variable<String>(inv.dateTime),
              Variable<String>(itemsJson),
              Variable<int>(localId),
              Variable<String>(key),
            ],
          );
        } else {
          await db.customStatement(
            '''
            INSERT INTO invoices (hospital_key, server_id, uuid, patient_uuid, invoice_no, patient_name, uhid, bill_type, subtotal_paise, tax_paise, total_paise, paid_paise, due_paise, payment_mode, status, date_time, items_json, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''',
            [
              key,
              serverId,
              inv.uuid,
              inv.patientUuid,
              inv.invoiceNo,
              inv.patientName,
              inv.uhid,
              inv.billType,
              inv.subtotalPaise,
              inv.taxPaise,
              inv.totalPaise,
              inv.paidPaise,
              inv.duePaise,
              inv.paymentMode,
              inv.status,
              inv.dateTime,
              itemsJson,
              inv.createdAt.isNotEmpty ? inv.createdAt : now,
            ],
          );
        }
      }
    });
  }

  Future<void> updateInvoiceStatus(
    String invoiceNo,
    String status,
    int paidPaise, {
    String paymentMode = 'Cash',
    String? hospitalKey,
    bool enqueueSync = true,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      final rows = await db.customSelect(
        'SELECT server_id, paid_paise, total_paise FROM invoices WHERE invoice_no = ? AND hospital_key = ? LIMIT 1',
        variables: [Variable<String>(invoiceNo), Variable<String>(key)],
      ).get();
      final prevPaid = rows.isNotEmpty
          ? ((rows.first.data['paid_paise'] as num?)?.toInt() ?? 0)
          : 0;
      final serverId = rows.isNotEmpty
          ? (rows.first.data['server_id'] as num?)?.toInt()
          : null;
      final affected = await db.customUpdate(
        '''
        UPDATE invoices SET status = ?, paid_paise = ?, due_paise = MAX(0, total_paise - ?)
        WHERE invoice_no = ? AND hospital_key = ?
        ''',
        variables: [
          Variable<String>(status),
          Variable<int>(paidPaise),
          Variable<int>(paidPaise),
          Variable<String>(invoiceNo),
          Variable<String>(key),
        ],
      );
      if (affected <= 0) return;

      await insertAuditLog(
        'accounts',
        'UPDATE',
        'Invoice #$invoiceNo',
        'Updated payment status to $status (Paid ₹${(paidPaise / 100).toStringAsFixed(2)})',
        hospitalKey: key,
      );
      final deltaPaise = paidPaise - prevPaid;
      if (!enqueueSync || deltaPaise <= 0) return;

      final paymentOpKey = const Uuid().v4();
      await enqueueSyncOperation(
        operationId: paymentOpKey,
        resourceType: 'payment',
        method: 'POST',
        path: (serverId != null && serverId > 0)
            ? '/api/billing/invoices/$serverId/payments'
            : '/api/billing/invoices/resolve/payments',
        payloadJson: jsonEncode({
          'invoiceNo': invoiceNo,
          if (serverId != null && serverId > 0) 'serverId': serverId,
          'paymentMode': paymentMode,
          'amountPaise': deltaPaise,
          'idempotencyKey': paymentOpKey,
        }),
        hospitalKey: key,
      );
    });
  }

  Future<void> deleteInvoice(
    int id,
    String invoiceNo, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final affected = await db.customUpdate(
      'DELETE FROM invoices WHERE hospital_key = ? AND (id = ? OR invoice_no = ?)',
      variables: [
        Variable<String>(key),
        Variable<int>(id),
        Variable<String>(invoiceNo),
      ],
    );
    if (affected > 0) {
      await insertAuditLog(
        'accounts',
        'VOID',
        'Invoice #$invoiceNo',
        'Voided/Deleted invoice $invoiceNo',
        hospitalKey: key,
      );
    }
  }

  // Audit Logs
  Future<List<AuditLogModel>> getAllAuditLogs({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await db.customSelect(
      'SELECT * FROM audit_logs WHERE hospital_key = ? ORDER BY id DESC',
      variables: [Variable<String>(key)],
    ).get();
    return rows.map((r) => AuditLogModel.fromMap(r.data)).toList();
  }

  Future<void> insertAuditLog(
    String user,
    String action,
    String entity,
    String details, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final now = DateTime.now().toIso8601String();
    final timeStr =
        'Today, ${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}';
    await db.customStatement(
      '''
      INSERT INTO audit_logs (hospital_key, user_name, action, entity, details, timestamp, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [key, user, action, entity, details, timeStr, now],
    );
  }

  // Dashboard Aggregates
  Future<Map<String, dynamic>> getDashboardStats({
    String? targetDate,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final today =
        targetDate ?? DateTime.now().toIso8601String().substring(0, 10);

    // 1. Today's OPD Visits & Distinct Patients
    final opdVisitsTodayRow = await db.customSelect(
      '''
      SELECT
        COUNT(*) as total_visits,
        COUNT(DISTINCT uhid) as distinct_patients
      FROM opd_visits
      WHERE hospital_key = ?
        AND (substr(COALESCE(NULLIF(created_at, ''), ''), 1, 10) = ?)
        AND LOWER(status) != 'cancelled'
      ''',
      variables: [Variable<String>(key), Variable<String>(today)],
    ).getSingle();

    final appointmentsRow = await db.customSelect(
      '''
      SELECT count(*) as count FROM appointments
      WHERE hospital_key = ?
        AND (substr(COALESCE(NULLIF(date, ''), ''), 1, 10) = ?)
        AND LOWER(status) != 'cancelled'
      ''',
      variables: [Variable<String>(key), Variable<String>(today)],
    ).getSingle();

    final admissionsRow = await db.customSelect(
      "SELECT count(*) as count FROM ipd_admissions WHERE hospital_key = ? AND LOWER(status) = 'admitted'",
      variables: [Variable<String>(key)],
    ).getSingle();

    // 2. Today's Revenue (completed payments for invoices created/paid today, excluding cancelled)
    final revenueTodayRow = await db.customSelect(
      '''
      SELECT coalesce(sum(paid_paise), 0) as sum_paid FROM invoices
      WHERE hospital_key = ?
        AND (substr(COALESCE(NULLIF(created_at, ''), date_time), 1, 10) = ?)
        AND LOWER(status) != 'cancelled'
      ''',
      variables: [Variable<String>(key), Variable<String>(today)],
    ).getSingle();

    final int todayRevenuePaise =
        (revenueTodayRow.data['sum_paid'] as int?) ?? 0;

    final pharmacySalesRow = await db.customSelect(
      '''
      SELECT COALESCE(SUM(paid_paise), 0) AS sales
      FROM invoices
      WHERE hospital_key = ?
        AND substr(COALESCE(NULLIF(created_at, ''), date_time), 1, 10) = ?
        AND LOWER(bill_type) LIKE '%pharmacy%'
        AND LOWER(status) IN ('paid', 'completed')
      ''',
      variables: [Variable<String>(key), Variable<String>(today)],
    ).getSingle();
    final pharmacySalesPaise = (pharmacySalesRow.data['sales'] as int?) ?? 0;

    // 3. Bed Occupancy
    final totalBedsRow = await db.customSelect(
      'SELECT count(*) as count FROM beds WHERE hospital_key = ?',
      variables: [Variable<String>(key)],
    ).getSingle();
    final occupiedBedsRow = await db.customSelect(
      "SELECT count(*) as count FROM beds WHERE hospital_key = ? AND LOWER(status) = 'occupied'",
      variables: [Variable<String>(key)],
    ).getSingle();
    final availableBedsRow = await db.customSelect(
      "SELECT count(*) as count FROM beds WHERE hospital_key = ? AND LOWER(status) = 'available'",
      variables: [Variable<String>(key)],
    ).getSingle();

    final totalBeds = totalBedsRow.data['count'] as int;
    final occupiedBeds = occupiedBedsRow.data['count'] as int;
    int availableBeds = availableBedsRow.data['count'] as int;
    if (availableBeds == 0 && occupiedBeds < totalBeds) {
      availableBeds = totalBeds - occupiedBeds;
    }
    final occupancyPercentage =
        totalBeds > 0 ? ((occupiedBeds / totalBeds) * 100.0) : 0.0;

    // 4. Pending Lab Orders
    final pendingLabRow = await db.customSelect(
      '''
      SELECT count(*) as count FROM lab_orders
      WHERE hospital_key = ?
        AND LOWER(status) IN ('pending', 'pending collection', 'collected', 'processing')
        AND LOWER(status) NOT IN ('completed', 'cancelled', 'rejected', 'resulted', 'verified')
      ''',
      variables: [Variable<String>(key)],
    ).getSingle();

    final lowStockRow = await db.customSelect(
      'SELECT count(*) as count FROM medicines WHERE hospital_key = ? AND stock_qty <= reorder_level',
      variables: [Variable<String>(key)],
    ).getSingle();

    final int distinctOpd = opdVisitsTodayRow.data['distinct_patients'] as int;
    final int todayVisits = opdVisitsTodayRow.data['total_visits'] as int;

    return {
      'todayOpdPatients': distinctOpd,
      'todayOpdVisits': todayVisits,
      'todayAppointments': appointmentsRow.data['count'] as int,
      'currentAdmissions': admissionsRow.data['count'] as int,
      'todayRevenuePaise': todayRevenuePaise,
      'todayRevenue': todayRevenuePaise / 100.0,
      'pharmacySalesPaise': pharmacySalesPaise,
      'pharmacy_sales_formatted':
          '₹${(pharmacySalesPaise / 100).toStringAsFixed(2)}',
      'availableBeds': availableBeds,
      'totalBeds': totalBeds,
      'occupiedBeds': occupiedBeds,
      'occupancyPercentage': occupancyPercentage,
      'pendingLabOrders': pendingLabRow.data['count'] as int,
      'lowStockMedicines': lowStockRow.data['count'] as int,
    };
  }

  // Reports Aggregates
  Future<Map<String, dynamic>> getReportsData({
    String? from,
    String? to,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    const reportDate = "date(COALESCE(NULLIF(created_at, ''), date_time))";
    final invoiceWhere = StringBuffer('WHERE hospital_key = ?');
    final variables = <Variable<Object>>[Variable<String>(key)];
    if (from != null && to != null) {
      invoiceWhere.write(' AND $reportDate BETWEEN date(?) AND date(?)');
      variables.add(Variable<String>(from));
      variables.add(Variable<String>(to));
    } else if (from != null) {
      invoiceWhere.write(' AND $reportDate >= date(?)');
      variables.add(Variable<String>(from));
    } else if (to != null) {
      invoiceWhere.write(' AND $reportDate <= date(?)');
      variables.add(Variable<String>(to));
    }

    final revenueRow = await db.customSelect(
      '''
          SELECT
            COALESCE(SUM(CASE WHEN LOWER(status) NOT IN ('cancelled', 'canceled', 'void', 'voided') THEN paid_paise ELSE 0 END), 0) AS total,
            COALESCE(SUM(CASE WHEN LOWER(status) NOT IN ('cancelled', 'canceled', 'void', 'voided') THEN due_paise ELSE 0 END), 0) AS due
          FROM invoices $invoiceWhere
          ''',
      variables: variables,
    ).getSingle();

    final opdVisitsRow = await db.customSelect(
      'SELECT COUNT(*) AS count FROM opd_visits WHERE hospital_key = ?',
      variables: [Variable<String>(key)],
    ).getSingle();

    final admissionsRow = await db.customSelect(
      'SELECT COUNT(*) AS count FROM ipd_admissions WHERE hospital_key = ?',
      variables: [Variable<String>(key)],
    ).getSingle();

    final deptRows = await db.customSelect(
      '''
          SELECT
            bill_type,
            COUNT(*) AS tx_count,
            SUM(paid_paise) AS dept_total,
            MAX($reportDate) AS latest_date
          FROM invoices $invoiceWhere
          GROUP BY bill_type
          ''',
      variables: variables,
    ).get();

    final deptList = deptRows
        .map((r) => {
              'name': r.data['bill_type'] as String,
              'count': (r.data['tx_count'] as int).toString(),
              'totalPaise': (r.data['dept_total'] as int?) ?? 0,
              'transactionDate': r.data['latest_date']?.toString(),
            })
        .toList();

    return {
      'totalRevenuePaise': (revenueRow.data['total'] as int?) ?? 0,
      'totalDuePaise': (revenueRow.data['due'] as int?) ?? 0,
      'totalOpdVisits': opdVisitsRow.data['count'] as int,
      'totalAdmissions': admissionsRow.data['count'] as int,
      'departments': deptList,
    };
  }

  /// Wipes operational and clinical data ONLY for the active hospital (`hospitalKey`),
  /// never touching other hospitals' records or quarantined legacy rows.
  Future<void> clearAllData({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    await db.transaction(() async {
      for (final table in const [
        'opd_visits',
        'ipd_admissions',
        'appointments',
        'lab_orders',
        'invoices',
        'audit_logs',
        'stock_adjustments',
        'purchases',
        'patients',
        'patient_allergies',
        'sync_outbox',
        'opd_sync_mappings',
        'patient_sync_outbox',
        'patient_sync_states',
      ]) {
        await db.customStatement(
          'DELETE FROM $table WHERE hospital_key = ?',
          [key],
        );
      }
      await db.customStatement(
        "UPDATE beds SET status = 'Available', patient_name = '', uhid = '' WHERE hospital_key = ?",
        [key],
      );
      await insertAuditLog(
        'admin',
        'RESET',
        'Database',
        'All operational and clinical data cleared for active hospital.',
        hospitalKey: key,
      );
    });
  }
}
