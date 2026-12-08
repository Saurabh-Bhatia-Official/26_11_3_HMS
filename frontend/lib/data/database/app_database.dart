import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';

import 'package:hospital_management/data/database/daos/hms_dao.dart';
import 'package:hospital_management/data/database/daos/patient_sync_dao.dart';
import 'package:hospital_management/data/database/daos/patients_dao.dart';
import 'package:hospital_management/data/database/daos/settings_dao.dart';
import 'package:hospital_management/data/database/tables/patient_allergies_table.dart';
import 'package:hospital_management/data/database/tables/patients_table.dart';
import 'package:hospital_management/data/database/tables/settings_table.dart';

part 'app_database.g.dart';

/// User record returned for authentication
class UserAuthRecord {
  UserAuthRecord({
    required this.id,
    required this.uuid,
    required this.username,
    required this.fullName,
    required this.role,
    required this.email,
    this.avatarPath,
    required this.passwordHash,
    this.hospitalId,
    this.hospitalName,
    this.failedAttempts,
    this.lockedUntil,
    this.isDeleted = false,
  });
  final int id;
  final String uuid;
  final String username;
  final String fullName;
  final String role;
  final String email;
  final String? avatarPath;
  final String passwordHash;
  final int? hospitalId;
  final String? hospitalName;
  final int? failedAttempts;
  final String? lockedUntil;
  final bool isDeleted;
}

