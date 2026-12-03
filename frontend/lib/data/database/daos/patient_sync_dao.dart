import 'package:drift/drift.dart';
import 'package:hospital_management/data/database/app_database.dart';

class PatientSyncDao extends DatabaseAccessor<AppDatabase> {
  PatientSyncDao(super.db);

  Future<bool> hasDuplicateLocalUuid(
    String uuid, {
    required int hospitalId,
  }) async {
    final rows = await customSelect(
      'SELECT COUNT(*) AS row_count FROM patients '
      'WHERE uuid = ? AND hospital_id = ?',
      variables: [
        Variable<String>(uuid),
        Variable<int>(hospitalId),
      ],
    ).get();

    return rows.single.read<int>('row_count') > 1;
  }

  Future<void> enqueue({
    required String operationId,
    required String patientUuid,
    required int hospitalId,
    required String operation,
    required String payload,
    int? baseVersion,
    required String createdAt,
  }) async {
    await transaction(() async {
      await customStatement(
        'INSERT INTO patient_sync_outbox '
        '(operation_id, patient_uuid, hospital_id, operation, payload, '
        'base_version, created_at, attempt_count, state) '
        "VALUES (?, ?, ?, ?, ?, ?, ?, 0, 'PENDING')",
        [
          operationId,
          patientUuid,
          hospitalId,
          operation,
          payload,
          baseVersion,
          createdAt,
        ],
      );

      await customStatement(
        'INSERT INTO patient_sync_states '
        '(patient_uuid, hospital_id, sync_state, updated_at) '
        "VALUES (?, ?, 'PENDING', ?) "
        'ON CONFLICT(patient_uuid) DO UPDATE SET '
        "sync_state = 'PENDING', last_error_code = NULL, "
        'updated_at = excluded.updated_at '
        'WHERE patient_sync_states.hospital_id = excluded.hospital_id',
        [patientUuid, hospitalId, createdAt],
      );
    });
  }

  Future<List<PatientSyncOutboxEntry>> pending({
    required int hospitalId,
  }) async {
    final rows = await customSelect(
      "SELECT * FROM patient_sync_outbox "
      "WHERE state = 'PENDING' AND hospital_id = ? "
      'ORDER BY created_at, operation_id',
      variables: [Variable<int>(hospitalId)],
    ).get();

    return rows
        .map(
          (row) => PatientSyncOutboxEntry(
            operationId: row.read<String>('operation_id'),
            patientUuid: row.read<String>('patient_uuid'),
            hospitalId: row.read<int>('hospital_id'),
            operation: row.read<String>('operation'),
            payload: row.read<String>('payload'),
            baseVersion: row.read<int?>('base_version'),
          ),
        )
        .toList();
  }

  Future<void> requeueAuthorizationBlocked({
    required int hospitalId,
  }) =>
      customStatement(
        "UPDATE patient_sync_outbox "
        "SET state = 'PENDING', last_error_code = NULL "
        "WHERE state = 'BLOCKED_AUTH' AND hospital_id = ?",
        [hospitalId],
      );

  Future<int?> serverVersion(
    String uuid, {
    required int hospitalId,
  }) async {
    final row = await customSelect(
      'SELECT server_version FROM patient_sync_states '
      'WHERE patient_uuid = ? AND hospital_id = ?',
      variables: [
        Variable<String>(uuid),
        Variable<int>(hospitalId),
      ],
    ).getSingleOrNull();

    return row?.read<int?>('server_version');
  }

  Future<String?> canonicalUhid(
    String uuid, {
    required int hospitalId,
  }) async {
    final row = await customSelect(
      'SELECT canonical_uhid FROM patient_sync_states '
      'WHERE patient_uuid = ? AND hospital_id = ?',
      variables: [
        Variable<String>(uuid),
        Variable<int>(hospitalId),
      ],
    ).getSingleOrNull();

    return row?.read<String?>('canonical_uhid');
  }

  Future<String?> syncState(
    String uuid, {
    required int hospitalId,
  }) async {
    final row = await customSelect(
      'SELECT sync_state FROM patient_sync_states '
      'WHERE patient_uuid = ? AND hospital_id = ?',
      variables: [
        Variable<String>(uuid),
        Variable<int>(hospitalId),
      ],
    ).getSingleOrNull();

    return row?.read<String?>('sync_state');
  }

