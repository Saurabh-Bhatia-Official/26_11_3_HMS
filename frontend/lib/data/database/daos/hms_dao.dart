import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:uuid/uuid.dart';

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

  /// Ensure all tables exist in SQLite and populate seed data if tables are empty.
  Future<void> initTablesAndSeed() async {
    // 1. Staff Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS staff (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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

    // 2. Beds Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS beds (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        bed_no TEXT UNIQUE NOT NULL,
        ward TEXT NOT NULL,
        bed_type TEXT NOT NULL,
        tariff_paise INTEGER DEFAULT 0,
        status TEXT NOT NULL,
        patient_name TEXT,
        uhid TEXT,
        created_at TEXT
      );
    ''');

    // 3. Appointments Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS appointments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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

    // 4. OPD Visits Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS opd_visits (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        appointment_id INTEGER UNIQUE,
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

    try {
      await db.customStatement(
        'ALTER TABLE opd_visits ADD COLUMN appointment_id INTEGER;',
      );
    } catch (_) {}

    await db.customStatement('''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_opd_visits_appointment_id
  ON opd_visits(appointment_id)
  WHERE appointment_id IS NOT NULL;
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
    await db.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_opd_visits_uuid
      ON opd_visits(uuid)
      WHERE uuid IS NOT NULL;
    ''');

    await db.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_opd_visits_appointment_id
      ON opd_visits(appointment_id)
      WHERE appointment_id IS NOT NULL;
    ''');

    // 5. IPD Admissions Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS ipd_admissions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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
    await db.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_ipd_admissions_uuid
      ON ipd_admissions(uuid)
      WHERE uuid IS NOT NULL;
    ''');

    // 6. Lab Orders Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS lab_orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_no TEXT UNIQUE NOT NULL,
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

    // 7. Medicines Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS medicines (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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

    // 8. Medicine Batches Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS medicine_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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

    // 9. Invoices Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT UNIQUE NOT NULL,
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

    // 10. Audit Logs Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_name TEXT NOT NULL,
        action TEXT NOT NULL,
        entity TEXT NOT NULL,
        details TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        created_at TEXT
      );
    ''');

    // 11. Suppliers Table
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS suppliers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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
        local_visit_uuid TEXT PRIMARY KEY,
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
  }) async {
    await db.customStatement('''
      INSERT OR IGNORE INTO sync_outbox
        (operation_id, resource_type, method, path, payload_json, created_at)
      VALUES (
        '${_esc(operationId)}',
        '${_esc(resourceType)}',
        '${_esc(method)}',
        '${_esc(path)}',
        '${_esc(payloadJson)}',
        '${DateTime.now().toUtc().toIso8601String()}'
      )
    ''');
    final hook = onSyncEnqueued;
    if (hook != null) {
      unawaited(Future.microtask(hook));
    }
  }

  Future<List<Map<String, dynamic>>> getPendingSyncOperations() async {
    final rows = await db.customSelect('''
      SELECT operation_id, resource_type, method, path, payload_json, attempts
      FROM sync_outbox
      WHERE status = 'pending'
      ORDER BY created_at ASC
      LIMIT 100
    ''').get();
    return rows.map((row) => row.data).toList();
  }

  Future<String?> getSyncOperationStatus(String operationId) async {
    final rows = await db.customSelect('''
      SELECT status FROM sync_outbox WHERE operation_id = '${_esc(operationId)}' LIMIT 1
    ''').get();
    return rows.isEmpty ? null : rows.first.data['status'] as String?;
  }

  Future<void> markSyncOperationComplete(String operationId) async {
    await db.customStatement('''
      UPDATE sync_outbox
      SET status = 'completed', completed_at = '${DateTime.now().toUtc().toIso8601String()}',
          last_error = NULL
      WHERE operation_id = '${_esc(operationId)}'
    ''');
  }

  Future<void> saveOpdServerMapping(
      {required String localVisitUuid,
      required int localVisitId,
      required int serverVisitId,
      required String serverVisitUuid}) async {
    await db.customStatement('''
      INSERT INTO opd_sync_mappings(local_visit_uuid,local_visit_id,server_visit_id,server_visit_uuid,acknowledged_at)
      VALUES('${_esc(localVisitUuid)}',$localVisitId,$serverVisitId,'${_esc(serverVisitUuid)}','${DateTime.now().toUtc().toIso8601String()}')
      ON CONFLICT(local_visit_uuid) DO UPDATE SET server_visit_id=excluded.server_visit_id,
        server_visit_uuid=excluded.server_visit_uuid, acknowledged_at=excluded.acknowledged_at
    ''');
  }

  Future<Map<String, dynamic>?> getOpdServerMapping(
      String localVisitUuid) async {
    final rows = await db.customSelect('''
      SELECT * FROM opd_sync_mappings WHERE local_visit_uuid='${_esc(localVisitUuid)}'
    ''').get();
    return rows.isEmpty ? null : rows.first.data;
  }

  Future<void> markSyncOperationFailed(String operationId, String error) async {
    await db.customStatement('''
      UPDATE sync_outbox
      SET status = 'failed', attempts = attempts + 1, last_error = '${_esc(error)}'
      WHERE operation_id = '${_esc(operationId)}'
    ''');
  }

  Future<int> getPendingSyncCount() async {
    final row = await db
        .customSelect(
            "SELECT count(*) as count FROM sync_outbox WHERE status = 'pending'")
        .getSingle();
    return (row.data['count'] as int?) ?? 0;
  }

  Future<int> getFailedSyncCount() async {
    final row = await db
        .customSelect(
            "SELECT count(*) as count FROM sync_outbox WHERE status = 'failed'")
        .getSingle();
    return (row.data['count'] as int?) ?? 0;
  }

  Future<void> retryAllFailedSyncOperations() async {
    await db.customStatement(
        "UPDATE sync_outbox SET status = 'pending' WHERE status = 'failed'");
  }

  Future<void> _seedIfEmpty() async {
    final now = DateTime.now().toIso8601String();

    // Hospitals Master if empty (Default Super Admin hospital)
    final hospRes = await db
        .customSelect('SELECT count(*) as count FROM hospitals')
        .getSingle();
    if ((hospRes.data['count'] as int) == 0) {
      await db.customStatement('''
        INSERT INTO hospitals (uuid, name, code, type, address, phone, email, tax_id, status, created_at)
        VALUES ('00000000-0000-0000-0000-000000000001', 'CareSync Central Hospital', 'CS-CENTRAL', 'Multispeciality Hospital', '100 Medical Center Blvd, Health City', '+91 98765 00000', 'central@caresync.health', 'GSTIN27AABCT3518Q1Z5', 'Active', '$now')
      ''');
    }

    // System Audit Log if empty
    final auditRes = await db
        .customSelect('SELECT count(*) as count FROM audit_logs')
        .getSingle();
    if ((auditRes.data['count'] as int) == 0) {
      await db.customStatement('''
        INSERT INTO audit_logs (user_name, action, entity, details, timestamp, created_at)
        VALUES ('System', 'INITIALIZE', 'Hospital Database', 'Database initialized ready for clinical and administrative operations.', 'Just now', '$now')
      ''');
    }
  }

  // ── Queries & Mutations ───────────────────────────────────────────────────

  // Staff
  Future<List<StaffModel>> getAllStaff() async {
    final rows =
        await db.customSelect('SELECT * FROM staff ORDER BY id ASC').get();
    return rows.map((r) => StaffModel.fromMap(r.data)).toList();
  }

  Future<void> insertStaff(StaffModel staff) async {
    final now = DateTime.now().toIso8601String();
    await db.customStatement('''
      INSERT INTO staff (uuid, name, role, reg_no, department, phone, email, consultation_fee, status, qualification, created_at, updated_at)
      VALUES ('${_esc(staff.uuid)}', '${_esc(staff.name)}', '${_esc(staff.role)}', '${_esc(staff.regNo)}', '${_esc(staff.department)}', '${_esc(staff.phone)}', '${_esc(staff.email)}', ${staff.feePaise}, '${_esc(staff.status)}', '${_esc(staff.qualification)}', '$now', '$now')
    ''');
    await insertAuditLog('admin', 'CREATE', 'Staff #${staff.name}',
        'Added staff member ${staff.name} (${staff.role})');
  }

  Future<void> updateStaff(StaffModel staff) async {
    final now = DateTime.now().toIso8601String();
    await db.customStatement('''
      UPDATE staff SET
        name = '${_esc(staff.name)}',
        role = '${_esc(staff.role)}',
        reg_no = '${_esc(staff.regNo)}',
        department = '${_esc(staff.department)}',
        phone = '${_esc(staff.phone)}',
        email = '${_esc(staff.email)}',
        consultation_fee = ${staff.feePaise},
        status = '${_esc(staff.status)}',
        qualification = '${_esc(staff.qualification)}',
        updated_at = '$now'
      WHERE id = ${staff.id}
    ''');
    await insertAuditLog('admin', 'UPDATE', 'Staff #${staff.name}',
        'Updated staff profile for ${staff.name} (${staff.role})');
  }

  Future<void> deleteStaff(int id, String name) async {
    await db.customStatement('DELETE FROM staff WHERE id = $id');
    await insertAuditLog('admin', 'DELETE', 'Staff #$name',
        'Removed staff member $name (ID #$id)');
  }

  Future<StaffModel?> getStaffById(int id) async {
    final rows =
        await db.customSelect('SELECT * FROM staff WHERE id = $id').get();
    if (rows.isEmpty) return null;
    return StaffModel.fromMap(rows.first.data);
  }

  // Beds
  Future<List<BedModel>> getAllBeds() async {
    final rows =
        await db.customSelect('SELECT * FROM beds ORDER BY id ASC').get();
    return rows.map((r) => BedModel.fromMap(r.data)).toList();
  }

  Future<int> insertBed(BedModel bed) async {
    final now = DateTime.now().toIso8601String();
    final pName =
        bed.patientName != null ? "'${_esc(bed.patientName!)}'" : 'NULL';
    final pUhid = bed.uhid != null ? "'${_esc(bed.uhid!)}'" : 'NULL';
    final id = await db.customInsert('''
      INSERT INTO beds (bed_no, ward, bed_type, tariff_paise, status, patient_name, uhid, created_at)
      VALUES ('${_esc(bed.bedNo)}', '${_esc(bed.ward)}', '${_esc(bed.type)}', ${bed.tariffPaise}, '${_esc(bed.status)}', $pName, $pUhid, '$now')
    ''');
    await insertAuditLog('admin', 'CREATE', 'Bed #${bed.bedNo}',
        'Added bed ${bed.bedNo} (${bed.ward} - ${bed.type})');
    return id;
  }

  Future<void> updateBed(BedModel bed) async {
    await db.customStatement('''
      UPDATE beds SET
        bed_no = '${_esc(bed.bedNo)}',
        ward = '${_esc(bed.ward)}',
        bed_type = '${_esc(bed.type)}',
        tariff_paise = ${bed.tariffPaise},
        status = '${_esc(bed.status)}'
      WHERE id = ${bed.id}
    ''');
    await insertAuditLog('admin', 'UPDATE', 'Bed #${bed.bedNo}',
        'Updated bed details for ${bed.bedNo}');
  }

  Future<void> deleteBed(int id, String bedNo) async {
    await db.customStatement('DELETE FROM beds WHERE id = $id');
    await insertAuditLog(
        'admin', 'DELETE', 'Bed #$bedNo', 'Deleted bed $bedNo');
  }

  Future<void> deleteAllBeds() async {
    await db.customStatement('DELETE FROM beds');
    await insertAuditLog('admin', 'DELETE_ALL', 'Beds Master',
        'Cleared all bed and ward records');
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
    await insertAuditLog('superadmin', 'CREATE', 'Hospital #${hospital.name}',
        'Added hospital entity ${hospital.name} (${hospital.code})');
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
    final hospId = await insertHospital(hospital);
    final now = DateTime.now().toIso8601String();
    final code = hospital.code.trim();

    // 1. Super Admin
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-sa',
      username: superAdminUsername.trim(),
      fullName: superAdminFullName.trim(),
      role: 'Super Admin',
      passwordHash: createPasswordHash(superAdminPassword),
      email: superAdminEmail.trim(),
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // 2. Hospital Admin
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-adm',
      username: adminUsername.trim(),
      fullName: '${hospital.name} Administrator',
      role: 'Admin',
      passwordHash: createPasswordHash(adminPassword),
      email: 'admin@${code.toLowerCase()}.local',
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // 3. Doctor
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-doc',
      username: doctorUsername.trim(),
      fullName: 'Dr. ${hospital.name} Physician',
      role: 'Doctor',
      passwordHash: createPasswordHash(doctorPassword),
      email: 'doctor@${code.toLowerCase()}.local',
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // 4. Nurse
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-nur',
      username: nurseUsername.trim(),
      fullName: 'Staff Nurse ($code)',
      role: 'Nurse',
      passwordHash: createPasswordHash(nursePassword),
      email: 'nurse@${code.toLowerCase()}.local',
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // 5. Staff / Receptionist
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-stf',
      username: staffUsername.trim(),
      fullName: 'Front Desk Staff ($code)',
      role: 'Receptionist',
      passwordHash: createPasswordHash(staffPassword),
      email: 'staff@${code.toLowerCase()}.local',
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // 6. Lab Technician
    final effectiveLabUser = labUsername?.trim().isNotEmpty == true
        ? labUsername!.trim()
        : '${code.toLowerCase()}_lab';
    final effectiveLabPass =
        labPassword?.isNotEmpty == true ? labPassword! : 'Lab@1234';
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-lab',
      username: effectiveLabUser,
      fullName: 'Laboratory Technician ($code)',
      role: 'Lab Technician',
      passwordHash: createPasswordHash(effectiveLabPass),
      email: 'lab@${code.toLowerCase()}.local',
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // 7. Pharmacist
    final effectivePharUser = pharmacyUsername?.trim().isNotEmpty == true
        ? pharmacyUsername!.trim()
        : '${code.toLowerCase()}_pharmacy';
    final effectivePharPass = pharmacyPassword?.isNotEmpty == true
        ? pharmacyPassword!
        : 'Pharmacy@1234';
    await insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}-phr',
      username: effectivePharUser,
      fullName: 'Chief Pharmacist ($code)',
      role: 'Pharmacist',
      passwordHash: createPasswordHash(effectivePharPass),
      email: 'pharmacy@${code.toLowerCase()}.local',
      hospitalId: hospId,
      hospitalName: hospital.name,
    );

    // Also populate default staff records in the staff table so they appear in doctor/staff dropdowns
    await db.customStatement('''
      INSERT INTO staff (uuid, name, role, reg_no, department, phone, email, consultation_fee, status, qualification, created_at, updated_at)
      VALUES
        ('staff-${DateTime.now().millisecondsSinceEpoch}-1', 'Dr. ${hospital.name} Physician', 'Doctor', 'REG-$code-01', 'General Medicine', '${hospital.phone}', 'doctor@${code.toLowerCase()}.local', 50000, 'Active', 'MBBS, MD', '$now', '$now'),
        ('staff-${DateTime.now().millisecondsSinceEpoch}-2', 'Staff Nurse ($code)', 'Nurse', 'REG-$code-02', 'Nursing', '${hospital.phone}', 'nurse@${code.toLowerCase()}.local', 0, 'Active', 'B.Sc Nursing', '$now', '$now'),
        ('staff-${DateTime.now().millisecondsSinceEpoch}-3', 'Front Desk Staff ($code)', 'Receptionist', 'REG-$code-03', 'Administration', '${hospital.phone}', 'staff@${code.toLowerCase()}.local', 0, 'Active', 'B.Com', '$now', '$now'),
        ('staff-${DateTime.now().millisecondsSinceEpoch}-4', 'Laboratory Technician ($code)', 'Lab Technician', 'REG-$code-04', 'Pathology & Lab', '${hospital.phone}', 'lab@${code.toLowerCase()}.local', 0, 'Active', 'DMLT', '$now', '$now'),
        ('staff-${DateTime.now().millisecondsSinceEpoch}-5', 'Chief Pharmacist ($code)', 'Pharmacist', 'REG-$code-05', 'Pharmacy', '${hospital.phone}', 'pharmacy@${code.toLowerCase()}.local', 0, 'Active', 'B.Pharm', '$now', '$now');
    ''');

    return hospId;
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
        AND (hospital_id = $hospitalId OR (hospital_id IS NULL AND LOWER(role) LIKE '%super%'))
        AND is_deleted = 0
        ORDER BY CASE WHEN hospital_id = $hospitalId THEN 0 ELSE 1 END, id ASC
      '''
        : '''
        WHERE LOWER(TRIM(username)) = '$lower'
        AND is_deleted = 0
        ORDER BY CASE WHEN hospital_id IS NULL THEN 0 ELSE 1 END, id ASC
      ''';

    final rows =
        await db.customSelect('SELECT * FROM app_users $filter LIMIT 1').get();

    if (rows.isEmpty) return null;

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
    await insertAuditLog('superadmin', 'CREATE', 'User #$username',
        'Created user account $username (role: $role) for hospital: ${hospitalName ?? 'None'}');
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
    await db.customStatement('''
      UPDATE app_users SET
        username = '${_esc(username)}',
        full_name = '${_esc(fullName)}',
        role = '${_esc(role)}',
        email = '${_esc(email ?? '')}',
        password_hash = '${_esc(passwordHash)}',
        hospital_id = ${hospitalId ?? 'NULL'},
        hospital_name = '${_esc(hospitalName ?? '')}',
        updated_at = '$now'
      WHERE id = $id
    ''');
    await insertAuditLog('superadmin', 'UPDATE', 'User #$username',
        'Updated user account $username (role: $role)');
    return id;
  }

  Future<void> deleteUser(int id, String username) async {
    await db.customStatement('DELETE FROM app_users WHERE id = $id');
    await insertAuditLog('superadmin', 'DELETE', 'User #$username',
        'Deleted user account $username');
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
    await insertAuditLog('superadmin', 'UPDATE', 'Hospital #${hospital.name}',
        'Updated hospital profile for ${hospital.name}');
  }

  Future<void> deleteHospital(int id, String name) async {
    await db.customStatement('DELETE FROM hospitals WHERE id = $id');
    await insertAuditLog('superadmin', 'DELETE', 'Hospital #$name',
        'Deleted hospital entity $name');
  }

  Future<void> updateBedStatus(String bedNo, String status,
      {String? patientName, String? uhid}) async {
    final pName = patientName != null ? "'${_esc(patientName)}'" : 'NULL';
    final pUhid = uhid != null ? "'${_esc(uhid)}'" : 'NULL';
    await db.customStatement('''
      UPDATE beds SET status = '${_esc(status)}', patient_name = $pName, uhid = $pUhid WHERE bed_no = '${_esc(bedNo)}'
    ''');
    await insertAuditLog(
        'admin', 'UPDATE', 'Bed #$bedNo', 'Changed bed status to $status');
    try {
      await enqueueSyncOperation(
        operationId: 'bed_${bedNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'bed',
        method: 'PUT',
        path: '/api/admissions/beds/$bedNo',
        payloadJson: jsonEncode({
          'bedNo': bedNo,
          'status': status,
          'patientName': patientName,
          'uhid': uhid,
        }),
      );
    } catch (_) {}
  }

  // Appointments
  Future<List<AppointmentModel>> getAllAppointments() async {
    final rows = await db
        .customSelect('SELECT * FROM appointments ORDER BY id DESC')
        .get();
    return rows.map((r) => AppointmentModel.fromMap(r.data)).toList();
  }

  Future<void> _checkDuplicateAppointment(
    AppointmentModel appointment, {
    int excludeId = 0,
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

    final rows = await db.customSelect('''
    SELECT id
    FROM appointments
    WHERE LOWER(TRIM(doctor_name)) =
          LOWER(TRIM('${_esc(appointment.doctorName)}'))
      AND LOWER(TRIM(date)) =
          LOWER(TRIM('${_esc(appointment.date)}'))
      AND LOWER(TRIM(time_slot)) =
          LOWER(TRIM('${_esc(appointment.timeSlot)}'))
      AND $patientCondition
      AND id != $excludeId
    LIMIT 1
  ''').get();

    if (rows.isNotEmpty) {
      throw StateError(
        'This patient already has an appointment with this doctor '
        'at the selected date and time.',
      );
    }
  }

  Future<void> insertAppointment(AppointmentModel appointment) async {
    await _checkDuplicateAppointment(appointment);
    final now = DateTime.now().toIso8601String();
    await db.customStatement('''
      INSERT INTO appointments (token_no, patient_name, uhid, doctor_name, department, date, time_slot, status, visit_type, notes, created_at)
      VALUES ('${_esc(appointment.tokenNo)}', '${_esc(appointment.patientName)}', '${_esc(appointment.uhid)}', '${_esc(appointment.doctorName)}', '${_esc(appointment.department)}', '${_esc(appointment.date)}', '${_esc(appointment.timeSlot)}', '${_esc(appointment.status)}', '${_esc(appointment.visitType)}', '${_esc(appointment.notes)}', '$now')
    ''');
    await insertAuditLog(
        'reception',
        'BOOK',
        'Appointment #${appointment.patientName}',
        'Booked appointment for ${appointment.patientName} with ${appointment.doctorName}');
    try {
      await enqueueSyncOperation(
        operationId:
            'apt_${appointment.tokenNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'appointment',
        method: 'POST',
        path: '/api/appointments',
        payloadJson: jsonEncode({
          'tokenNo': appointment.tokenNo,
          'patientName': appointment.patientName,
          'uhid': appointment.uhid,
          'doctorName': appointment.doctorName,
          'department': appointment.department,
          'date': appointment.date,
          'timeSlot': appointment.timeSlot,
          'status': appointment.status,
          'visitType': appointment.visitType,
          'notes': appointment.notes,
        }),
      );
    } catch (_) {}
  }

  Future<void> updateAppointmentStatus(int id, String status) async {
    await db.customStatement('''
      UPDATE appointments SET status = '${_esc(status)}' WHERE id = $id
    ''');
    await insertAuditLog('reception', 'UPDATE', 'Appointment #$id',
        'Changed appointment status to $status');
    try {
      await enqueueSyncOperation(
        operationId:
            'apt_status_${id}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'appointment',
        method: 'PUT',
        path: '/api/appointments/$id/status',
        payloadJson: jsonEncode({'status': status}),
      );
    } catch (_) {}
  }

  Future<int> startOpdForAppointment(AppointmentModel appointment) async {
    if (appointment.id <= 0) {
      throw ArgumentError('Invalid appointment ID');
    }

    // Prevent duplicate OPD visits for the same appointment.
    final existing = await db
        .customSelect(
          'SELECT id FROM opd_visits WHERE appointment_id = ${appointment.id}',
        )
        .get();
    if (existing.isNotEmpty) {
      if (appointment.status.trim().toLowerCase() != 'in consultation') {
        await updateAppointmentStatus(
          appointment.id,
          'In Consultation',
        );
      }
      return existing.first.data['id'] as int;
    }

    final now = DateTime.now().toIso8601String();
    final visitUuid = const Uuid().v4();
    final visitId = await db.customInsert('''
      INSERT INTO opd_visits (
        uuid, appointment_id, token_no, patient_name, uhid,
        doctor_name, department, age_gender, status,
        complaint, history, examination, diagnosis, advice,
        bp_sys, bp_dia, pulse, temp, spo2, weight, height,
        medications_json, created_at
      ) VALUES (
        '$visitUuid',
        ${appointment.id},
        '${_esc(appointment.tokenNo)}',
        '${_esc(appointment.patientName)}',
        '${_esc(appointment.uhid)}',
        '${_esc(appointment.doctorName)}',
        '${_esc(appointment.department)}',
        '',
        'Waiting',
        '', '', '', '', '',
        '', '', '', '', '', '', '',
        '[]',
        '$now'
      )
    ''');

    await updateAppointmentStatus(appointment.id, 'In Consultation');
    await insertAuditLog(
      'reception',
      'CREATE',
      'OPD Visit #$visitId',
      'Started OPD for appointment #${appointment.id} (${appointment.patientName})',
    );

    return visitId;
  }

  Future<void> updateAppointment(AppointmentModel appointment) async {
    await _checkDuplicateAppointment(
      appointment,
      excludeId: appointment.id,
    );

    await db.customStatement('''
    UPDATE appointments SET
      patient_name = '${_esc(appointment.patientName)}',
      uhid = '${_esc(appointment.uhid)}',
      doctor_name = '${_esc(appointment.doctorName)}',
      department = '${_esc(appointment.department)}',
      date = '${_esc(appointment.date)}',
      time_slot = '${_esc(appointment.timeSlot)}',
      status = '${_esc(appointment.status)}',
      visit_type = '${_esc(appointment.visitType)}',
      notes = '${_esc(appointment.notes)}'
    WHERE id = ${appointment.id}
  ''');

    await insertAuditLog(
      'reception',
      'UPDATE',
      'Appointment #${appointment.patientName}',
      'Updated appointment details for ${appointment.patientName}',
    );
  }

  Future<void> deleteAppointment(int id, String patientName) async {
    await db.customStatement('DELETE FROM appointments WHERE id = $id');
    await insertAuditLog('reception', 'CANCEL', 'Appointment #$id',
        'Cancelled/Deleted appointment for $patientName');
  }

  // OPD Visits
  Future<List<OpdVisitModel>> getAllOpdVisits() async {
    final rows =
        await db.customSelect('SELECT * FROM opd_visits ORDER BY id ASC').get();
    return rows.map((r) => OpdVisitModel.fromMap(r.data)).toList();
  }

  Future<OpdVisitModel?> getOpdVisitById(int id) async {
    final rows =
        await db.customSelect('SELECT * FROM opd_visits WHERE id = $id').get();
    if (rows.isEmpty) return null;
    return OpdVisitModel.fromMap(rows.first.data);
  }

  Future<void> updateOpdVisit(OpdVisitModel visit) async {
    final medsJson = jsonEncode(visit.medications);
    await db.customStatement('''
      UPDATE opd_visits SET 
        status = '${_esc(visit.status)}', 
        complaint = '${_esc(visit.complaint)}', 
        history = '${_esc(visit.history)}', 
        examination = '${_esc(visit.examination)}', 
        diagnosis = '${_esc(visit.diagnosis)}', 
        advice = '${_esc(visit.advice)}', 
        bp_sys = '${_esc(visit.bpSys)}', 
        bp_dia = '${_esc(visit.bpDia)}', 
        pulse = '${_esc(visit.pulse)}', 
        temp = '${_esc(visit.temp)}', 
        spo2 = '${_esc(visit.spo2)}', 
        weight = '${_esc(visit.weight)}', 
        height = '${_esc(visit.height)}', 
        medications_json = '${_esc(medsJson)}' 
      WHERE id = ${visit.id}
    ''');
    await insertAuditLog('doctor', 'UPDATE', 'OPD Visit #${visit.id}',
        'Consultation updated for ${visit.patientName}: ${visit.diagnosis}');
  }

  Future<int> insertOpdVisit(OpdVisitModel visit) async {
    final now = DateTime.now().toIso8601String();
    final medsJson = jsonEncode(visit.medications);
    final visitUuid = visit.uuid.isEmpty ? const Uuid().v4() : visit.uuid;
    await db.customStatement('''
      INSERT INTO opd_visits (
        uuid, token_no, patient_name, uhid, doctor_name, department, age_gender, status,
        complaint, history, examination, diagnosis, advice,
        bp_sys, bp_dia, pulse, temp, spo2, weight, height, medications_json, created_at
      ) VALUES (
        '${_esc(visitUuid)}',
        '${_esc(visit.tokenNo)}', '${_esc(visit.patientName)}', '${_esc(visit.uhid)}', '${_esc(visit.doctorName)}', '${_esc(visit.department)}', '${_esc(visit.ageGender)}', '${_esc(visit.status)}',
        '${_esc(visit.complaint)}', '${_esc(visit.history)}', '${_esc(visit.examination)}', '${_esc(visit.diagnosis)}', '${_esc(visit.advice)}',
        '${_esc(visit.bpSys)}', '${_esc(visit.bpDia)}', '${_esc(visit.pulse)}', '${_esc(visit.temp)}', '${_esc(visit.spo2)}', '${_esc(visit.weight)}', '${_esc(visit.height)}', '${_esc(medsJson)}', '$now'
      )
    ''');
    final res =
        await db.customSelect('SELECT last_insert_rowid() as id').getSingle();
    final id = res.data['id'] as int;
    await insertAuditLog('reception', 'CREATE', 'OPD Visit #$id',
        'Registered OPD visit for ${visit.patientName} (${visit.uhid})');
    return id;
  }

  Future<void> deleteOpdVisit(int id, String patientName) async {
    await db.customStatement('DELETE FROM opd_visits WHERE id = $id');
    await insertAuditLog('admin', 'DELETE', 'OPD Visit #$id',
        'Deleted OPD visit for $patientName');
  }

  // IPD Admissions
  Future<List<IpdAdmissionModel>> getAllIpdAdmissions() async {
    final rows = await db
        .customSelect('SELECT * FROM ipd_admissions ORDER BY id DESC')
        .get();
    return rows.map((r) => IpdAdmissionModel.fromMap(r.data)).toList();
  }

  Future<IpdAdmissionModel?> getIpdAdmissionById(int id) async {
    final rows = await db
        .customSelect('SELECT * FROM ipd_admissions WHERE id = $id')
        .get();
    if (rows.isEmpty) return null;
    return IpdAdmissionModel.fromMap(rows.first.data);
  }

  /// Mirrors acknowledged server admissions into the existing local-first table.
  /// INSERT OR IGNORE leaves locally-created or pending rows untouched.
  Future<void> insertRemoteIpdAdmission(
    Map<String, dynamic> remote, {
    bool nurse = false,
  }) async {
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
    await db.customStatement('''
      INSERT OR IGNORE INTO ipd_admissions (
        uuid, visit_uuid, patient_name, uhid, ward, bed_no, doctor_name,
        admit_date, days, diagnosis, status, deposit_paise, notes_json,
        medications_json, created_at
      ) VALUES (
        '${_esc(uuid)}', '${_esc(remote['visitUuid']?.toString() ?? '')}',
        '${_esc(remote['patientName']?.toString() ?? '')}', '${_esc(remote['uhid']?.toString() ?? '')}',
        '${_esc(bed['wardName']?.toString() ?? '')}', '${_esc(bed['bedNo']?.toString() ?? '')}',
        '${_esc(remote['doctorName']?.toString() ?? '')}', '${_esc(admitDate)}', 1,
        '${_esc(remote['reason']?.toString() ?? '')}', '${_esc(status)}',
        ${remote['depositPaise'] is num ? (remote['depositPaise'] as num).toInt() : 0},
        '${_esc(jsonEncode(notes))}', '${_esc(jsonEncode(medications))}',
        '${_esc(remote['createdAt']?.toString() ?? DateTime.now().toIso8601String())}'
      )
    ''');
    if (status == 'CANCELLED') {
      // A server cancellation is terminal. Update only the state on an existing
      // local row, retaining its UUID and all local history/payload fields.
      await db.customStatement(
          "UPDATE ipd_admissions SET status='CANCELLED' WHERE uuid='${_esc(uuid)}'");
      await db.customStatement(
          "UPDATE sync_outbox SET status='completed', completed_at='${DateTime.now().toUtc().toIso8601String()}' WHERE operation_id='${_esc(uuid)}' AND status IN ('pending','failed')");
      await db.customStatement(
          "UPDATE sync_outbox SET status='completed', completed_at='${DateTime.now().toUtc().toIso8601String()}' WHERE operation_id='ipd-cancel-${_esc(uuid)}' AND status IN ('pending','failed')");
      await db.customStatement('''
        UPDATE sync_outbox SET status='cancelled'
        WHERE status IN ('pending','failed')
          AND resource_type IN ('ipd-nursing-note','ipd-treatment','ipd-discharge')
          AND path LIKE '/api/ipd/admissions/${_esc(uuid)}/%'
      ''');
      final bedNo = bed['bedNo']?.toString() ?? '';
      final patientName = remote['patientName']?.toString() ?? '';
      final uhid = remote['uhid']?.toString() ?? '';
      if (bedNo.isNotEmpty) {
        await db.customStatement('''
          UPDATE beds SET status='Available', patient_name=NULL, uhid=NULL
          WHERE bed_no='${_esc(bedNo)}' AND LOWER(status)='occupied'
            AND COALESCE(patient_name,'')='${_esc(patientName)}'
            AND COALESCE(uhid,'')='${_esc(uhid)}'
        ''');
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
  }) async {
    final rows = await db.customSelect(
      'SELECT id, discharge_info_json FROM ipd_admissions WHERE uuid = ?',
      variables: [Variable.withString(admissionUuid)],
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
            for (final key in const [
              'dischargeDate',
              'disposition',
              'followUp'
            ])
              if (discharge.containsKey(key)) key: discharge[key],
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
        // Retain any previously cached doctor/admin data, and merge only the
        // medication records allowed in the nurse response. The nurse-facing
        // mapper filters the cached list before it can be returned or printed.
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
    await db.customStatement('''
      UPDATE ipd_admissions
      SET discharge_info_json = '${_esc(jsonEncode(merged))}'
      WHERE id = ${rows.first.data['id'] as int}
    ''');
  }

  Future<void> insertIpdAdmission(IpdAdmissionModel admission) async {
    final uhid = admission.uhid.trim();
    final patientName = admission.patientName.trim();

    // 1. Check whether this patient already has an active admission.
    final patientCondition = uhid.isEmpty || uhid.toUpperCase() == 'WALK-IN'
        ? 'LOWER(TRIM(patient_name)) = '
            "LOWER(TRIM('${_esc(patientName)}'))"
        : "LOWER(TRIM(uhid)) = LOWER(TRIM('${_esc(uhid)}'))";

    final existingAdmission = await db.customSelect('''
    SELECT bed_no
    FROM ipd_admissions
    WHERE $patientCondition
      AND LOWER(TRIM(status)) = 'admitted'
    LIMIT 1
  ''').get();

    if (existingAdmission.isNotEmpty) {
      final existingBed = existingAdmission.first.data['bed_no'];

      throw StateError(
        'This patient is already admitted in Bed $existingBed. '
        'Please discharge the existing admission before admitting again.',
      );
    }

    // 2. Check whether the selected bed exists and is available.
    final bedRows = await db.customSelect('''
    SELECT status
    FROM beds
    WHERE LOWER(TRIM(bed_no)) =
          LOWER(TRIM('${_esc(admission.bedNo)}'))
    LIMIT 1
  ''').get();

    if (bedRows.isEmpty) {
      throw StateError('Selected bed does not exist.');
    }

    final bedStatus = (bedRows.first.data['status'] as String? ?? '').trim();

    if (bedStatus.toLowerCase() != 'available') {
      throw StateError(
        'Bed ${admission.bedNo} is not available. '
        'Please select another bed.',
      );
    }

    // 3. Insert the admission.
    final now = DateTime.now().toIso8601String();
    final admissionUuid =
        admission.uuid.isEmpty ? const Uuid().v4() : admission.uuid;
    final visitUuid =
        admission.visitUuid.isEmpty ? const Uuid().v4() : admission.visitUuid;
    final notesJson = jsonEncode(admission.notes);
    final medsJson = jsonEncode(admission.medications);

    await db.customStatement('''
    INSERT INTO ipd_admissions (
      uuid, visit_uuid, patient_name, uhid, ward, bed_no, doctor_name,
      admit_date, days, diagnosis, status, deposit_paise,
      notes_json, medications_json, created_at
    )
    VALUES (
      '${_esc(admissionUuid)}',
      '${_esc(visitUuid)}',
      '${_esc(admission.patientName)}',
      '${_esc(admission.uhid)}',
      '${_esc(admission.ward)}',
      '${_esc(admission.bedNo)}',
      '${_esc(admission.doctorName)}',
      '${_esc(admission.admitDate)}',
      ${admission.days},
      '${_esc(admission.diagnosis)}',
      '${_esc(admission.status)}',
      ${admission.depositPaise},
      '${_esc(notesJson)}',
      '${_esc(medsJson)}',
      '$now'
    )
  ''');

    // 4. Mark the bed occupied.
    await updateBedStatus(
      admission.bedNo,
      'Occupied',
      patientName: admission.patientName,
      uhid: admission.uhid,
    );

    await insertAuditLog(
      'admin',
      'ADMIT',
      'Admission #${admission.patientName}',
      'Admitted ${admission.patientName} to ${admission.ward} '
          'Bed ${admission.bedNo}',
    );
  }

  Future<void> updateIpdMedicationStatus(
      int admissionId, int medIndex, String status, String givenBy) async {
    final adm = await getIpdAdmissionById(admissionId);
    if (adm == null) return;
    final meds = List<Map<String, dynamic>>.from(adm.medications);
    if (medIndex >= 0 && medIndex < meds.length) {
      meds[medIndex]['status'] = status;
      meds[medIndex]['givenBy'] = givenBy;
      final medsJson = jsonEncode(meds);
      await db.customStatement('''
        UPDATE ipd_admissions SET medications_json = '${_esc(medsJson)}' WHERE id = $admissionId
      ''');
      await insertAuditLog(
          'nurse',
          'ADMINISTER',
          'Medication #${meds[medIndex]["medicine"]}',
          'Administered ${meds[medIndex]["medicine"]} to ${adm.patientName}');
    }
  }

  Future<void> addIpdNursingNote(
      int admissionId, Map<String, dynamic> note) async {
    final adm = await getIpdAdmissionById(admissionId);
    if (adm == null) return;
    final notes = List<Map<String, dynamic>>.from(adm.notes);
    notes.insert(0, note);
    final notesJson = jsonEncode(notes);
    await db.customStatement('''
      UPDATE ipd_admissions SET notes_json = '${_esc(notesJson)}' WHERE id = $admissionId
    ''');
    await insertAuditLog('nurse', 'NOTE', 'Inpatient Note',
        'Added nursing note for ${adm.patientName}');
  }

  // Lab Orders
  Future<List<LabOrderModel>> getAllLabOrders() async {
    final rows = await db
        .customSelect('SELECT * FROM lab_orders ORDER BY id DESC')
        .get();
    return rows.map((r) => LabOrderModel.fromMap(r.data)).toList();
  }

  Future<LabOrderModel?> getLabOrderById(String orderNo) async {
    final rows = await db
        .customSelect(
            "SELECT * FROM lab_orders WHERE order_no = '${_esc(orderNo)}'")
        .get();
    if (rows.isEmpty) return null;
    return LabOrderModel.fromMap(rows.first.data);
  }

  Future<void> updateLabOrderResults(
      String orderNo, List<Map<String, dynamic>> parameters, String status,
      {String? notes, String? resultDate}) async {
    final paramsJson = jsonEncode(parameters);
    final now = DateTime.now().toIso8601String();
    final effectiveResultDate = resultDate ?? now;
    final notesClause =
        notes != null ? ", technician_notes = '${_esc(notes)}'" : '';
    await db.customStatement('''
      UPDATE lab_orders SET status = '${_esc(status)}', params_json = '${_esc(paramsJson)}', result_date = '$effectiveResultDate'$notesClause WHERE order_no = '${_esc(orderNo)}'
    ''');
    await insertAuditLog('lab', 'UPDATE', 'Lab Order #$orderNo',
        'Results recorded, status set to $status');
    try {
      await enqueueSyncOperation(
        operationId:
            'lab_res_${orderNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'lab_order',
        method: 'POST',
        path: '/api/lab/orders/$orderNo/results',
        payloadJson: jsonEncode({
          'orderNo': orderNo,
          'status': status,
          'parameters': parameters,
          'notes': notes,
          'resultDate': effectiveResultDate,
        }),
      );
    } catch (_) {}
  }

  Future<void> insertLabOrder(LabOrderModel order) async {
    final now = DateTime.now().toIso8601String();
    final paramsJson = jsonEncode(order.parameters);
    await db.customStatement('''
      INSERT INTO lab_orders (order_no, patient_name, uhid, test_name, doctor_name, sample_type, priority, status, ordered_at, params_json, created_at)
      VALUES ('${_esc(order.orderNo)}', '${_esc(order.patientName)}', '${_esc(order.uhid)}', '${_esc(order.testName)}', '${_esc(order.doctorName)}', '${_esc(order.sampleType)}', '${_esc(order.priority)}', '${_esc(order.status)}', '${_esc(order.orderedAt)}', '${_esc(paramsJson)}', '$now')
    ''');
    await insertAuditLog('lab', 'CREATE', 'Lab Order #${order.orderNo}',
        'Ordered investigation ${order.testName} for ${order.patientName}');
    try {
      await enqueueSyncOperation(
        operationId:
            'lab_new_${order.orderNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'lab_order',
        method: 'POST',
        path: '/api/lab/orders',
        payloadJson: jsonEncode({
          'orderNo': order.orderNo,
          'patientName': order.patientName,
          'uhid': order.uhid,
          'testName': order.testName,
          'doctorName': order.doctorName,
          'sampleType': order.sampleType,
          'priority': order.priority,
          'status': order.status,
          'orderedAt': order.orderedAt,
          'parameters': order.parameters,
        }),
      );
    } catch (_) {}
  }

  Future<void> deleteLabOrder(String orderNo, String testName) async {
    await db.customStatement(
        "DELETE FROM lab_orders WHERE order_no = '${_esc(orderNo)}'");
    await insertAuditLog('lab', 'DELETE', 'Lab Order #$orderNo',
        'Cancelled/Deleted lab order for $testName');
  }

  // Pharmacy
  Future<List<MedicineModel>> getAllMedicines() async {
    final rows = await db
        .customSelect('SELECT * FROM medicines ORDER BY name ASC')
        .get();
    return rows.map((r) => MedicineModel.fromMap(r.data)).toList();
  }

  Future<List<MedicineModel>> getLowStockMedicines() async {
    final rows = await db
        .customSelect(
            'SELECT * FROM medicines WHERE stock_qty <= reorder_level ORDER BY stock_qty ASC')
        .get();
    return rows.map((r) => MedicineModel.fromMap(r.data)).toList();
  }

  Future<List<MedicineBatchModel>> getNearExpiryBatches() async {
    final rows = await db
        .customSelect('SELECT * FROM medicine_batches ORDER BY id ASC')
        .get();
    return rows.map((r) => MedicineBatchModel.fromMap(r.data)).toList();
  }

  Future<void> dispenseMedicine(
      int medicineId, int quantity, String patientName) async {
    await db.customStatement('''
      UPDATE medicines SET stock_qty = MAX(0, stock_qty - $quantity) WHERE id = $medicineId
    ''');
    await insertAuditLog('pharmacy', 'DISPENSE', 'Medicine #$medicineId',
        'Dispensed $quantity units for patient $patientName');
  }

  Future<void> restockMedicine(int medicineId, int quantity) async {
    await db.customStatement('''
      UPDATE medicines SET stock_qty = stock_qty + $quantity WHERE id = $medicineId
    ''');
    await insertAuditLog('pharmacy', 'RESTOCK', 'Medicine #$medicineId',
        'Restocked $quantity units');
  }

  Future<int> insertMedicine(
    MedicineModel medicine, {
    String? batchNo,
    String? expiryDate,
    int? mrpPaise,
    int? costPaise,
  }) async {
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

    await db.customStatement('''
      INSERT INTO medicines (
        name, generic_name, category, stock_qty, reorder_level, unit, supplier,
        uuid, form, strength, manufacturer, tax_rate_pct, hsn_code, rack_location,
        mrp_paise, created_at, updated_at
      )
      VALUES (
        '${_esc(medicine.name)}',
        '${_esc(medicine.genericName)}',
        '${_esc(medicine.category)}',
        ${medicine.stockQty},
        ${medicine.reorderLevel},
        '${_esc(medicine.unit)}',
        '${_esc(medicine.supplier)}',
        '${_esc(uuid)}',
        '${_esc(medicine.form)}',
        '${_esc(medicine.strength)}',
        '${_esc(medicine.manufacturer.isNotEmpty ? medicine.manufacturer : medicine.supplier)}',
        ${medicine.taxRatePct},
        '${_esc(medicine.hsnCode)}',
        '${_esc(medicine.rackLocation)}',
        $effectiveMrp,
        '$now',
        '$now'
      )
    ''');

    final res =
        await db.customSelect('SELECT last_insert_rowid() as id').getSingle();
    final newId = res.data['id'] as int;

    if (batchNo != null &&
        batchNo.trim().isNotEmpty &&
        expiryDate != null &&
        expiryDate.trim().isNotEmpty) {
      final safeCost = costPaise ?? (effectiveMrp * 0.7).round();
      await db.customStatement('''
        INSERT INTO medicine_batches (medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
        VALUES ($newId, '${_esc(medicine.name)}', '${_esc(batchNo.trim())}', '${_esc(expiryDate.trim())}', ${medicine.stockQty}, $effectiveMrp, $safeCost, '$now')
      ''');
    }

    await insertAuditLog('pharmacy', 'CREATE', 'Medicine #${medicine.name}',
        'Added new medicine ${medicine.name} to pharmacy inventory (${medicine.stockQty} ${medicine.unit}s)');
    return newId;
  }

  Future<void> updateMedicine(MedicineModel medicine) async {
    _validateMedicineQuantities(
      medicine.stockQty,
      medicine.reorderLevel,
      medicine.mrpPaise,
    );
    final now = DateTime.now().toIso8601String();
    await db.customStatement('''
      UPDATE medicines SET
        name = '${_esc(medicine.name)}',
        generic_name = '${_esc(medicine.genericName)}',
        category = '${_esc(medicine.category)}',
        stock_qty = ${medicine.stockQty},
        reorder_level = ${medicine.reorderLevel},
        unit = '${_esc(medicine.unit)}',
        supplier = '${_esc(medicine.supplier)}',
        form = '${_esc(medicine.form)}',
        strength = '${_esc(medicine.strength)}',
        manufacturer = '${_esc(medicine.manufacturer.isNotEmpty ? medicine.manufacturer : medicine.supplier)}',
        rack_location = '${_esc(medicine.rackLocation)}',
        mrp_paise = ${medicine.mrpPaise},
        updated_at = '$now'
      WHERE id = ${medicine.id}
    ''');
    await insertAuditLog('pharmacy', 'UPDATE', 'Medicine #${medicine.name}',
        'Updated medicine information for ${medicine.name}');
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

  Future<void> deleteMedicine(int id, String name) async {
    await db.customStatement('DELETE FROM medicines WHERE id = $id');
    await db.customStatement(
        'DELETE FROM medicine_batches WHERE medicine_id = $id');
    await insertAuditLog('pharmacy', 'DELETE', 'Medicine #$name',
        'Removed medicine #$id ($name) from inventory');
  }

  // Pharmacy Batches Management
  Future<List<MedicineBatchModel>> getAllBatches() async {
    final rows = await db
        .customSelect('SELECT * FROM medicine_batches ORDER BY id DESC')
        .get();
    return rows.map((r) => MedicineBatchModel.fromMap(r.data)).toList();
  }

  Future<void> insertBatch(MedicineBatchModel batch) async {
    final now = DateTime.now().toIso8601String();
    await db.customStatement('''
      INSERT INTO medicine_batches (medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
      VALUES (${batch.medicineId}, '${_esc(batch.medicineName)}', '${_esc(batch.batchNo)}', '${_esc(batch.expiryDate)}', ${batch.stockQty}, ${batch.mrpPaise}, ${batch.costPaise}, '$now')
    ''');
    // Increment master stock
    await db.customStatement('''
      UPDATE medicines SET stock_qty = stock_qty + ${batch.stockQty}, updated_at = '$now' WHERE id = ${batch.medicineId}
    ''');
    await insertAuditLog('pharmacy', 'BATCH_ADD', 'Batch #${batch.batchNo}',
        'Added new batch ${batch.batchNo} for ${batch.medicineName} (${batch.stockQty} units)');
  }

  Future<void> updateBatch(MedicineBatchModel batch) async {
    await db.customStatement('''
      UPDATE medicine_batches SET
        batch_no = '${_esc(batch.batchNo)}',
        expiry_date = '${_esc(batch.expiryDate)}',
        stock_qty = ${batch.stockQty},
        mrp_paise = ${batch.mrpPaise},
        cost_paise = ${batch.costPaise}
      WHERE id = ${batch.id}
    ''');
    await insertAuditLog('pharmacy', 'BATCH_UPDATE', 'Batch #${batch.batchNo}',
        'Updated batch details for ${batch.batchNo}');
  }

  Future<void> deleteBatch(int id, String batchNo, int medicineId) async {
    final rows = await db
        .customSelect('SELECT stock_qty FROM medicine_batches WHERE id = $id')
        .get();
    int qty = 0;
    if (rows.isNotEmpty) {
      qty = (rows.first.data['stock_qty'] as int?) ?? 0;
    }
    await db.customStatement('DELETE FROM medicine_batches WHERE id = $id');
    if (qty > 0 && medicineId > 0) {
      await db.customStatement(
          'UPDATE medicines SET stock_qty = MAX(0, stock_qty - $qty) WHERE id = $medicineId');
    }
    await insertAuditLog('pharmacy', 'BATCH_DELETE', 'Batch #$batchNo',
        'Removed batch $batchNo (deducted $qty units from master stock)');
  }

  // Suppliers & Vendors
  Future<List<SupplierModel>> getAllSuppliers() async {
    final rows =
        await db.customSelect('SELECT * FROM suppliers ORDER BY id ASC').get();
    return rows.map((r) => SupplierModel.fromMap(r.data)).toList();
  }

  Future<void> insertSupplier(SupplierModel supplier) async {
    final now = DateTime.now().toIso8601String();
    final uuid = supplier.uuid.isNotEmpty
        ? supplier.uuid
        : 'sup-${DateTime.now().millisecondsSinceEpoch}';
    await db.customStatement('''
      INSERT INTO suppliers (uuid, name, contact_person, phone, email, address, gst_no, created_at, updated_at)
      VALUES ('${_esc(uuid)}', '${_esc(supplier.name)}', '${_esc(supplier.contactPerson)}', '${_esc(supplier.phone)}', '${_esc(supplier.email)}', '${_esc(supplier.address)}', '${_esc(supplier.gstNo)}', '$now', '$now')
    ''');
    await insertAuditLog(
        'pharmacy',
        'SUPPLIER_ADD',
        'Supplier #${supplier.name}',
        'Added pharmaceutical vendor ${supplier.name}');
  }

  Future<void> updateSupplier(SupplierModel supplier) async {
    if (supplier.id <= 0 || supplier.name.trim().isEmpty || supplier.phone.trim().isEmpty) {
      throw ArgumentError('Supplier ID, name, and phone are required.');
    }
    final now = DateTime.now().toIso8601String();
    await db.customStatement('''
      UPDATE suppliers SET name = '${_esc(supplier.name.trim())}',
        contact_person = '${_esc(supplier.contactPerson.trim())}',
        phone = '${_esc(supplier.phone.trim())}',
        email = '${_esc(supplier.email.trim())}',
        address = '${_esc(supplier.address.trim())}',
        gst_no = '${_esc(supplier.gstNo.trim())}', updated_at = '$now'
      WHERE id = ${supplier.id}
    ''');
    await insertAuditLog('pharmacy', 'SUPPLIER_UPDATE', 'Supplier #${supplier.name}',
        'Updated pharmaceutical vendor ${supplier.name}');
  }

  // Purchases / Stock Inward (GRN)
  Future<List<PurchaseOrderModel>> getAllPurchases() async {
    final rows =
        await db.customSelect('SELECT * FROM purchases ORDER BY id DESC').get();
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

  Future<void> recordStockInward(PurchaseOrderModel po) async {
    if (po.invoiceNo.trim().isEmpty || po.items.isEmpty || po.totalAmountPaise < 0) {
      throw ArgumentError('A GRN number, at least one item, and a valid total are required.');
    }
    for (final item in po.items) {
      if (item.qty <= 0 || item.unitPricePaise < 0 || item.mrpPaise < 0 ||
          item.batchNo.trim().isEmpty || item.expiryDate.trim().isEmpty || item.medicineId <= 0) {
        throw ArgumentError('Each stock-inward line must have a medicine, batch, expiry, positive quantity, and valid prices.');
      }
    }
    final now = DateTime.now().toIso8601String();
    final itemsJson = jsonEncode(po.items.map((i) => i.toMap()).toList());
    await db.transaction(() async {
      final duplicate = await db.customSelect(
        "SELECT id FROM purchases WHERE lower(invoice_no) = lower('${_esc(po.invoiceNo.trim())}') LIMIT 1",
      ).get();
      if (duplicate.isNotEmpty) {
        throw StateError('A stock inward record already exists for this invoice number.');
      }
      await db.customStatement('''
      INSERT INTO purchases (invoice_no, supplier_id, supplier_name, invoice_date, total_amount_paise, status, items_json, created_at)
      VALUES ('${_esc(po.invoiceNo)}', ${po.supplierId}, '${_esc(po.supplierName)}', '${_esc(po.invoiceDate)}', ${po.totalAmountPaise}, '${_esc(po.status)}', '${_esc(itemsJson)}', '$now')
    ''');

      for (final item in po.items) {
      final medicine = await db.customSelect(
        'SELECT id FROM medicines WHERE id = ${item.medicineId} LIMIT 1',
      ).get();
      if (medicine.isEmpty) throw StateError('The selected medicine no longer exists.');
      // 1. Update medicine total stock
      await db.customStatement('''
        UPDATE medicines SET stock_qty = stock_qty + ${item.qty}, mrp_paise = ${item.mrpPaise}, updated_at = '$now' WHERE id = ${item.medicineId}
      ''');

      // 2. Insert or update batch
      final batchRes = await db
          .customSelect(
              "SELECT id, stock_qty FROM medicine_batches WHERE medicine_id = ${item.medicineId} AND batch_no = '${_esc(item.batchNo)}'")
          .get();
      if (batchRes.isNotEmpty) {
        final batchId = batchRes.first.data['id'] as int;
        await db.customStatement('''
          UPDATE medicine_batches SET stock_qty = stock_qty + ${item.qty}, mrp_paise = ${item.mrpPaise}, cost_paise = ${item.unitPricePaise}, expiry_date = '${_esc(item.expiryDate)}' WHERE id = $batchId
        ''');
      } else {
        await db.customStatement('''
          INSERT INTO medicine_batches (medicine_id, medicine_name, batch_no, expiry_date, stock_qty, mrp_paise, cost_paise, created_at)
          VALUES (${item.medicineId}, '${_esc(item.medicineName)}', '${_esc(item.batchNo)}', '${_esc(item.expiryDate)}', ${item.qty}, ${item.mrpPaise}, ${item.unitPricePaise}, '$now')
        ''');
      }
      }

      await insertAuditLog('pharmacy', 'STOCK_INWARD', 'Inward #${po.invoiceNo}',
          'Stock inward recorded from ${po.supplierName} (${po.items.length} lines, ${po.totalFormatted})');
    });
  }

  // Stock Adjustments (Wastage / Breakage / Physical Count Audit)
  Future<List<StockAdjustmentModel>> getAllStockAdjustments() async {
    final rows = await db
        .customSelect('SELECT * FROM stock_adjustments ORDER BY id DESC')
        .get();
    return rows.map((r) => StockAdjustmentModel.fromMap(r.data)).toList();
  }

  Future<void> recordStockAdjustment({
    required int medicineId,
    required String medicineName,
    required String batchNo,
    required int adjustmentQty,
    required String reason,
    String adjustedBy = 'Pharmacist',
  }) async {
    if (adjustmentQty == 0 || reason.trim().isEmpty) {
      throw ArgumentError('A non-zero adjustment and reason are required.');
    }
    final now = DateTime.now().toIso8601String();
    await db.transaction(() async {
    final medicineRows = await db.customSelect(
      'SELECT stock_qty FROM medicines WHERE id = $medicineId LIMIT 1',
    ).get();
    if (medicineRows.isEmpty) throw StateError('The selected medicine no longer exists.');
    final medicineQty = medicineRows.first.data['stock_qty'] as int? ?? 0;
    if (adjustmentQty < 0 && adjustmentQty.abs() > medicineQty) {
      throw StateError('Adjustment exceeds the recorded medicine stock.');
    }
    if (batchNo.isNotEmpty && batchNo != 'All Batches') {
      final allMedBatches = await db.customSelect(
        'SELECT batch_no, stock_qty FROM medicine_batches WHERE medicine_id = $medicineId',
      ).get();
      if (allMedBatches.isNotEmpty) {
        final batchRows = allMedBatches
            .where((row) =>
                (row.data['batch_no']?.toString() ?? '') == batchNo)
            .toList();
        if (batchRows.isEmpty) {
          throw StateError('The selected stock batch was not found.');
        }
        final batchQty = batchRows.first.data['stock_qty'] as int? ?? 0;
        if (adjustmentQty < 0 && adjustmentQty.abs() > batchQty) {
          throw StateError('Adjustment exceeds the recorded batch stock.');
        }
      }
    }
    await db.customStatement('''
      INSERT INTO stock_adjustments (medicine_id, medicine_name, batch_no, adjustment_qty, reason, adjusted_by, adjusted_at)
      VALUES ($medicineId, '${_esc(medicineName)}', '${_esc(batchNo)}', $adjustmentQty, '${_esc(reason)}', '${_esc(adjustedBy)}', '$now')
    ''');

    // Update medicines table
    if (adjustmentQty < 0) {
      await db.customStatement('''
        UPDATE medicines SET stock_qty = MAX(0, stock_qty - ${adjustmentQty.abs()}), updated_at = '$now' WHERE id = $medicineId
      ''');
    } else {
      await db.customStatement('''
        UPDATE medicines SET stock_qty = stock_qty + $adjustmentQty, updated_at = '$now' WHERE id = $medicineId
      ''');
    }

    // Update batch if provided
    if (batchNo.isNotEmpty && batchNo != 'All Batches') {
      if (adjustmentQty < 0) {
        await db.customStatement('''
          UPDATE medicine_batches SET stock_qty = MAX(0, stock_qty - ${adjustmentQty.abs()}) WHERE medicine_id = $medicineId AND batch_no = '${_esc(batchNo)}'
        ''');
      } else {
        await db.customStatement('''
          UPDATE medicine_batches SET stock_qty = stock_qty + $adjustmentQty WHERE medicine_id = $medicineId AND batch_no = '${_esc(batchNo)}'
        ''');
      }
    }

    await insertAuditLog(
        'pharmacy',
        'ADJUSTMENT',
        'Stock Adjustment #$medicineName',
        'Adjusted $adjustmentQty units of $medicineName (Batch: $batchNo). Reason: $reason');
    });
  }

  // Billing
  Future<List<InvoiceModel>> getAllInvoices() async {
    final rows =
        await db.customSelect('SELECT * FROM invoices ORDER BY id DESC').get();
    return rows.map((r) => InvoiceModel.fromMap(r.data)).toList();
  }

  Future<InvoiceModel?> getInvoiceById(String invoiceNo) async {
    final rows = await db
        .customSelect(
            "SELECT * FROM invoices WHERE invoice_no = '${_esc(invoiceNo)}' OR id = '${_esc(invoiceNo)}'")
        .get();
    if (rows.isEmpty) return null;
    return InvoiceModel.fromMap(rows.first.data);
  }

  Future<void> quickDischargePatient(int admissionId, String bedNo,
      {String admissionUuid = '', String summary = ''}) async {
    await db.customStatement('''
      UPDATE ipd_admissions SET status = 'Discharged' WHERE id = $admissionId
    ''');
    if (bedNo.isNotEmpty) {
      await updateBedStatus(bedNo, 'Cleaning');
    }
    await insertAuditLog('ipd', 'DISCHARGE', 'Admission #$admissionId',
        'Patient discharged from bed $bedNo. Bed marked for cleaning.');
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
      );
    }
  }

  Future<void> updateIpdAdmission(IpdAdmissionModel admission) async {
    final notesJson = jsonEncode(admission.notes);
    final medsJson = jsonEncode(admission.medications);
    await db.customStatement('''
      UPDATE ipd_admissions SET
        patient_name = '${_esc(admission.patientName)}',
        uhid = '${_esc(admission.uhid)}',
        ward = '${_esc(admission.ward)}',
        bed_no = '${_esc(admission.bedNo)}',
        doctor_name = '${_esc(admission.doctorName)}',
        admit_date = '${_esc(admission.admitDate)}',
        days = ${admission.days},
        diagnosis = '${_esc(admission.diagnosis)}',
        status = '${_esc(admission.status)}',
        deposit_paise = ${admission.depositPaise},
        notes_json = '${_esc(notesJson)}',
        medications_json = '${_esc(medsJson)}'
      WHERE id = ${admission.id}
    ''');
    await insertAuditLog('ipd', 'UPDATE', 'Admission #${admission.patientName}',
        'Updated IPD admission record for ${admission.patientName}');
  }

  Future<void> cancelIpdAdmission({
    required IpdAdmissionModel admission,
    required String reason,
    required String actor,
    required bool remoteSession,
  }) async {
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty)
      throw ArgumentError('Cancellation reason is required');
    await db.transaction(() async {
      final rows = await db
          .customSelect(
            'SELECT * FROM ipd_admissions WHERE id = ${admission.id} LIMIT 1',
          )
          .get();
      if (rows.isEmpty) throw StateError('Admission not found');
      final local = rows.first.data;
      final status = (local['status']?.toString() ?? '').toUpperCase();
      if (status == 'DISCHARGED')
        throw StateError('Discharged admissions cannot be cancelled');
      if (status == 'CANCELLED') return;
      final noteData = IpdAdmissionModel.fromMap(local);
      if (noteData.notes.isNotEmpty || noteData.medications.isNotEmpty) {
        throw StateError(
            'Admissions with nursing or treatment records cannot be cancelled');
      }

      final uuid = local['uuid']?.toString() ?? '';
      final careSyncRows =
          uuid.isEmpty ? <QueryRow>[] : await db.customSelect('''
              SELECT status, attempts FROM sync_outbox
              WHERE resource_type IN ('ipd-nursing-note','ipd-treatment','ipd-discharge')
                AND path LIKE '/api/ipd/admissions/${_esc(uuid)}/%'
            ''').get();
      if (careSyncRows.any((row) =>
          row.data['status'] == 'completed' ||
          (row.data['attempts'] as int? ?? 0) > 0)) {
        throw StateError(
            'A care operation may already have reached the server; synchronize before cancelling.');
      }
      final createRows = uuid.isEmpty ? <QueryRow>[] : await db.customSelect('''
              SELECT status, attempts FROM sync_outbox WHERE operation_id = '${_esc(uuid)}' LIMIT 1
            ''').get();
      final createPending =
          createRows.isNotEmpty && createRows.first.data['status'] == 'pending';
      final attempts = createRows.isEmpty
          ? 0
          : (createRows.first.data['attempts'] as int? ?? 0);
      final definitelyUnsent = (createPending && attempts == 0) ||
          (!remoteSession && createRows.isEmpty);

      await db.customStatement('''
        UPDATE ipd_admissions SET status = 'CANCELLED' WHERE id = ${admission.id}
      ''');
      if (uuid.isNotEmpty) {
        // Pending dependent care operations must never be sent after cancellation.
        await db.customStatement('''
          UPDATE sync_outbox SET status = 'cancelled'
          WHERE status = 'pending' AND attempts = 0
            AND resource_type IN ('ipd-nursing-note','ipd-treatment','ipd-discharge')
            AND path LIKE '/api/ipd/admissions/${_esc(uuid)}/%'
        ''');
        if (definitelyUnsent) {
          await db.customStatement('''
            UPDATE sync_outbox SET status = 'cancelled'
            WHERE operation_id = '${_esc(uuid)}' AND status = 'pending' AND attempts = 0
          ''');
          if (createRows.isNotEmpty &&
              createRows.first.data['status'] == 'failed' &&
              attempts == 0) {
            await db.customStatement(
                "UPDATE sync_outbox SET status='cancelled' WHERE operation_id='${_esc(uuid)}'");
          }
        } else {
          // Delivery may have reached the server. Retain/retry the idempotent create
          // before sending cancellation with the same stable admission UUID.
          await db.customStatement(
              "UPDATE sync_outbox SET status='pending' WHERE operation_id='${_esc(uuid)}' AND status='failed'");
          final cancelId = 'ipd-cancel-$uuid';
          final payload = jsonEncode({'reason': trimmedReason});
          await db.customStatement('''
            INSERT OR IGNORE INTO sync_outbox
              (operation_id, resource_type, method, path, payload_json, created_at)
            VALUES ('${_esc(cancelId)}','ipd-cancel','POST',
              '/api/ipd/admissions/${_esc(uuid)}/cancel','${_esc(payload)}',
              '${DateTime.now().toUtc().toIso8601String()}')
          ''');
          await db.customStatement(
              "UPDATE sync_outbox SET status='pending', last_error=NULL WHERE operation_id='${_esc(cancelId)}' AND status='failed'");
        }
      }

      final bedNo = local['bed_no']?.toString() ?? '';
      final patientName = local['patient_name']?.toString() ?? '';
      final uhid = local['uhid']?.toString() ?? '';
      if (bedNo.isNotEmpty) {
        await db.customStatement('''
          UPDATE beds SET status='Available', patient_name=NULL, uhid=NULL
          WHERE bed_no='${_esc(bedNo)}' AND LOWER(status)='occupied'
            AND COALESCE(patient_name,'')='${_esc(patientName)}'
            AND COALESCE(uhid,'')='${_esc(uhid)}'
        ''');
      }
      await insertAuditLog(actor, 'CANCEL', 'Admission #${admission.id}',
          'Cancelled IPD admission for $patientName; reason: $trimmedReason');
    });
  }

  Future<void> deleteIpdAdmission(
    int id,
    String bedNo,
    String patientName,
  ) async {
    await db.transaction(() async {
      final rows = await db
          .customSelect(
            'SELECT * FROM ipd_admissions WHERE id = $id LIMIT 1',
          )
          .get();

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
        await db.customStatement('''
          UPDATE beds
          SET status = 'Available', patient_name = NULL, uhid = NULL
          WHERE bed_no = '${_esc(actualBedNo)}'
            AND LOWER(status) = 'occupied'
            AND COALESCE(patient_name, '') = '${_esc(actualPatientName)}'
            AND COALESCE(uhid, '') = '${_esc(uhid)}'
        ''');
      }

      await db.customStatement(
        'DELETE FROM ipd_admissions WHERE id = $id',
      );

      await insertAuditLog(
        'admin',
        'DELETE',
        'IPD Admission #$id',
        'Deleted admission for $actualPatientName and released bed $actualBedNo',
      );
    });
  }

  Future<void> insertInvoice(InvoiceModel invoice) async {
    final now = DateTime.now().toIso8601String();
    final itemsJson = jsonEncode(invoice.items);
    await db.customStatement('''
      INSERT INTO invoices (invoice_no, patient_name, uhid, bill_type, subtotal_paise, tax_paise, total_paise, paid_paise, due_paise, payment_mode, status, date_time, items_json, created_at)
      VALUES ('${_esc(invoice.invoiceNo)}', '${_esc(invoice.patientName)}', '${_esc(invoice.uhid)}', '${_esc(invoice.billType)}', ${invoice.subtotalPaise}, ${invoice.taxPaise}, ${invoice.totalPaise}, ${invoice.paidPaise}, ${invoice.duePaise}, '${_esc(invoice.paymentMode)}', '${_esc(invoice.status)}', '${_esc(invoice.dateTime)}', '${_esc(itemsJson)}', '$now')
    ''');
    await insertAuditLog('accounts', 'INVOICE', 'Invoice #${invoice.invoiceNo}',
        'Generated invoice ${invoice.invoiceNo} for ${invoice.patientName} total ₹${(invoice.totalPaise / 100).toStringAsFixed(2)}');
    try {
      await enqueueSyncOperation(
        operationId:
            'inv_${invoice.invoiceNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'invoice',
        method: 'POST',
        path: '/api/billing/invoices',
        payloadJson: jsonEncode({
          'invoiceNo': invoice.invoiceNo,
          'patientName': invoice.patientName,
          'uhid': invoice.uhid,
          'billType': invoice.billType,
          'subtotalPaise': invoice.subtotalPaise,
          'taxPaise': invoice.taxPaise,
          'totalPaise': invoice.totalPaise,
          'paidPaise': invoice.paidPaise,
          'duePaise': invoice.duePaise,
          'paymentMode': invoice.paymentMode,
          'status': invoice.status,
          'dateTime': invoice.dateTime,
          'items': invoice.items,
        }),
      );
    } catch (_) {}
  }

  Future<void> updateInvoiceStatus(
      String invoiceNo, String status, int paidPaise) async {
    await db.customStatement('''
      UPDATE invoices SET status = '${_esc(status)}', paid_paise = $paidPaise, due_paise = MAX(0, total_paise - $paidPaise)
      WHERE invoice_no = '${_esc(invoiceNo)}'
    ''');
    await insertAuditLog('accounts', 'UPDATE', 'Invoice #$invoiceNo',
        'Updated payment status to $status (Paid ₹${(paidPaise / 100).toStringAsFixed(2)})');
    try {
      await enqueueSyncOperation(
        operationId:
            'inv_pay_${invoiceNo}_${DateTime.now().millisecondsSinceEpoch}',
        resourceType: 'payment',
        method: 'POST',
        path: '/api/billing/invoices/$invoiceNo/payments',
        payloadJson: jsonEncode({
          'invoiceNo': invoiceNo,
          'status': status,
          'paidPaise': paidPaise,
        }),
      );
    } catch (_) {}
  }

  Future<void> deleteInvoice(int id, String invoiceNo) async {
    await db.customStatement(
        "DELETE FROM invoices WHERE id = $id OR invoice_no = '${_esc(invoiceNo)}'");
    await insertAuditLog('accounts', 'VOID', 'Invoice #$invoiceNo',
        'Voided/Deleted invoice $invoiceNo');
  }

  // Audit Logs
  Future<List<AuditLogModel>> getAllAuditLogs() async {
    final rows = await db
        .customSelect('SELECT * FROM audit_logs ORDER BY id DESC')
        .get();
    return rows.map((r) => AuditLogModel.fromMap(r.data)).toList();
  }

  Future<void> insertAuditLog(
      String user, String action, String entity, String details) async {
    final now = DateTime.now().toIso8601String();
    final timeStr =
        'Today, ${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}';
    await db.customStatement('''
      INSERT INTO audit_logs (user_name, action, entity, details, timestamp, created_at)
      VALUES ('${_esc(user)}', '${_esc(action)}', '${_esc(entity)}', '${_esc(details)}', '${_esc(timeStr)}', '$now')
    ''');
  }

  // Dashboard Aggregates
  Future<Map<String, dynamic>> getDashboardStats({String? targetDate}) async {
    final today =
        targetDate ?? DateTime.now().toIso8601String().substring(0, 10);

    // 1. Today's OPD Visits & Distinct Patients
    final opdVisitsTodayRow = await db.customSelect('''
      SELECT 
        COUNT(*) as total_visits,
        COUNT(DISTINCT uhid) as distinct_patients
      FROM opd_visits 
      WHERE (substr(COALESCE(NULLIF(created_at, ''), ''), 1, 10) = '$today')
        AND LOWER(status) != 'cancelled'
    ''').getSingle();

    final appointmentsRow = await db.customSelect('''
      SELECT count(*) as count FROM appointments
      WHERE (substr(COALESCE(NULLIF(date, ''), ''), 1, 10) = '$today')
        AND LOWER(status) != 'cancelled'
    ''').getSingle();

    final admissionsRow = await db
        .customSelect(
            "SELECT count(*) as count FROM ipd_admissions WHERE LOWER(status) = 'admitted'")
        .getSingle();

    // 2. Today's Revenue (completed payments for invoices created/paid today, excluding cancelled)
    final revenueTodayRow = await db.customSelect('''
      SELECT coalesce(sum(paid_paise), 0) as sum_paid FROM invoices 
      WHERE (substr(COALESCE(NULLIF(created_at, ''), date_time), 1, 10) = '$today')
        AND LOWER(status) != 'cancelled'
    ''').getSingle();

    final int todayRevenuePaise =
        (revenueTodayRow.data['sum_paid'] as int?) ?? 0;

    final pharmacySalesRow = await db.customSelect('''
      SELECT COALESCE(SUM(paid_paise), 0) AS sales
      FROM invoices
      WHERE substr(COALESCE(NULLIF(created_at, ''), date_time), 1, 10) = '$today'
        AND LOWER(bill_type) LIKE '%pharmacy%'
        AND LOWER(status) IN ('paid', 'completed')
    ''').getSingle();
    final pharmacySalesPaise =
        (pharmacySalesRow.data['sales'] as int?) ?? 0;

    // 3. Bed Occupancy
    final totalBedsRow =
        await db.customSelect('SELECT count(*) as count FROM beds').getSingle();
    final occupiedBedsRow = await db
        .customSelect(
            "SELECT count(*) as count FROM beds WHERE LOWER(status) = 'occupied'")
        .getSingle();
    final availableBedsRow = await db
        .customSelect(
            "SELECT count(*) as count FROM beds WHERE LOWER(status) = 'available'")
        .getSingle();

    final totalBeds = totalBedsRow.data['count'] as int;
    final occupiedBeds = occupiedBedsRow.data['count'] as int;
    int availableBeds = availableBedsRow.data['count'] as int;
    if (availableBeds == 0 && occupiedBeds < totalBeds) {
      availableBeds = totalBeds - occupiedBeds;
    }
    final occupancyPercentage =
        totalBeds > 0 ? ((occupiedBeds / totalBeds) * 100.0) : 0.0;

    // 4. Pending Lab Orders (Pending, Pending Collection, Collected, Processing; excludes Completed, Resulted, Verified, Cancelled, Rejected)
    final pendingLabRow = await db.customSelect('''
      SELECT count(*) as count FROM lab_orders 
      WHERE LOWER(status) IN ('pending', 'pending collection', 'collected', 'processing')
        AND LOWER(status) NOT IN ('completed', 'cancelled', 'rejected', 'resulted', 'verified')
    ''').getSingle();

    final lowStockRow = await db
        .customSelect(
            'SELECT count(*) as count FROM medicines WHERE stock_qty <= reorder_level')
        .getSingle();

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

  // Reports Aggregates
  Future<Map<String, dynamic>> getReportsData({
    String? from,
    String? to,
  }) async {
    // Build an optional invoice date filter.
    final reportDate = "date(COALESCE(NULLIF(created_at, ''), date_time))";
    final dateFilter = from != null && to != null
        ? " WHERE $reportDate BETWEEN date('${_esc(from)}') AND date('${_esc(to)}')"
        : from != null
            ? " WHERE $reportDate >= date('${_esc(from)}')"
            : to != null
                ? " WHERE $reportDate <= date('${_esc(to)}')"
                : '';

    final revenueRow = await db.customSelect('''
      SELECT
        COALESCE(SUM(CASE WHEN LOWER(status) NOT IN ('cancelled', 'canceled', 'void', 'voided') THEN paid_paise ELSE 0 END), 0) AS total,
        COALESCE(SUM(CASE WHEN LOWER(status) NOT IN ('cancelled', 'canceled', 'void', 'voided') THEN due_paise ELSE 0 END), 0) AS due
      FROM invoices$dateFilter
    ''').getSingle();

    final opdVisitsRow = await db
        .customSelect('SELECT COUNT(*) AS count FROM opd_visits')
        .getSingle();

    final admissionsRow = await db
        .customSelect('SELECT COUNT(*) AS count FROM ipd_admissions')
        .getSingle();

    final deptRows = await db.customSelect('''
      SELECT
        bill_type,
        COUNT(*) AS tx_count,
        SUM(paid_paise) AS dept_total,
        MAX(date(COALESCE(NULLIF(created_at, ''), date_time))) AS latest_date
      FROM invoices$dateFilter
      GROUP BY bill_type
    ''').get();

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

  /// Wipes all patient, admission, appointment, visit, invoice, and lab order data from the database.
  Future<void> clearAllData() async {
    await db.customStatement('DELETE FROM opd_visits');
    await db.customStatement('DELETE FROM ipd_admissions');
    await db.customStatement('DELETE FROM appointments');
    await db.customStatement('DELETE FROM lab_orders');
    await db.customStatement('DELETE FROM invoices');
    await db.customStatement('DELETE FROM audit_logs');
    await db.customStatement('DELETE FROM stock_adjustments');
    await db.customStatement('DELETE FROM purchases');
    await db.customStatement('DELETE FROM patients');
    await db.customStatement('DELETE FROM patient_allergies');
    await db.customStatement(
        "UPDATE beds SET status = 'Available', patient_name = '', uhid = ''");
    await insertAuditLog('admin', 'RESET', 'Database',
        'All operational and clinical data cleared.');
  }
}