/// Singleton Drift database for the Hospital Management System.
///
/// Access via [AppDatabase.instance] or inject via Riverpod.
@DriftDatabase(
  tables: [
    Patients,
    PatientAllergies,
    Settings,
  ],
  daos: [
    PatientsDao,
    SettingsDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase._({QueryExecutor? executor, int? schemaVersionOverride})
      : _schemaVersionOverride = schemaVersionOverride,
        super(executor ?? _openConnection());

  final int? _schemaVersionOverride;

  // ── Singleton ─────────────────────────────────────────────────────────────

  static AppDatabase? _instance;

  static AppDatabase get instance {
    _instance ??= AppDatabase._();
    return _instance!;
  }

  /// For testing: inject an in-memory executor.
  static AppDatabase forTesting(QueryExecutor executor) =>
      AppDatabase._(executor: executor);

  /// Opens a test database at a historical Drift version so file-backed
  /// upgrade tests can exercise the real [MigrationStrategy].
  static AppDatabase forTestingAtVersion(
    QueryExecutor executor,
    int version,
  ) =>
      AppDatabase._(executor: executor, schemaVersionOverride: version);

  // ── Schema ────────────────────────────────────────────────────────────────

  @override
  int get schemaVersion => _schemaVersionOverride ?? 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          // Version 5 is used only by migration tests to construct a legacy
          // database before upgrading it to version 6.
          if (schemaVersion >= 6) {
            await _enforcePatientUuidUniqueness();
          }
          await _createPatientSyncTables();
          // Seed default settings.
          await settingsDao.upsertSetting('uhid_prefix', 'UHID');
          await settingsDao.upsertSetting('uhid_sequence', '0');
          await settingsDao.upsertSetting('hospital_name', 'CareSync');
          await settingsDao.upsertSetting('currency_symbol', '₹');
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            // Older databases did not have the patient sync tables.
            await _createPatientSyncTables();
          }

          if (from < 3) {
            // Preserve existing patients; do not guess their hospital owner.
            await _addColumnIfMissing(
              table: 'patients',
              column: 'hospital_id',
              definition: 'INTEGER',
            );
          }

          if (from < 4) {
            // ipd_admissions is created by HmsDao rather than Drift's table
            // generator. Upgrade it only when the table already exists.
            final tables = await customSelect(
              "SELECT name FROM sqlite_master "
              "WHERE type = 'table' AND name = 'ipd_admissions'",
            ).get();

            if (tables.isNotEmpty) {
              await _addColumnIfMissing(
                table: 'ipd_admissions',
                column: 'discharge_info_json',
                definition: 'TEXT',
              );
            }
          }

          if (from < 5) {
            // Preserve existing records. Legacy records remain unassigned
            // until their actual hospital ownership is verified.

            final outboxColumns = await customSelect(
              'PRAGMA table_info(patient_sync_outbox)',
            ).get();

            final statesColumns = await customSelect(
              'PRAGMA table_info(patient_sync_states)',
            ).get();

            final hasOutboxHospitalId = outboxColumns.any(
              (column) => column.data['name'] == 'hospital_id',
            );

            final hasStatesHospitalId = statesColumns.any(
              (column) => column.data['name'] == 'hospital_id',
            );

            if (!hasOutboxHospitalId) {
              await customStatement(
                'ALTER TABLE patient_sync_outbox ADD COLUMN hospital_id INTEGER',
              );
            }

            if (!hasStatesHospitalId) {
              await customStatement(
                'ALTER TABLE patient_sync_states ADD COLUMN hospital_id INTEGER',
              );
            }

            await customStatement(
              'CREATE INDEX IF NOT EXISTS patient_sync_outbox_hospital_idx '
              'ON patient_sync_outbox(hospital_id, state)',
            );

            await customStatement(
              'CREATE INDEX IF NOT EXISTS patient_sync_states_hospital_idx '
              'ON patient_sync_states(hospital_id, patient_uuid)',
            );
          }

          if (from < 6) {
            await _enforcePatientUuidUniqueness();
          }
        },
      );

  /// Enforces global patient UUID uniqueness without deleting or modifying
  /// existing patient records.
  ///
  /// If legacy duplicates exist, triggers prevent new duplicates while
  /// preserving the existing records for manual reconciliation.
  Future<void> _enforcePatientUuidUniqueness() async {
    final duplicates = await customSelect('''
      SELECT uuid, COUNT(*) AS duplicate_count
      FROM patients
      GROUP BY uuid
      HAVING COUNT(*) > 1
    ''').get();

    if (duplicates.isEmpty) {
      await customStatement('''
        DROP TRIGGER IF EXISTS patients_uuid_unique_insert
      ''');

      await customStatement('''
        DROP TRIGGER IF EXISTS patients_uuid_unique_update
      ''');

      await customStatement('''
        CREATE UNIQUE INDEX IF NOT EXISTS idx_patients_uuid_unique
        ON patients(uuid)
      ''');
    } else {
      // Existing duplicate records are preserved. The trigger fallback
      // prevents new collisions until legacy duplicates are reconciled.
      await customStatement('''
        DROP INDEX IF EXISTS idx_patients_uuid_unique
      ''');

      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS patients_uuid_unique_insert
        BEFORE INSERT ON patients
        WHEN EXISTS (
          SELECT 1 FROM patients WHERE uuid = NEW.uuid
        )
        BEGIN
          SELECT RAISE(ABORT, 'Duplicate patient UUID');
        END
      ''');

      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS patients_uuid_unique_update
        BEFORE UPDATE OF uuid ON patients
        WHEN NEW.uuid <> OLD.uuid
         AND EXISTS (
           SELECT 1 FROM patients
           WHERE uuid = NEW.uuid AND id <> OLD.id
         )
        BEGIN
          SELECT RAISE(ABORT, 'Duplicate patient UUID');
        END
      ''');
    }
  }

  /// Adds a SQLite column only when it is not already present.
  Future<void> _addColumnIfMissing({
    required String table,
    required String column,
    required String definition,
  }) async {
    final columns = await customSelect('PRAGMA table_info($table)').get();
    final exists = columns.any((row) => row.data['name'] == column);

    if (!exists) {
      await customStatement(
        'ALTER TABLE $table ADD COLUMN $column $definition',
      );
    }
  }

  Future<void> _createPatientSyncTables() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS patient_sync_states (
        patient_uuid TEXT NOT NULL PRIMARY KEY,
        hospital_id INTEGER NOT NULL,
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
      CREATE TABLE IF NOT EXISTS patient_sync_outbox (
        operation_id TEXT NOT NULL PRIMARY KEY,
        patient_uuid TEXT NOT NULL,
        hospital_id INTEGER NOT NULL,
        operation TEXT NOT NULL,
        payload TEXT NOT NULL,
        base_version INTEGER,
        created_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        state TEXT NOT NULL DEFAULT 'PENDING',
        last_error_code TEXT
      )
    ''');

    await _createPatientSyncIndexes();
  }

  Future<void> _createPatientSyncIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS patient_sync_outbox_order_idx '
      'ON patient_sync_outbox(hospital_id, state, created_at, operation_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS patient_sync_outbox_patient_idx '
      'ON patient_sync_outbox(hospital_id, patient_uuid, state)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS patient_sync_states_hospital_idx '
      'ON patient_sync_states(hospital_id, patient_uuid)',
    );
  }

  // ── Connection ────────────────────────────────────────────────────────────
  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'hospital_hms',
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.dart.js'),
      ),
    );
  }

  late final HmsDao hmsDao = HmsDao(this);
  late final PatientSyncDao patientSyncDao = PatientSyncDao(this);

  // ── Public Helpers ────────────────────────────────────────────────────────

  Future<void> open() async {
    await customSelect('SELECT 1').get();
    await hmsDao.initTablesAndSeed();
    await _seedDemoUsers();
  }

  Future<String?> getSetting(String key) async {
    final row = await settingsDao.getSetting(key);
    return row?.value;
  }

  Future<void> saveSetting(String key, String value) =>
      settingsDao.upsertSetting(key, value);

  // ── User Authentication Storage ───────────────────────────────────────────

  /// Built-in demo accounts with verified SHA-256 salted hashes.
  static final Map<String, UserAuthRecord> _demoUsers = {
    'superadmin': UserAuthRecord(
      id: 0,
      uuid: '00000000-0000-0000-0000-000000000000',
      username: 'superadmin',
      fullName: 'Super Administrator',
      role: 'Super Admin',
      email: 'superadmin@caresync.health',
      passwordHash:
          'salt_superadmin_secure:1c4d9bc26920b4e694f5e096a4e3827be11f39ec8d96e8e8bd3685c576f715e4',
      isDeleted: false,
    ),
    'admin': UserAuthRecord(
      id: 1,
      uuid: '00000000-0000-0000-0000-000000000001',
      username: 'admin',
      fullName: 'Hospital Administrator',
      role: 'Admin',
      email: 'admin@hospital.local',
      passwordHash:
          'salt_admin_secure:18efdf6a78016d99624c2352ff2a9671887f6fa810eab9d408e12214604cef10',
      isDeleted: false,
    ),
    'doctor': UserAuthRecord(
      id: 2,
      uuid: '00000000-0000-0000-0000-000000000002',
      username: 'doctor',
      fullName: 'Duty Doctor',
      role: 'Doctor',
      email: 'doctor@hospital.local',
      passwordHash:
          'salt_doctor_secure:1fa1c23b7c09a5390480e9320e1e4af4324cfd92cf764fab187e8711dab456e3',
      isDeleted: false,
    ),
    'nurse': UserAuthRecord(
      id: 3,
      uuid: '00000000-0000-0000-0000-000000000003',
      username: 'nurse',
      fullName: 'Staff Nurse',
      role: 'Nurse',
      email: 'nurse@hospital.local',
      passwordHash:
          'salt_nurse_secure:e3f44a61fc988df0f706af94a0435fae549f419ea0dc518b7b2c8a45db9dc740',
      isDeleted: false,
    ),
    'reception': UserAuthRecord(
      id: 4,
      uuid: '00000000-0000-0000-0000-000000000004',
      username: 'reception',
      fullName: 'Front Desk Receptionist',
      role: 'Receptionist',
      email: 'reception@hospital.local',
      passwordHash:
          'salt_reception_secure:426b1f0e540915bc1ccc8d17e5523d1464840b39dee28bdb6a71066e1665b175',
      isDeleted: false,
    ),
    'pharmacy': UserAuthRecord(
      id: 5,
      uuid: '00000000-0000-0000-0000-000000000005',
      username: 'pharmacy',
      fullName: 'Chief Pharmacist',
      role: 'Pharmacist',
      email: 'pharmacy@hospital.local',
      passwordHash:
          'salt_pharmacy_secure:1cb40934731e5ae5198eafd8e1d4b6fe354c39da7a62e6c602137de991a88635',
      isDeleted: false,
    ),
    'lab': UserAuthRecord(
      id: 6,
      uuid: '00000000-0000-0000-0000-000000000006',
      username: 'lab',
      fullName: 'Laboratory Technician',
      role: 'Lab Technician',
      email: 'lab@hospital.local',
      passwordHash:
          'salt_lab_secure:bbd238ae3a6e1c2eab09256778e0bb7aef9bdae8cf20ee388ef1bddf16feb76a',
      isDeleted: false,
    ),
    'accounts': UserAuthRecord(
      id: 7,
      uuid: '00000000-0000-0000-0000-000000000007',
      username: 'accounts',
      fullName: 'Billing Officer',
      role: 'Accounts',
      email: 'accounts@hospital.local',
      passwordHash:
          'salt_accounts_secure:14263c8df7b9ba1c1bbcb2515732f435245db246988ee2c8174bb37c7f5947e4',
      isDeleted: false,
    ),
    'user': UserAuthRecord(
      id: 8,
      uuid: '00000000-0000-0000-0000-000000000008',
      username: 'user',
      fullName: 'Hospital Staff Member',
      role: 'Staff',
      email: 'staff@hospital.local',
      passwordHash:
          'salt_user_secure:b817a531b8746650926e46ad1c96e13d2fd1a5e9bcfeca070d4cf82f629989e0',
      isDeleted: false,
    ),
  };

  // ── Seed Demo Users ──────────────────────────────────────────────────────

  Future<void> _seedDemoUsers() async {
    final now = DateTime.now().toIso8601String();

    final demoUsers = [
      {
        'uuid': 'user-demo-superadmin',
        'username': 'superadmin',
        'fullName': 'Super Administrator',
        'role': 'Super Admin',
        'email': 'superadmin@caresync.health',
        'passwordHash':
            hashPassword('superadmin@1234', 'salt_superadmin_secure'),
        'hospitalId': null,
        'hospitalName': null,
      },
      {
        'uuid': 'user-demo-admin',
        'username': 'admin',
        'fullName': 'Hospital Administrator',
        'role': 'Admin',
        'email': 'admin@hospital.local',
        'passwordHash': hashPassword('admin@1234', 'salt_admin_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-doctor',
        'username': 'doctor',
        'fullName': 'Duty Doctor',
        'role': 'Doctor',
        'email': 'doctor@hospital.local',
        'passwordHash': hashPassword('doctor@1234', 'salt_doctor_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-nurse',
        'username': 'nurse',
        'fullName': 'Staff Nurse',
        'role': 'Nurse',
        'email': 'nurse@hospital.local',
        'passwordHash': hashPassword('nurse@1234', 'salt_nurse_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-reception',
        'username': 'reception',
        'fullName': 'Front Desk Receptionist',
        'role': 'Receptionist',
        'email': 'reception@hospital.local',
        'passwordHash': hashPassword('reception@1234', 'salt_reception_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-staff',
        'username': 'staff',
        'fullName': 'General Staff Member',
        'role': 'Staff',
        'email': 'staff@hospital.local',
        'passwordHash': hashPassword('staff@1234', 'salt_staff_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-pharmacy',
        'username': 'pharmacy',
        'fullName': 'Chief Pharmacist',
        'role': 'Pharmacist',
        'email': 'pharmacy@hospital.local',
        'passwordHash': hashPassword('pharmacy@1234', 'salt_pharmacy_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-lab',
        'username': 'lab',
        'fullName': 'Laboratory Technician',
        'role': 'Lab Technician',
        'email': 'lab@hospital.local',
        'passwordHash': hashPassword('lab@1234', 'salt_lab_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
      {
        'uuid': 'user-demo-accounts',
        'username': 'accounts',
        'fullName': 'Billing & Accounts Officer',
        'role': 'Accounts',
        'email': 'accounts@hospital.local',
        'passwordHash': hashPassword('accounts@1234', 'salt_accounts_secure'),
        'hospitalId': 1,
        'hospitalName': 'CareSync Central Hospital',
      },
    ];

    String esc(String s) => s.replaceAll("'", "''");
    for (final u in demoUsers) {
      await customStatement('''
        INSERT OR IGNORE INTO app_users
          (uuid, username, full_name, role, email, password_hash,
           hospital_id, hospital_name, is_deleted, created_at, updated_at)
        VALUES (
          '${esc(u['uuid'] as String)}',
          '${esc(u['username'] as String)}',
          '${esc(u['fullName'] as String)}',
          '${esc(u['role'] as String)}',
          '${esc(u['email'] as String)}',
          '${esc(u['passwordHash'] as String)}',
          ${u['hospitalId'] ?? 'NULL'},
          '${esc(u['hospitalName'] as String? ?? '')}',
          0, '$now', '$now'
        )
      ''');
    }
  }

  /// Register or create a regular user account in the app_users table.
  Future<void> createRegularUser({
    required String username,
    required String passwordHash,
    required String fullName,
    required String role,
    required String email,
    int? hospitalId,
    String? hospitalName,
  }) async {
    await hmsDao.insertUser(
      uuid: 'user-${DateTime.now().millisecondsSinceEpoch}',
      username: username.trim(),
      fullName: fullName,
      role: role,
      passwordHash: passwordHash,
      email: email,
      hospitalId: hospitalId,
      hospitalName: hospitalName,
    );
  }

  /// Check whether a username is already taken (optionally scoped by hospital).
  Future<bool> isUsernameTaken(String username, {int? hospitalId}) async {
    return hmsDao.isUsernameTaken(username, hospitalId: hospitalId);
  }

  /// List all registered users from app_users plus any legacy/demo users.
  Future<List<UserAuthRecord>> getAllUsers() async {
    final users = <UserAuthRecord>[];
    final seenUsernames = <String>{};

    // 1. Read persisted users from app_users (includes seeded demo & provisioned users)
    try {
      final dbRows = await hmsDao.getAllUsers();
      for (final row in dbRows) {
        final uname = (row['username'] as String? ?? '').trim();
        if (uname.isEmpty) continue;
        seenUsernames.add(uname.toLowerCase());
        users.add(UserAuthRecord(
          id: (row['id'] as num?)?.toInt() ?? 0,
          uuid: row['uuid'] as String? ?? '',
          username: uname,
          fullName: (row['fullName'] ?? row['full_name'] ?? uname) as String,
          role: row['role'] as String? ?? 'Staff',
          email: row['email'] as String? ?? '',
          passwordHash:
              (row['passwordHash'] ?? row['password_hash'] ?? '') as String,
          hospitalId: (row['hospitalId'] ?? row['hospital_id']) as int?,
          hospitalName:
              (row['hospitalName'] ?? row['hospital_name']) as String?,
          isDeleted: (row['is_deleted'] as int? ?? 0) == 1,
        ));
      }
    } catch (_) {}

    // 2. Fallback demo users not yet in app_users
    for (final demo in _demoUsers.values) {
      if (seenUsernames.add(demo.username.toLowerCase())) {
        users.add(demo);
      }
    }

    // 3. Legacy custom registered users from settings table
    final customRows = await customSelect(
      "SELECT key, value FROM settings WHERE key LIKE 'custom_user_%'",
    ).get();

    for (final r in customRows) {
      final jsonStr = r.data['value'] as String?;
      if (jsonStr != null) {
        try {
          final map = jsonDecode(jsonStr) as Map<String, dynamic>;
          final username = map['username'] as String;
          if (seenUsernames.add(username.toLowerCase())) {
            users.add(UserAuthRecord(
              id: 100 + username.hashCode.abs() % 10000,
              uuid:
                  '00000000-0000-0000-0001-${username.hashCode.abs().toString().padLeft(12, '0')}',
              username: username,
              fullName: map['fullName'] as String? ?? username,
              role: map['role'] as String? ?? 'Staff',
              email: map['email'] as String? ?? '',
              passwordHash: map['passwordHash'] as String? ?? '',
              hospitalId: map['hospitalId'] as int?,
              hospitalName: map['hospitalName'] as String?,
              isDeleted: false,
            ));
          }
        } catch (_) {}
      }
    }
    return users;
  }

  /// Delete a user from the app_users table.
  Future<void> deleteCustomUser(String username) async {
    // Look up by username then delete
    final user = await hmsDao.getUserByUsernameAndHospital(username);
    if (user != null) {
      await hmsDao.deleteUser(user['id'] as int, username);
    }
  }

  /// Retrieve a user by username (checks database custom users first, then demo users).
  Future<UserAuthRecord?> getUserByUsername(String username) async {
    final lower = username.trim().toLowerCase();

    // 1. Check custom / regular users registered in database
    final customUserJson = await getSetting('custom_user_$lower');
    if (customUserJson != null) {
      try {
        final map = jsonDecode(customUserJson) as Map<String, dynamic>;
        return UserAuthRecord(
          id: 100 + (map['username'] as String).hashCode.abs() % 10000,
          uuid:
              '00000000-0000-0000-0001-${(map['username'] as String).hashCode.abs().toString().padLeft(12, '0')}',
          username: map['username'] as String,
          fullName: map['fullName'] as String,
          role: map['role'] as String,
          email: map['email'] as String,
          passwordHash: map['passwordHash'] as String,
          hospitalId: map['hospitalId'] as int?,
          hospitalName: map['hospitalName'] as String?,
          isDeleted: false,
        );
      } catch (_) {}
    }

    // 2. Check demo users
    if (_demoUsers.containsKey(lower)) {
      final user = _demoUsers[lower]!;
      // Allow overriding admin password if set in settings
      if (lower == 'admin') {
        final customHash = await getSetting('admin_password_hash');
        if (customHash != null) {
          return UserAuthRecord(
            id: user.id,
            uuid: user.uuid,
            username: user.username,
            fullName: user.fullName,
            role: user.role,
            email: user.email,
            passwordHash: customHash,
            isDeleted: false,
          );
        }
      }
      return user;
    }

    return null;
  }

  // Account locking is disabled per requirement
  Future<void> clearAccountLockout(int userId) async {}
  Future<void> lockAccount(int userId, String until) async {}
  Future<void> incrementFailedAttempts(int userId, int attempts) async {}

  Future<void> onLoginSuccess(int userId) async {
    try {
      await saveSetting('last_login', DateTime.now().toIso8601String());
    } catch (_) {}
  }

  // ── Permissions ───────────────────────────────────────────────────────────

  Future<List<RolePermissionRow>> getPermissionsForRole(String role) async {
    final lower = role.trim().toLowerCase();
    final list = <RolePermissionRow>[];

    void grant(String module, List<String> actions) {
      for (final a in actions) {
        list.add(RolePermissionRow(module, a));
      }
    }

    const allActions = [
      'view',
      'create',
      'edit',
      'delete',
      'print',
      'export',
      'approve'
    ];
    const standardActions = ['view', 'create', 'edit', 'print'];
    const readOnlyActions = ['view', 'print'];

    if (lower.contains('super')) {
      const allModules = [
        'dashboard',
        'patients',
        'appointments',
        'opd',
        'ipd',
        'beds',
        'staff',
        'lab',
        'pharmacy',
        'billing',
        'reports',
        'settings',
        'audit',
        'prescriptions',
        'emr',
        'hospitals',
      ];
      for (final m in allModules) {
        grant(m, allActions);
      }
    } else if (lower.contains('admin')) {
      const allModules = [
        'dashboard',
        'patients',
        'appointments',
        'opd',
        'ipd',
        'beds',
        'staff',
        'lab',
        'pharmacy',
        'billing',
        'reports',
        'settings',
        'audit',
        'prescriptions',
        'emr',
      ];
      for (final m in allModules) {
        grant(m, allActions);
      }
    } else if (lower.contains('doctor')) {
      grant('dashboard', readOnlyActions);
      grant('patients', standardActions);
      grant('appointments', standardActions);
      grant('opd', standardActions);
      grant('ipd', standardActions);
      grant('beds', standardActions);
      grant('prescriptions', standardActions);
      grant('emr', standardActions);
      grant('lab', readOnlyActions);
      grant('pharmacy', readOnlyActions);
    } else if (lower.contains('nurse')) {
      grant('dashboard', readOnlyActions);
      grant('patients', readOnlyActions);
      grant('appointments', standardActions);
      grant('opd', standardActions);
      grant('ipd', standardActions);
      grant('beds', standardActions);
      grant('prescriptions', readOnlyActions);
      grant('pharmacy', readOnlyActions);
    } else if (lower.contains('reception')) {
      grant('dashboard', readOnlyActions);
      grant('patients', standardActions);
      grant('appointments', allActions);
      grant('opd', readOnlyActions);
      grant('beds', readOnlyActions);
      grant('billing', standardActions);
    } else if (lower.contains('pharm')) {
      grant('dashboard', readOnlyActions);
      grant('pharmacy', allActions);
      grant('prescriptions', standardActions);
      grant('patients', readOnlyActions);
      grant('billing', standardActions);
    } else if (lower.contains('lab')) {
      grant('dashboard', readOnlyActions);
      grant('lab', allActions);
      grant('patients', readOnlyActions);
    } else if (lower.contains('account') || lower.contains('billing')) {
      grant('dashboard', readOnlyActions);
      grant('billing', allActions);
      grant('reports', allActions);
      grant('patients', readOnlyActions);
    } else {
      // Default Staff
      grant('dashboard', readOnlyActions);
      grant('appointments', readOnlyActions);
      grant('beds', readOnlyActions);
      grant('patients', readOnlyActions);
    }

    return list;
  }
}

class RolePermissionRow {
  const RolePermissionRow(this.module, this.action);
  final String module;
  final String action;
}

/// Riverpod provider for AppDatabase singleton
final appDatabaseProvider =
    Provider<AppDatabase>((ref) => AppDatabase.instance);

/// Riverpod provider for all user accounts (Super Admin & Admin management)
/// Riverpod provider for all user accounts (Super Admin & Admin management)
final allUsersProvider = FutureProvider<List<UserAuthRecord>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return db.getAllUsers();
});