  Future<void> acknowledge({
    required String operationId,
    required String patientUuid,
    required int hospitalId,
    required int serverPatientId,
    required String canonicalUhid,
    required int serverVersion,
    required String serverStatus,
    required String updatedAt,
  }) async {
    await transaction(() async {
      await customStatement(
        'DELETE FROM patient_sync_outbox '
        'WHERE operation_id = ? AND hospital_id = ?',
        [operationId, hospitalId],
      );

      await customStatement(
        'INSERT INTO patient_sync_states '
        '(patient_uuid, hospital_id, server_patient_id, canonical_uhid, '
        'server_version, server_status, sync_state, last_error_code, updated_at) '
        "VALUES (?, ?, ?, ?, ?, ?, 'SYNCED', NULL, ?) "
        'ON CONFLICT(patient_uuid) DO UPDATE SET '
        'server_patient_id = excluded.server_patient_id, '
        'canonical_uhid = excluded.canonical_uhid, '
        'server_version = excluded.server_version, '
        'server_status = excluded.server_status, '
        "sync_state = 'SYNCED', last_error_code = NULL, "
        'updated_at = excluded.updated_at '
        'WHERE patient_sync_states.hospital_id = excluded.hospital_id',
        [
          patientUuid,
          hospitalId,
          serverPatientId,
          canonicalUhid,
          serverVersion,
          serverStatus,
          updatedAt,
        ],
      );
    });
  }

  Future<void> markFailure({
    required PatientSyncOutboxEntry entry,
    required String state,
    required String errorCode,
    required String updatedAt,
  }) async {
    await transaction(() async {
      await customStatement(
        'UPDATE patient_sync_outbox '
        'SET state = ?, last_error_code = ?, '
        'attempt_count = attempt_count + 1 '
        'WHERE operation_id = ? AND hospital_id = ?',
        [
          state,
          errorCode,
          entry.operationId,
          entry.hospitalId,
        ],
      );

      await customStatement(
        'INSERT INTO patient_sync_states '
        '(patient_uuid, hospital_id, sync_state, last_error_code, updated_at) '
        'VALUES (?, ?, ?, ?, ?) '
        'ON CONFLICT(patient_uuid) DO UPDATE SET '
        'sync_state = excluded.sync_state, '
        'last_error_code = excluded.last_error_code, '
        'updated_at = excluded.updated_at '
        'WHERE patient_sync_states.hospital_id = excluded.hospital_id',
        [
          entry.patientUuid,
          entry.hospitalId,
          state,
          errorCode,
          updatedAt,
        ],
      );
    });
  }

  Future<int> countOutbox({
    required int hospitalId,
  }) async {
    final row = await customSelect(
      'SELECT COUNT(*) AS row_count FROM patient_sync_outbox '
      'WHERE hospital_id = ?',
      variables: [Variable<int>(hospitalId)],
    ).getSingle();

    return row.read<int>('row_count');
  }

  Future<void> acknowledgeArchive({
    required String operationId,
    required String patientUuid,
    required int hospitalId,
  }) async {
    await transaction(() async {
      await customStatement(
        'DELETE FROM patient_sync_outbox '
        'WHERE operation_id = ? AND hospital_id = ?',
        [operationId, hospitalId],
      );

      await customStatement(
        "UPDATE patient_sync_states "
        "SET sync_state = 'SYNCED', last_error_code = NULL, updated_at = ? "
        'WHERE patient_uuid = ? AND hospital_id = ?',
        [
          DateTime.now().toIso8601String(),
          patientUuid,
          hospitalId,
        ],
      );
    });
  }

