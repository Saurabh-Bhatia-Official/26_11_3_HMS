import 'package:drift/drift.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';

class PatientSyncDao extends DatabaseAccessor<AppDatabase> {
  PatientSyncDao(super.db);

  String _requireHospitalKey([String? explicitKey]) =>
      TenantScope.requireScopedHospitalKey(
        explicitKey ?? db.activeHospitalKey,
      );

  Future<bool> hasDuplicateLocalUuid(
    String uuid, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await customSelect(
      'SELECT COUNT(*) AS row_count FROM patients WHERE uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).get();
    return rows.single.read<int>('row_count') > 1;
  }

  Future<void> enqueue({
    required String operationId,
    required String patientUuid,
    required String operation,
    required String payload,
    int? baseVersion,
    required String createdAt,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await customStatement(
      'INSERT INTO patient_sync_outbox '
      '(operation_id, hospital_key, patient_uuid, operation, payload, base_version, created_at, attempt_count, state) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, 0, \'PENDING\')',
      [
        operationId,
        key,
        patientUuid,
        operation,
        payload,
        baseVersion,
        createdAt,
      ],
    );
    await customStatement(
      'INSERT INTO patient_sync_states (hospital_key, patient_uuid, sync_state, updated_at) '
      'VALUES (?, ?, \'PENDING\', ?) '
      'ON CONFLICT(hospital_key, patient_uuid) WHERE hospital_key IS NOT NULL DO UPDATE SET '
      'sync_state = \'PENDING\', last_error_code = NULL, updated_at = excluded.updated_at',
      [key, patientUuid, createdAt],
    );
  }

  Future<List<PatientSyncOutboxEntry>> pending({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final rows = await customSelect(
      "SELECT * FROM patient_sync_outbox "
      "WHERE state = 'PENDING' AND hospital_key = ? "
      "AND hospital_key IS NOT NULL AND hospital_key != '' "
      'ORDER BY created_at, operation_id',
      variables: [Variable<String>(key)],
    ).get();
    return rows
        .map((row) => PatientSyncOutboxEntry(
              operationId: row.read<String>('operation_id'),
              patientUuid: row.read<String>('patient_uuid'),
              operation: row.read<String>('operation'),
              payload: row.read<String>('payload'),
              baseVersion: row.read<int?>('base_version'),
            ))
        .toList();
  }

  Future<void> requeueAuthorizationBlocked({String? hospitalKey}) {
    final key = _requireHospitalKey(hospitalKey);
    return customStatement(
      "UPDATE patient_sync_outbox "
      "SET state = 'PENDING', last_error_code = NULL "
      "WHERE state = 'BLOCKED_AUTH' AND hospital_key = ? "
      "AND hospital_key IS NOT NULL AND hospital_key != ''",
      [key],
    );
  }

  /// Returns the backend patient ID acknowledged for this local patient UUID.
  /// Billing APIs require the server ID; a local SQLite row ID is not interchangeable.
  Future<int?> serverPatientId(String uuid, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      'SELECT server_patient_id FROM patient_sync_states '
      'WHERE patient_uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).getSingleOrNull();
    return row?.read<int?>('server_patient_id');
  }

  Future<int?> serverVersion(String uuid, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      'SELECT server_version FROM patient_sync_states WHERE patient_uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).getSingleOrNull();
    return row?.read<int?>('server_version');
  }

  Future<String?> canonicalUhid(String uuid, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      'SELECT canonical_uhid FROM patient_sync_states WHERE patient_uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).getSingleOrNull();
    return row?.read<String?>('canonical_uhid');
  }

  Future<String?> syncState(String uuid, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      'SELECT sync_state FROM patient_sync_states WHERE patient_uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).getSingleOrNull();
    return row?.read<String?>('sync_state');
  }

  Future<void> acknowledge({
    required String operationId,
    required String patientUuid,
    required int serverPatientId,
    required String canonicalUhid,
    required int serverVersion,
    required String serverStatus,
    required String updatedAt,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await transaction(() async {
      await customStatement(
        'DELETE FROM patient_sync_outbox WHERE operation_id = ? AND hospital_key = ?',
        [operationId, key],
      );
      await customStatement(
        'INSERT INTO patient_sync_states '
        '(hospital_key, patient_uuid, server_patient_id, canonical_uhid, server_version, server_status, sync_state, last_error_code, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, \'SYNCED\', NULL, ?) '
        'ON CONFLICT(hospital_key, patient_uuid) WHERE hospital_key IS NOT NULL DO UPDATE SET '
        'server_patient_id = excluded.server_patient_id, '
        'canonical_uhid = excluded.canonical_uhid, '
        'server_version = excluded.server_version, '
        'server_status = excluded.server_status, sync_state = \'SYNCED\', '
        'last_error_code = NULL, updated_at = excluded.updated_at',
        [
          key,
          patientUuid,
          serverPatientId,
          canonicalUhid,
          serverVersion,
          serverStatus,
          updatedAt
        ],
      );
    });
  }

  Future<void> markFailure({
    required PatientSyncOutboxEntry entry,
    required String state,
    required String errorCode,
    required String updatedAt,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await transaction(() async {
      await customStatement(
        'UPDATE patient_sync_outbox SET state = ?, last_error_code = ?, attempt_count = attempt_count + 1 '
        'WHERE operation_id = ? AND hospital_key = ?',
        [state, errorCode, entry.operationId, key],
      );
      await customStatement(
        'INSERT INTO patient_sync_states '
        '(hospital_key, patient_uuid, sync_state, last_error_code, updated_at) VALUES (?, ?, ?, ?, ?) '
        'ON CONFLICT(hospital_key, patient_uuid) WHERE hospital_key IS NOT NULL DO UPDATE SET '
        'sync_state = excluded.sync_state, '
        'last_error_code = excluded.last_error_code, updated_at = excluded.updated_at',
        [key, entry.patientUuid, state, errorCode, updatedAt],
      );
    });
  }

  Future<int> countOutbox({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      "SELECT COUNT(*) AS row_count FROM patient_sync_outbox "
      "WHERE hospital_key = ? AND state != 'QUARANTINED'",
      variables: [Variable<String>(key)],
    ).getSingle();
    return row.read<int>('row_count');
  }

  /// Number of patient mutations waiting to be sent for this hospital.
  Future<int> countPendingOutbox({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      "SELECT COUNT(*) AS row_count FROM patient_sync_outbox "
      "WHERE hospital_key = ? AND state = 'PENDING'",
      variables: [Variable<String>(key)],
    ).getSingle();
    return row.read<int>('row_count');
  }

  /// Counts every retained non-pending operation as an issue. This includes
  /// authorization blocks, conflicts, and quarantined rows, so the UI cannot
  /// report a clean sync while an operation still needs attention.
  Future<int> countFailedOutbox({String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    final row = await customSelect(
      "SELECT COUNT(*) AS row_count FROM patient_sync_outbox "
      "WHERE hospital_key = ? AND state <> 'PENDING'",
      variables: [Variable<String>(key)],
    ).getSingle();
    return row.read<int>('row_count');
  }

  Future<void> acknowledgeArchive(
    String operationId,
    String patientUuid, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    await transaction(() async {
      await customStatement(
        'DELETE FROM patient_sync_outbox WHERE operation_id = ? AND hospital_key = ?',
        [operationId, key],
      );
      await customStatement(
        "UPDATE patient_sync_states SET sync_state = 'SYNCED', last_error_code = NULL, updated_at = ? "
        'WHERE patient_uuid = ? AND hospital_key = ?',
        [DateTime.now().toIso8601String(), patientUuid, key],
      );
    });
  }

  Future<void> applyRemoteSnapshot(
    Map<String, dynamic> patient, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (!TenantScope.snapshotMatchesHospitalKey(patient, key)) {
      throw const TenantContextException(
        'Rejected remote patient snapshot belonging to a different hospital.',
      );
    }

    final uuid = patient['uuid'] as String;
    final existingRows = await customSelect(
      'SELECT id FROM patients WHERE uuid = ? AND hospital_key = ?',
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).get();
    if (existingRows.length > 1) {
      await _upsertState(
        uuid,
        'CONFLICT',
        'DUPLICATE_LOCAL_UUID',
        patient,
        hospitalKey: key,
      );
      return;
    }
    final pendingRows = await customSelect(
      "SELECT COUNT(*) AS row_count FROM patient_sync_outbox "
      "WHERE patient_uuid = ? AND hospital_key = ? AND state <> 'ACKNOWLEDGED'",
      variables: [Variable<String>(uuid), Variable<String>(key)],
    ).getSingle();
    if (pendingRows.read<int>('row_count') > 0) return;

    final now = DateTime.now().toIso8601String();
    final id = (patient['id'] as num).toInt();
    final canonicalUhid = patient['uhid'] as String;
    final localAlias = 'LOCAL-${uuid.replaceAll('-', '').substring(0, 20)}';
    final createdAt = (patient['createdAt'] as String?) ?? now;
    final updatedAt = (patient['updatedAt'] as String?) ?? now;
    await transaction(() async {
      if (existingRows.isEmpty) {
        await customStatement(
          'INSERT INTO patients '
          '(hospital_key, uuid, uhid, name, gender, dob, age_years, phone, alt_phone, email, address, city, state, pincode, '
          'blood_group, emergency_contact_name, emergency_contact_phone, is_vip, notes, created_at, updated_at, is_deleted) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)',
          [
            key,
            uuid,
            localAlias,
            patient['name'],
            patient['gender'],
            patient['dateOfBirth'],
            patient['ageYears'],
            patient['phone'],
            patient['alternatePhone'],
            patient['email'],
            patient['address'],
            patient['city'],
            patient['state'],
            patient['pincode'],
            patient['bloodGroup'],
            patient['emergencyContactName'],
            patient['emergencyContactPhone'],
            patient['isVip'] == true ? 1 : 0,
            patient['notes'],
            createdAt,
            updatedAt
          ],
        );
      } else {
        await customStatement(
          'UPDATE patients SET name = ?, gender = ?, dob = ?, age_years = ?, phone = ?, alt_phone = ?, email = ?, '
          'address = ?, city = ?, state = ?, pincode = ?, blood_group = ?, emergency_contact_name = ?, '
          'emergency_contact_phone = ?, is_vip = ?, notes = ?, updated_at = ? '
          'WHERE id = ? AND hospital_key = ?',
          [
            patient['name'],
            patient['gender'],
            patient['dateOfBirth'],
            patient['ageYears'],
            patient['phone'],
            patient['alternatePhone'],
            patient['email'],
            patient['address'],
            patient['city'],
            patient['state'],
            patient['pincode'],
            patient['bloodGroup'],
            patient['emergencyContactName'],
            patient['emergencyContactPhone'],
            patient['isVip'] == true ? 1 : 0,
            patient['notes'],
            updatedAt,
            existingRows.single.read<int>('id'),
            key,
          ],
        );
      }
      await customStatement(
        'INSERT INTO patient_sync_states '
        '(hospital_key, patient_uuid, server_patient_id, canonical_uhid, server_version, server_status, sync_state, last_error_code, updated_at) '
        "VALUES (?, ?, ?, ?, ?, ?, 'SYNCED', NULL, ?) ON CONFLICT(hospital_key, patient_uuid) WHERE hospital_key IS NOT NULL DO UPDATE SET "
        'server_patient_id = excluded.server_patient_id, canonical_uhid = excluded.canonical_uhid, '
        'server_version = excluded.server_version, server_status = excluded.server_status, '
        "sync_state = 'SYNCED', last_error_code = NULL, updated_at = excluded.updated_at",
        [
          key,
          uuid,
          id,
          canonicalUhid,
          (patient['version'] as num).toInt(),
          patient['status'] ?? 'ACTIVE',
          now
        ],
      );
    });
  }

  Future<void> _upsertState(
    String uuid,
    String state,
    String error,
    Map<String, dynamic> patient, {
    required String hospitalKey,
  }) =>
      customStatement(
        'INSERT INTO patient_sync_states '
        '(hospital_key, patient_uuid, server_patient_id, canonical_uhid, server_version, server_status, sync_state, last_error_code, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(hospital_key, patient_uuid) WHERE hospital_key IS NOT NULL DO UPDATE SET '
        'sync_state = excluded.sync_state, last_error_code = excluded.last_error_code, updated_at = excluded.updated_at',
        [
          hospitalKey,
          uuid,
          patient['id'],
          patient['uhid'],
          patient['version'],
          patient['status'],
          state,
          error,
          DateTime.now().toIso8601String()
        ],
      );
}

class PatientSyncOutboxEntry {
  const PatientSyncOutboxEntry({
    required this.operationId,
    required this.patientUuid,
    required this.operation,
    required this.payload,
    required this.baseVersion,
  });

  final String operationId;
  final String patientUuid;
  final String operation;
  final String payload;
  final int? baseVersion;
}
