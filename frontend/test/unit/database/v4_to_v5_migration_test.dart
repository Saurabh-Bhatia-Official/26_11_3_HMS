import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:path/path.dart' as p;

/// Builds a genuine pre-v5 (schemaVersion = 4) SQLite database file on disk
/// containing authentic v4 table DDLs (no `hospital_key` columns, global
/// `UNIQUE` / single-column PK constraints) so tests copy and upgrade real v4
/// SQLite files through `AppDatabase`'s `MigrationStrategy`.
class _LegacyV4Database extends GeneratedDatabase {
  _LegacyV4Database(super.executor, this._seedCallback);

  final Future<void> Function(_LegacyV4Database db) _seedCallback;

  @override
  int get schemaVersion => 4;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await _createV4Schema();
          await _seedCallback(this);
        },
      );

  Future<void> _createV4Schema() async {
    await customStatement('''
      CREATE TABLE patients (
        hospital_id INTEGER,
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        uuid TEXT NOT NULL,
        uhid TEXT NOT NULL,
        name TEXT NOT NULL,
        gender TEXT,
        dob TEXT,
        age_years INTEGER,
        phone TEXT,
        alt_phone TEXT,
        email TEXT,
        address TEXT,
        city TEXT,
        state TEXT,
        pincode TEXT,
        blood_group TEXT,
        emergency_contact_name TEXT,
        emergency_contact_phone TEXT,
        id_type TEXT,
        id_number TEXT,
        photo_path TEXT,
        is_vip INTEGER NOT NULL DEFAULT 0,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by INTEGER,
        updated_by INTEGER,
        is_deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await customStatement(
      'CREATE INDEX idx_patients_uhid ON patients(uhid)',
    );

    await customStatement('''
      CREATE TABLE patient_allergies (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        patient_id INTEGER NOT NULL REFERENCES patients(id),
        allergen TEXT NOT NULL,
        reaction TEXT,
        severity TEXT NOT NULL DEFAULT 'mild',
        created_at TEXT NOT NULL
      )
    ''');

    await customStatement('''
      CREATE TABLE settings (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        key TEXT NOT NULL UNIQUE,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await customStatement('''
      CREATE TABLE patient_sync_states (
        patient_uuid TEXT NOT NULL PRIMARY KEY,
        server_patient_id INTEGER,
        canonical_uhid TEXT,
        server_version INTEGER,
        server_status TEXT,
        sync_state TEXT NOT NULL DEFAULT 'PENDING',
        last_error_code TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    await customStatement('''
      CREATE TABLE patient_sync_outbox (
        operation_id TEXT NOT NULL PRIMARY KEY,
        patient_uuid TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload TEXT NOT NULL,
        base_version INTEGER,
        created_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        state TEXT NOT NULL DEFAULT 'PENDING',
        last_error_code TEXT
      )
    ''');

    await customStatement('''
      CREATE TABLE hospitals (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE app_users (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE staff (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE beds (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        bed_no TEXT UNIQUE NOT NULL,
        ward TEXT NOT NULL,
        bed_type TEXT NOT NULL,
        tariff_paise INTEGER DEFAULT 0,
        status TEXT NOT NULL,
        patient_name TEXT,
        uhid TEXT,
        created_at TEXT
      )
    ''');

    await customStatement('''
      CREATE TABLE appointments (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE opd_visits (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        appointment_id INTEGER UNIQUE,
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
    await customStatement(
      'CREATE UNIQUE INDEX idx_opd_visits_uuid ON opd_visits(uuid) WHERE uuid IS NOT NULL',
    );

    await customStatement('''
      CREATE TABLE ipd_admissions (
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
        discharge_info_json TEXT,
        created_at TEXT
      )
    ''');
    await customStatement(
      'CREATE UNIQUE INDEX idx_ipd_admissions_uuid ON ipd_admissions(uuid) WHERE uuid IS NOT NULL',
    );

    await customStatement('''
      CREATE TABLE lab_orders (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE medicines (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE medicine_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        medicine_id INTEGER,
        medicine_name TEXT NOT NULL,
        batch_no TEXT NOT NULL,
        expiry_date TEXT NOT NULL,
        stock_qty INTEGER DEFAULT 0,
        mrp_paise INTEGER DEFAULT 0,
        cost_paise INTEGER DEFAULT 0,
        created_at TEXT
      )
    ''');

    await customStatement('''
      CREATE TABLE invoices (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_name TEXT NOT NULL,
        action TEXT NOT NULL,
        entity TEXT NOT NULL,
        details TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        created_at TEXT
      )
    ''');

    await customStatement('''
      CREATE TABLE suppliers (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE purchases (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE stock_adjustments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        medicine_id INTEGER,
        medicine_name TEXT NOT NULL,
        batch_no TEXT NOT NULL,
        adjustment_qty INTEGER NOT NULL,
        reason TEXT NOT NULL,
        adjusted_by TEXT DEFAULT 'Pharmacist',
        adjusted_at TEXT NOT NULL
      )
    ''');

    await customStatement('''
      CREATE TABLE sync_outbox (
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
      )
    ''');

    await customStatement('''
      CREATE TABLE opd_sync_mappings (
        local_visit_uuid TEXT PRIMARY KEY,
        local_visit_id INTEGER NOT NULL,
        server_visit_id INTEGER NOT NULL,
        server_visit_uuid TEXT NOT NULL,
        acknowledged_at TEXT NOT NULL
      )
    ''');
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('caresync_v4_v5_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> buildV4Fixture(
    String filename,
    Future<void> Function(_LegacyV4Database db) seed,
  ) async {
    final file = File(p.join(tempDir.path, filename));
    final v4Db = _LegacyV4Database(NativeDatabase(file), seed);
    await v4Db.customSelect('SELECT 1').get();
    await v4Db.close();
    return file;
  }

  group('Database v4 -> v5 Migration & Safeguards', () {
    test(
      'multi-hospital DB copy upgrade preserves all rows, quarantines uncertain data as NULL, quarantines outbox ops, and creates pre-migration backup',
      () async {
        const p1Uuid = '11111111-1111-4111-8111-111111111111';
        const p2Uuid = '22222222-2222-4222-8222-222222222222';
        const p3Uuid = '33333333-3333-4333-8333-333333333333';
        const now = '2026-01-01T00:00:00.000Z';

        final originalFile = await buildV4Fixture('multi_v4.sqlite', (db) async {
          await db.customStatement(
            "INSERT INTO hospitals (id, uuid, name, code, type) VALUES "
            "(1, 'h1', 'Hospital A', 'HA', 'General'), "
            "(2, 'h2', 'Hospital B', 'HB', 'General')",
          );
          await db.customStatement(
            "INSERT INTO app_users (uuid, username, full_name, role, password_hash, hospital_id, hospital_name) VALUES "
            "('u1', 'admin_a', 'Admin A', 'Admin', 'h', 1, 'Hospital A'), "
            "('u2', 'admin_b', 'Admin B', 'Admin', 'h', 2, 'Hospital B')",
          );
          // p1 -> explicit hospital_id 1; p2 -> explicit hospital_id 2; p3 -> NULL (uncertain)
          await db.customStatement(
            "INSERT INTO patients (hospital_id, uuid, uhid, name, phone, created_at, updated_at) VALUES "
            "(1, '$p1Uuid', 'UHID-001', 'Ravi Sharma', '9999999999', '$now', '$now'), "
            "(2, '$p2Uuid', 'UHID-001', 'Anita Verma', '9999999999', '$now', '$now'), "
            "(NULL, '$p3Uuid', 'UHID-009', 'Legacy Unknown', '9999999999', '$now', '$now')",
          );
          await db.customStatement(
            "INSERT INTO patient_allergies (patient_id, allergen, created_at) VALUES "
            "(1, 'Penicillin', '$now'), (2, 'Sulfa', '$now'), (3, 'Latex', '$now')",
          );
          await db.customStatement(
            "INSERT INTO staff (name, role, phone, email) VALUES ('Dr. Shared Name', 'Doctor', '9999999999', 'doc@a.local')",
          );
          await db.customStatement(
            "INSERT INTO beds (bed_no, ward, bed_type, status) VALUES ('ICU-01', 'ICU', 'ICU', 'Available')",
          );
          await db.customStatement(
            "INSERT INTO appointments (patient_name, uhid, doctor_name, department, date, time_slot, status, visit_type) VALUES "
            "('Ravi Sharma', 'UHID-001', 'Dr. Shared Name', 'Cardiology', '2026-01-01', '10:00', 'Scheduled', 'New')",
          );
          await db.customStatement(
            "INSERT INTO opd_visits (appointment_id, uuid, patient_name, uhid, doctor_name, department, status) VALUES "
            "(1, 'opd-uuid-1', 'Ravi Sharma', 'UHID-001', 'Dr. Shared Name', 'Cardiology', 'Waiting')",
          );
          await db.customStatement(
            "INSERT INTO ipd_admissions (uuid, visit_uuid, patient_name, uhid, ward, bed_no, doctor_name, admit_date, status) VALUES "
            "('ipd-uuid-1', 'opd-uuid-1', 'Ravi Sharma', 'UHID-001', 'ICU', 'ICU-01', 'Dr. Shared Name', '2026-01-01', 'Admitted')",
          );
          await db.customStatement(
            "INSERT INTO lab_orders (order_no, patient_name, uhid, test_name, doctor_name, priority, status) VALUES "
            "('LAB-100', 'Ravi Sharma', 'UHID-001', 'CBC', 'Dr. Shared Name', 'Routine', 'Pending')",
          );
          await db.customStatement(
            "INSERT INTO invoices (invoice_no, patient_name, uhid, bill_type, status, date_time) VALUES "
            "('INV-100', 'Ravi Sharma', 'UHID-001', 'OPD', 'Paid', '$now')",
          );
          await db.customStatement(
            "INSERT INTO medicines (name, stock_qty) VALUES ('Paracetamol', 100)",
          );
          await db.customStatement(
            "INSERT INTO medicine_batches (medicine_id, medicine_name, batch_no, expiry_date, stock_qty) VALUES "
            "(1, 'Paracetamol', 'B1', '2027-01-01', 100)",
          );
          await db.customStatement(
            "INSERT INTO suppliers (name) VALUES ('MedSupply')",
          );
          await db.customStatement(
            "INSERT INTO purchases (invoice_no, supplier_id, supplier_name, invoice_date) VALUES "
            "('PO-1', 1, 'MedSupply', '2026-01-01')",
          );
          await db.customStatement(
            "INSERT INTO stock_adjustments (medicine_id, medicine_name, batch_no, adjustment_qty, reason, adjusted_at) VALUES "
            "(1, 'Paracetamol', 'B1', -2, 'Damaged', '$now')",
          );
          await db.customStatement(
            "INSERT INTO audit_logs (user_name, action, entity, details, timestamp) VALUES "
            "('admin_a', 'CREATE', 'Patient', 'Created', 'Now')",
          );
          await db.customStatement(
            "INSERT INTO settings (key, value, updated_at) VALUES "
            "('active_hospital_id', '1', '$now'), "
            "('hospital_name', 'Hospital A', '$now'), "
            "('uhid_prefix', 'HA', '$now')",
          );
          await db.customStatement(
            "INSERT INTO patient_sync_states (patient_uuid, sync_state, updated_at) VALUES "
            "('$p1Uuid', 'SYNCED', '$now'), "
            "('$p3Uuid', 'PENDING', '$now')",
          );
          await db.customStatement(
            "INSERT INTO patient_sync_outbox (operation_id, patient_uuid, operation, payload, created_at, state) VALUES "
            "('op-attributed', '$p1Uuid', 'CREATE', '{}', '$now', 'PENDING'), "
            "('op-uncertain', '$p3Uuid', 'CREATE', '{}', '$now', 'PENDING'), "
            "('op-orphan', '44444444-4444-4444-8444-444444444444', 'UPDATE', '{}', '$now', 'BLOCKED_AUTH')",
          );
          await db.customStatement(
            "INSERT INTO sync_outbox (operation_id, resource_type, method, path, payload_json, status, created_at) VALUES "
            "('hms-op-1', 'opd_visit', 'POST', '/api/opd', '{}', 'pending', '$now')",
          );
          await db.customStatement(
            "INSERT INTO opd_sync_mappings (local_visit_uuid, local_visit_id, server_visit_id, server_visit_uuid, acknowledged_at) VALUES "
            "('opd-uuid-1', 1, 901, 'srv-901', '$now')",
          );
        });

        final originalBytes = await originalFile.readAsBytes();
        final copyFile = File(p.join(tempDir.path, 'multi_copy_upgrade.sqlite'));
        await originalFile.copy(copyFile.path);

        final upgradedDb = AppDatabase.forTesting(NativeDatabase(copyFile));
        addTearDown(upgradedDb.close);
        await upgradedDb.open();

        // 1. Report & recoverable backup checks
        final report = upgradedDb.lastV5MigrationReport;
        expect(report, isNotNull);
        expect(report!.fromVersion, 4);
        expect(report.soleUnambiguousHospitalKey, isNull);
        expect(report.integrityCheckPassed, isTrue);
        expect(report.foreignKeyCheckPassed, isTrue);
        expect(report.postRowCounts, equals(report.preRowCounts));

        expect(report.backupPath, isNotNull);
        final backupFile = File(report.backupPath!);
        expect(backupFile.existsSync(), isTrue);
        expect(await backupFile.readAsBytes(), equals(originalBytes));
        // Original untouched v4 source file remains byte-identical.
        expect(await originalFile.readAsBytes(), equals(originalBytes));

        // 2. Patient attribution & quarantine (NO name/phone guessing!)
        final patientRows = await upgradedDb
            .customSelect('SELECT id, uuid, hospital_key FROM patients ORDER BY id')
            .get();
        expect(patientRows.length, 3);
        expect(patientRows[0].data['hospital_key'], 'local_id:1');
        expect(patientRows[1].data['hospital_key'], 'local_id:2');
        expect(patientRows[2].data['hospital_key'], isNull);

        // 3. Allergy integer FK inheritance
        final allergyRows = await upgradedDb
            .customSelect(
                'SELECT patient_id, hospital_key FROM patient_allergies ORDER BY patient_id')
            .get();
        expect(allergyRows[0].data['hospital_key'], 'local_id:1');
        expect(allergyRows[1].data['hospital_key'], 'local_id:2');
        expect(allergyRows[2].data['hospital_key'], isNull);

        // 4. Ambiguous tables in multi-hospital DB must stay quarantined (NULL)
        for (final table in const [
          'staff',
          'beds',
          'appointments',
          'opd_visits',
          'ipd_admissions',
          'lab_orders',
          'invoices',
          'medicines',
          'medicine_batches',
          'suppliers',
          'purchases',
          'stock_adjustments',
          'audit_logs',
          'opd_sync_mappings',
        ]) {
          final rows = await upgradedDb
              .customSelect('SELECT hospital_key FROM $table')
              .get();
          expect(rows.single.data['hospital_key'], isNull,
              reason: '$table must be quarantined with NULL in ambiguous multi-hospital v4 DB');
        }

        // 5. Outbox quarantine guarantees uncertain sync ops are never replayed
        final outboxRows = await upgradedDb
            .customSelect(
              'SELECT operation_id, hospital_key, state, last_error_code '
              'FROM patient_sync_outbox ORDER BY operation_id',
            )
            .get();
        final byId = {
          for (final r in outboxRows) r.data['operation_id'] as String: r.data,
        };
        expect(byId['op-attributed']!['hospital_key'], 'local_id:1');
        expect(byId['op-attributed']!['state'], 'PENDING');

        expect(byId['op-uncertain']!['hospital_key'], isNull);
        expect(byId['op-uncertain']!['state'], 'QUARANTINED');
        expect(
          byId['op-uncertain']!['last_error_code'],
          'QUARANTINED_TENANT_UNKNOWN_V5',
        );

        expect(byId['op-orphan']!['hospital_key'], isNull);
        expect(byId['op-orphan']!['state'], 'QUARANTINED');

        final hmsOutbox = await upgradedDb
            .customSelect('SELECT hospital_key, status, last_error FROM sync_outbox')
            .getSingle();
        expect(hmsOutbox.data['hospital_key'], isNull);
        expect(hmsOutbox.data['status'], 'quarantined');
        expect(hmsOutbox.data['last_error'], 'QUARANTINED_TENANT_UNKNOWN_V5');

        // 6. Settings separation: global keys get '', hospital keys quarantined
        final settingsRows = await upgradedDb
            .customSelect('SELECT key, hospital_key FROM settings')
            .get();
        final settingsMap = {
          for (final r in settingsRows) r.data['key'] as String: r.data['hospital_key'],
        };
        expect(settingsMap['active_hospital_id'], '');
        expect(settingsMap['hospital_name'], isNull);
        expect(settingsMap['uhid_prefix'], isNull);
      },
    );

    test(
      'single unambiguous local hospital DB attributes all un-tagged legacy rows to local_id:<id> with zero data loss',
      () async {
        const pUuid = '55555555-5555-4555-8555-555555555555';
        const now = '2026-01-01T00:00:00.000Z';

        final file = await buildV4Fixture('single_hosp_v4.sqlite', (db) async {
          await db.customStatement(
            "INSERT INTO hospitals (id, uuid, name, code, type) VALUES "
            "(1, '00000000-0000-0000-0000-000000000001', 'CareSync Central Hospital', 'CS-CENTRAL', 'General')",
          );
          await db.customStatement(
            "INSERT INTO app_users (uuid, username, full_name, role, password_hash, hospital_id, hospital_name) VALUES "
            "('u-sa', 'superadmin', 'Super Admin', 'Super Admin', 'h', NULL, NULL), "
            "('u-1', 'admin', 'Admin', 'Admin', 'h', 1, 'CareSync Central Hospital')",
          );
          await db.customStatement(
            "INSERT INTO patients (hospital_id, uuid, uhid, name, created_at, updated_at) VALUES "
            "(NULL, '$pUuid', 'UHID-001', 'Legacy Clinic Patient', '$now', '$now')",
          );
          await db.customStatement(
            "INSERT INTO beds (bed_no, ward, bed_type, status) VALUES ('GEN-01', 'General', 'Standard', 'Available')",
          );
          await db.customStatement(
            "INSERT INTO opd_visits (uuid, patient_name, uhid, doctor_name, department, status) VALUES "
            "('opd-solo-1', 'Legacy Clinic Patient', 'UHID-001', 'Dr. X', 'OPD', 'Completed')",
          );
          await db.customStatement(
            "INSERT INTO opd_sync_mappings (local_visit_uuid, local_visit_id, server_visit_id, server_visit_uuid, acknowledged_at) VALUES "
            "('opd-solo-1', 1, 50, 'srv-50', '$now')",
          );
          await db.customStatement(
            "INSERT INTO settings (key, value, updated_at) VALUES "
            "('active_hospital_id', '1', '$now'), "
            "('hospital_name', 'CareSync Central Hospital', '$now')",
          );
        });

        final upgradedDb = AppDatabase.forTesting(NativeDatabase(file));
        addTearDown(upgradedDb.close);
        await upgradedDb.open();

        final report = upgradedDb.lastV5MigrationReport!;
        expect(report.soleUnambiguousHospitalKey, 'local_id:1');
        expect(report.quarantinedCounts, isEmpty);
        expect(report.postRowCounts, equals(report.preRowCounts));

        final patient = await upgradedDb
            .customSelect('SELECT hospital_key FROM patients')
            .getSingle();
        expect(patient.data['hospital_key'], 'local_id:1');

        final bed = await upgradedDb
            .customSelect('SELECT hospital_key FROM beds')
            .getSingle();
        expect(bed.data['hospital_key'], 'local_id:1');

        final mapping = await upgradedDb
            .customSelect('SELECT hospital_key FROM opd_sync_mappings')
            .getSingle();
        expect(mapping.data['hospital_key'], 'local_id:1');

        final hospSetting = await upgradedDb
            .customSelect("SELECT hospital_key FROM settings WHERE key = 'hospital_name'")
            .getSingle();
        expect(hospSetting.data['hospital_key'], 'local_id:1');

        final globalSetting = await upgradedDb
            .customSelect("SELECT hospital_key FROM settings WHERE key = 'active_hospital_id'")
            .getSingle();
        expect(globalSetting.data['hospital_key'], '');
      },
    );

    test(
      'single local hospital DB with remote-synced hospital_name mismatch refuses blind assignment and quarantines rows',
      () async {
        const pUuid = '66666666-6666-4666-8666-666666666666';
        const now = '2026-01-01T00:00:00.000Z';

        final file = await buildV4Fixture('remote_conflict_v4.sqlite', (db) async {
          await db.customStatement(
            "INSERT INTO hospitals (id, uuid, name, code, type) VALUES "
            "(1, '00000000-0000-0000-0000-000000000001', 'CareSync Central Hospital', 'CS-CENTRAL', 'General')",
          );
          await db.customStatement(
            "INSERT INTO patients (hospital_id, uuid, uhid, name, created_at, updated_at) VALUES "
            "(NULL, '$pUuid', 'UHID-CLOUD', 'Cloud Synced Patient', '$now', '$now')",
          );
          await db.customStatement(
            "INSERT INTO patient_sync_states (patient_uuid, server_patient_id, sync_state, updated_at) VALUES "
            "('$pUuid', 777, 'SYNCED', '$now')",
          );
          await db.customStatement(
            "INSERT INTO settings (key, value, updated_at) VALUES "
            "('hospital_name', 'Apollo Remote Branch', '$now')",
          );
        });

        final upgradedDb = AppDatabase.forTesting(NativeDatabase(file));
        addTearDown(upgradedDb.close);
        await upgradedDb.open();

        final report = upgradedDb.lastV5MigrationReport!;
        expect(report.soleUnambiguousHospitalKey, isNull);

        final p = await upgradedDb
            .customSelect('SELECT hospital_key FROM patients')
            .getSingle();
        expect(p.data['hospital_key'], isNull);

        final s = await upgradedDb
            .customSelect('SELECT hospital_key FROM patient_sync_states')
            .getSingle();
        expect(s.data['hospital_key'], isNull);
      },
    );

    test(
      'hospital-scoped composite unique constraints allow identical identifiers across Hospital A and B while rejecting duplicates within the same hospital',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        await db.open();

        const keyA = 'local_id:1';
        const keyB = 'local_id:2';
        const sharedUuid = '77777777-7777-4777-8777-777777777777';
        const now = '2026-01-01T00:00:00.000Z';

        // Beds: 'ICU-01' allowed in A and B, rejected twice in A
        await db.customStatement(
          "INSERT INTO beds (hospital_key, bed_no, ward, bed_type, status) VALUES (?, 'ICU-01', 'ICU', 'ICU', 'Available')",
          [keyA],
        );
        await db.customStatement(
          "INSERT INTO beds (hospital_key, bed_no, ward, bed_type, status) VALUES (?, 'ICU-01', 'ICU', 'ICU', 'Available')",
          [keyB],
        );
        await expectLater(
          db.customStatement(
            "INSERT INTO beds (hospital_key, bed_no, ward, bed_type, status) VALUES (?, 'ICU-01', 'ICU', 'ICU', 'Available')",
            [keyA],
          ),
          throwsA(anything),
        );

        // Lab orders: 'LAB-1' allowed in A and B, rejected twice in A
        await db.customStatement(
          "INSERT INTO lab_orders (hospital_key, order_no, patient_name, uhid, test_name, doctor_name, priority, status) "
          "VALUES (?, 'LAB-1', 'Pat A', 'U1', 'CBC', 'Doc', 'Routine', 'Pending')",
          [keyA],
        );
        await db.customStatement(
          "INSERT INTO lab_orders (hospital_key, order_no, patient_name, uhid, test_name, doctor_name, priority, status) "
          "VALUES (?, 'LAB-1', 'Pat B', 'U1', 'CBC', 'Doc', 'Routine', 'Pending')",
          [keyB],
        );
        await expectLater(
          db.customStatement(
            "INSERT INTO lab_orders (hospital_key, order_no, patient_name, uhid, test_name, doctor_name, priority, status) "
            "VALUES (?, 'LAB-1', 'Pat A2', 'U2', 'CBC', 'Doc', 'Routine', 'Pending')",
            [keyA],
          ),
          throwsA(anything),
        );

        // Invoices: 'INV-1' allowed in A and B, rejected twice in A
        await db.customStatement(
          "INSERT INTO invoices (hospital_key, invoice_no, patient_name, uhid, bill_type, status, date_time) "
          "VALUES (?, 'INV-1', 'Pat A', 'U1', 'OPD', 'Paid', '$now')",
          [keyA],
        );
        await db.customStatement(
          "INSERT INTO invoices (hospital_key, invoice_no, patient_name, uhid, bill_type, status, date_time) "
          "VALUES (?, 'INV-1', 'Pat B', 'U1', 'OPD', 'Paid', '$now')",
          [keyB],
        );
        await expectLater(
          db.customStatement(
            "INSERT INTO invoices (hospital_key, invoice_no, patient_name, uhid, bill_type, status, date_time) "
            "VALUES (?, 'INV-1', 'Pat A2', 'U2', 'OPD', 'Paid', '$now')",
            [keyA],
          ),
          throwsA(anything),
        );

        // Settings: same key allowed in global '', A, and B, rejected twice in A
        await db.settingsDao
            .upsertSetting('hospital_name', 'Hospital A', hospitalKey: keyA);
        await db.settingsDao
            .upsertSetting('hospital_name', 'Hospital B', hospitalKey: keyB);
        await expectLater(
          db.customStatement(
            "INSERT INTO settings (hospital_key, key, value, updated_at) VALUES (?, 'hospital_name', 'Dup', '$now')",
            [keyA],
          ),
          throwsA(anything),
        );

        // Sync states: same patient_uuid allowed in A and B, rejected twice in A
        await db.customStatement(
          "INSERT INTO patient_sync_states (hospital_key, patient_uuid, sync_state, updated_at) VALUES (?, ?, 'SYNCED', '$now')",
          [keyA, sharedUuid],
        );
        await db.customStatement(
          "INSERT INTO patient_sync_states (hospital_key, patient_uuid, sync_state, updated_at) VALUES (?, ?, 'SYNCED', '$now')",
          [keyB, sharedUuid],
        );
        await expectLater(
          db.customStatement(
            "INSERT INTO patient_sync_states (hospital_key, patient_uuid, sync_state, updated_at) VALUES (?, ?, 'PENDING', '$now')",
            [keyA, sharedUuid],
          ),
          throwsA(anything),
        );
      },
    );
  });
}