  Future<void> applyRemoteSnapshot(
    Map<String, dynamic> patient, {
    required int hospitalId,
  }) async {
    final uuid = patient['uuid'] as String;

    await transaction(() async {
      // Check UUID ownership globally, not just within the active hospital.
      final allUuidRows = await customSelect(
        'SELECT id, hospital_id FROM patients WHERE uuid = ?',
        variables: [Variable<String>(uuid)],
      ).get();

      final belongsToAnotherHospital = allUuidRows.any(
        (row) {
          final ownerHospitalId = row.read<int?>('hospital_id');
          return ownerHospitalId == null || ownerHospitalId != hospitalId;
        },
      );

      if (belongsToAnotherHospital) {
        throw StateError(
          'Patient UUID conflict: UUID is already present '
          'outside hospital $hospitalId.',
        );
      }

      // The sync-state table also has a globally unique patient_uuid.
      // Never allow one hospital to overwrite another hospital's state.
      final stateOwner = await customSelect(
        'SELECT hospital_id FROM patient_sync_states '
        'WHERE patient_uuid = ?',
        variables: [Variable<String>(uuid)],
      ).getSingleOrNull();

      if (stateOwner != null &&
          stateOwner.read<int>('hospital_id') != hospitalId) {
        throw StateError(
          'Patient sync-state conflict: UUID belongs to another hospital.',
        );
      }

      final existingRows = allUuidRows
          .where(
            (row) => row.read<int?>('hospital_id') == hospitalId,
          )
          .toList();

      // Preserve legacy duplicate records and flag the conflict.
      if (existingRows.length > 1) {
        await _upsertState(
          uuid,
          hospitalId,
          'CONFLICT',
          'DUPLICATE_LOCAL_UUID',
          patient,
        );
        return;
      }

      // Do not overwrite local changes waiting to be synchronized.
      final pendingRows = await customSelect(
        "SELECT COUNT(*) AS row_count FROM patient_sync_outbox "
        "WHERE patient_uuid = ? AND hospital_id = ? "
        "AND state <> 'ACKNOWLEDGED'",
        variables: [
          Variable<String>(uuid),
          Variable<int>(hospitalId),
        ],
      ).getSingle();

      if (pendingRows.read<int>('row_count') > 0) return;

      final now = DateTime.now().toIso8601String();
      final serverPatientId = (patient['id'] as num).toInt();
      final canonicalUhid = patient['uhid'] as String;
      final localAlias = 'LOCAL-${uuid.replaceAll('-', '').substring(0, 20)}';
      final createdAt = (patient['createdAt'] as String?) ?? now;
      final updatedAt = (patient['updatedAt'] as String?) ?? now;

      if (existingRows.isEmpty) {
        await customStatement(
          'INSERT INTO patients '
          '(uuid, hospital_id, uhid, name, gender, dob, age_years, phone, '
          'alt_phone, email, address, city, state, pincode, blood_group, '
          'emergency_contact_name, emergency_contact_phone, is_vip, notes, '
          'created_at, updated_at, is_deleted) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)',
          [
            uuid,
            hospitalId,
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
            updatedAt,
          ],
        );
      } else {
        await customStatement(
          'UPDATE patients SET name = ?, gender = ?, dob = ?, '
          'age_years = ?, phone = ?, alt_phone = ?, email = ?, '
          'address = ?, city = ?, state = ?, pincode = ?, '
          'blood_group = ?, emergency_contact_name = ?, '
          'emergency_contact_phone = ?, is_vip = ?, notes = ?, '
          'updated_at = ? '
          'WHERE id = ? AND hospital_id = ?',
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
            hospitalId,
          ],
        );
      }

      // Patient changes and sync-state changes commit together.
      await customStatement(
        'INSERT INTO patient_sync_states '
        '(patient_uuid, hospital_id, server_patient_id, canonical_uhid, '
        'server_version, server_status, sync_state, last_error_code, updated_at) '
        "VALUES (?, ?, ?, ?, ?, ?, 'SYNCED', NULL, ?) "
        'ON CONFLICT(patient_uuid) DO UPDATE SET '
        'server_patient_id = excluded.server_patient_id, '
        'canonical_uhid = excluded.canonical_uhid, '
        'server_version = excluded.server_version, '
        'server_status = excluded.server_status, '
        "sync_state = 'SYNCED', last_error_code = NULL, "
        'updated_at = excluded.updated_at '
        'WHERE patient_sync_states.hospital_id = excluded.hospital_id',
        [
          uuid,
          hospitalId,
          serverPatientId,
          canonicalUhid,
          (patient['version'] as num).toInt(),
          patient['status'] ?? 'ACTIVE',
          now,
        ],
      );
    });
  }

  Future<void> _upsertState(
    String uuid,
    int hospitalId,
    String state,
    String error,
    Map<String, dynamic> patient,
  ) =>
      customStatement(
        'INSERT INTO patient_sync_states '
        '(patient_uuid, hospital_id, server_patient_id, canonical_uhid, '
        'server_version, server_status, sync_state, last_error_code, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(patient_uuid) DO UPDATE SET '
        'sync_state = excluded.sync_state, '
        'last_error_code = excluded.last_error_code, '
        'updated_at = excluded.updated_at '
        'WHERE patient_sync_states.hospital_id = excluded.hospital_id',
        [
          uuid,
          hospitalId,
          patient['id'],
          patient['uhid'],
          patient['version'],
          patient['status'],
          state,
          error,
          DateTime.now().toIso8601String(),
        ],
      );
}

class PatientSyncOutboxEntry {
  const PatientSyncOutboxEntry({
    required this.operationId,
    required this.patientUuid,
    required this.hospitalId,
    required this.operation,
    required this.payload,
    required this.baseVersion,
  });

  final String operationId;
  final String patientUuid;
  final int hospitalId;
  final String operation;
  final String payload;
  final int? baseVersion;
}
