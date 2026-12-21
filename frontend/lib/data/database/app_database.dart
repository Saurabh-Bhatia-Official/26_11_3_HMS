import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';

import 'package:hospital_management/data/database/daos/hms_dao.dart';
import 'package:hospital_management/data/database/daos/patient_sync_dao.dart';
import 'package:hospital_management/data/database/daos/patients_dao.dart';
import 'package:hospital_management/data/database/daos/settings_dao.dart';
import 'package:hospital_management/data/database/database_migration_v5.dart';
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

  /// Populated when a database upgrades through v4 -> v5 for diagnostics and
  /// automated migration verification tests.
  V5MigrationReport? lastV5MigrationReport;

  /// Optional reactive hook bound by the provider layer to expose the active
  /// canonical hospital ownership key (`local_id:...`, `online_id:...`, or
  /// `uuid:...`) to DAOs when an explicit `hospitalKey` argument is omitted.
  String? Function()? activeHospitalKeyResolver;

  String? get activeHospitalKey => activeHospitalKeyResolver?.call();

  int? _activeLocalHospitalId() {
    final key = activeHospitalKey;
    if (key != null && key.startsWith('local_id:')) {
      return int.tryParse(key.substring('local_id:'.length));
    }
    return null;
  }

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
          await _createPatientSyncTables();
          await DatabaseMigrationV5.createV5Indexes(this);
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await _createPatientSyncTables();
          }

          if (from < 3) {
            // Add the nullable hospital ownership column without deleting
            // or rewriting existing patient records.
            final cols =
                await customSelect('PRAGMA table_info(patients)').get();
            if (!cols.any((column) => column.data['name'] == 'hospital_id')) {
              await customStatement(
                'ALTER TABLE patients ADD COLUMN hospital_id INTEGER',
              );
            }
          }

          if (from < 4) {
            // ipd_admissions is created by HmsDao rather than Drift's table
            // generator. Upgrade it only when it already exists; HmsDao adds
            // the column during startup for fresh databases.
            final tables = await customSelect(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'ipd_admissions'",
            ).get();
            if (tables.isNotEmpty) {
              final columns = await customSelect(
                'PRAGMA table_info(ipd_admissions)',
              ).get();
              if (!columns.any(
                (column) => column.data['name'] == 'discharge_info_json',
              )) {
                await customStatement(
                  'ALTER TABLE ipd_admissions ADD COLUMN discharge_info_json TEXT',
                );
              }
            }
          }

          if (from < 5) {
            lastV5MigrationReport = await DatabaseMigrationV5.upgrade(
              this,
              fromVersion: from,
            );
          }

          if (from < 6) {
            // Normalize legacy appointment labels to the six supported states.
            await customStatement(
              "UPDATE appointments SET status = 'In Consultation' "
              "WHERE LOWER(REPLACE(status, '_', ' ')) IN ('in progress', 'in consultation')",
            );
            await customStatement(
              "UPDATE appointments SET status = 'Cancelled' "
              "WHERE LOWER(REPLACE(status, '_', ' ')) IN ('no show', 'no-show')",
            );
          }
        },
      );

  Future<void> _createPatientSyncTables() async {
    await customStatement('''
              CREATE TABLE IF NOT EXISTS patient_sync_states (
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
    await customStatement('''
              CREATE TABLE IF NOT EXISTS patient_sync_outbox (
                operation_id TEXT NOT NULL PRIMARY KEY,
                hospital_key TEXT,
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
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_patient_sync_states_hospital_uuid '
      'ON patient_sync_states(hospital_key, patient_uuid) '
      'WHERE hospital_key IS NOT NULL',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_patient_sync_states_uuid '
      'ON patient_sync_states(patient_uuid)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS patient_sync_outbox_hospital_order_idx '
      'ON patient_sync_outbox(hospital_key, state, created_at, operation_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS patient_sync_outbox_hospital_patient_idx '
      'ON patient_sync_outbox(hospital_key, patient_uuid, state)',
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

  Future<String?> getSetting(String key, {String? hospitalKey}) async {
    final row = await settingsDao.getSetting(key, hospitalKey: hospitalKey);
    return row?.value;
  }

  Future<void> saveSetting(String key, String value, {String? hospitalKey}) =>
      settingsDao.upsertSetting(key, value, hospitalKey: hospitalKey);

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

  /// List registered users from `app_users` plus legacy/demo users, optionally
  /// scoped to [hospitalId].
  Future<List<UserAuthRecord>> getAllUsers({int? hospitalId}) async {
    final effectiveHospitalId = hospitalId ?? _activeLocalHospitalId();
    final users = <UserAuthRecord>[];
    final seenUsernames = <String>{};

    // 1. Read persisted users from app_users (includes seeded demo & provisioned users)
    try {
      final dbRows = await hmsDao.getAllUsers(hospitalId: effectiveHospitalId);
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

    // 2. Fallback demo users not yet in app_users (demo hospital is id 1;
    // global Super Admin has hospitalId == null).
    for (final demo in _demoUsers.values) {
      final demoHospId = demo.id == 0 ? null : (demo.hospitalId ?? 1);
      final matchesHospital = effectiveHospitalId == null ||
          demoHospId == effectiveHospitalId ||
          (demoHospId == null && demo.role.toLowerCase().contains('super'));
      if (!matchesHospital) continue;
      if (seenUsernames.add(demo.username.toLowerCase())) {
        users.add(demo);
      }
    }

    // 3. Legacy custom registered users from global settings entries
    final customRows = await customSelect(
      "SELECT key, value FROM settings WHERE key LIKE 'custom_user_%' AND (hospital_key = '' OR hospital_key IS NULL)",
    ).get();

    for (final r in customRows) {
      final jsonStr = r.data['value'] as String?;
      if (jsonStr != null) {
        try {
          final map = jsonDecode(jsonStr) as Map<String, dynamic>;
          final username = map['username'] as String;
          final rowHospitalId = map['hospitalId'] as int?;
          if (effectiveHospitalId != null &&
              rowHospitalId != effectiveHospitalId) {
            continue;
          }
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
              hospitalId: rowHospitalId,
              hospitalName: map['hospitalName'] as String?,
              isDeleted: false,
            ));
          }
        } catch (_) {}
      }
    }
    return users;
  }

  /// Delete a user from the `app_users` table scoped by [hospitalId] (or
  /// resolved active local hospital) so identically named users in another
  /// hospital cannot be deleted cross-tenant.
  Future<void> deleteCustomUser(String username, {int? hospitalId}) async {
    final effectiveHospitalId = hospitalId ?? _activeLocalHospitalId();
    if (effectiveHospitalId != null) {
      final user = await hmsDao.getUserByUsernameAndHospital(
        username,
        hospitalId: effectiveHospitalId,
      );
      if (user != null) {
        final targetHospId =
            (user['hospitalId'] ?? user['hospital_id']) as int?;
        if (targetHospId == effectiveHospitalId) {
          await hmsDao.deleteUser(
            user['id'] as int,
            username,
            hospitalId: effectiveHospitalId,
          );
        }
      }
      return;
    }

    // Without an explicit hospital scope, allow deletion only when the
    // username uniquely identifies a single active user across hospitals.
    final matches = await customSelect(
      'SELECT id, hospital_id FROM app_users '
      'WHERE LOWER(TRIM(username)) = LOWER(TRIM(?)) AND is_deleted = 0',
      variables: [Variable<String>(username)],
    ).get();
    if (matches.length > 1) {
      throw const TenantContextException(
        'Cannot delete user without hospital scope when username exists in multiple hospitals.',
      );
    }
    if (matches.length == 1) {
      final id = (matches.single.data['id'] as num).toInt();
      final rowHospId = (matches.single.data['hospital_id'] as num?)?.toInt();
      await hmsDao.deleteUser(id, username, hospitalId: rowHospId);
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

/// Riverpod provider for hospital-scoped user accounts (Super Admin & Admin
/// account management). Never exposes another hospital's local users when
/// unauthenticated or signed in to an online hospital.
final allUsersProvider = FutureProvider<List<UserAuthRecord>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  final tenant = ref.watch(activeTenantContextProvider);
  final session = ref.watch(sessionProvider);
  if (tenant == null || !TenantScope.isScopedHospitalKey(tenant.hospitalKey)) {
    return const <UserAuthRecord>[];
  }
  final localHospitalId = tenant.localHospitalId;
  if (localHospitalId == null) {
    return const <UserAuthRecord>[];
  }

  final guard = TenantLiveGuard(ref, tenant.hospitalKey);
  final users = await db.getAllUsers(hospitalId: localHospitalId);
  guard.assertStillActive('Discarded stale user list after hospital switch.');
  final isSuper = session.user?.role.toLowerCase().contains('super') ?? false;
  if (isSuper) return users;
  return users.where((u) => u.hospitalId == localHospitalId).toList();
});
