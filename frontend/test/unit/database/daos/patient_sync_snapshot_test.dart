import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';

void main() {
  late AppDatabase database;

  const hospitalA = 100;
  const hospitalB = 200;
  const snapshotUuid = 'd9428888-122b-4f79-b4c8-639e5d8110a1';
  const timestamp = '2026-12-03T00:00:00.000Z';

  Map<String, dynamic> snapshot({
    String uuid = snapshotUuid,
    String name = 'Remote Patient',
    int version = 4,
  }) =>
      {
        'id': 9001,
        'uuid': uuid,
        'uhid': 'UHID-9001',
        'name': name,
        'gender': 'Other',
        'dateOfBirth': null,
        'ageYears': 30,
        'phone': '9999999999',
        'alternatePhone': null,
        'email': null,
        'address': null,
        'city': null,
        'state': null,
        'pincode': null,
        'bloodGroup': null,
        'emergencyContactName': null,
        'emergencyContactPhone': null,
        'isVip': false,
        'notes': null,
        'createdAt': timestamp,
        'updatedAt': timestamp,
        'version': version,
        'status': 'ACTIVE',
      };

  Future<void> insertPatient({
    required String uuid,
    required int? hospitalId,
    required int id,
    required String name,
  }) async {
    await database.customStatement(
      'INSERT INTO patients '
      '(id, uuid, hospital_id, uhid, name, created_at, updated_at, is_deleted) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, 0)',
      [id, uuid, hospitalId, 'LOCAL-$id', name, timestamp, timestamp],
    );
  }

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.customSelect('SELECT 1').get();
  });

  tearDown(() async => database.close());

  test('rejects a UUID already owned by another hospital without changing it',
      () async {
    await insertPatient(
      uuid: snapshotUuid,
      hospitalId: hospitalB,
      id: 1,
      name: 'Hospital B Patient',
    );
    await database.customStatement(
      'INSERT INTO patient_sync_states '
      '(patient_uuid, hospital_id, sync_state, updated_at) '
      "VALUES (?, ?, 'PENDING', ?)",
      [snapshotUuid, hospitalB, timestamp],
    );

    await expectLater(
      database.patientSyncDao.applyRemoteSnapshot(
        snapshot(),
        hospitalId: hospitalA,
      ),
      throwsA(isA<StateError>()),
    );

    final patientRows = await database.customSelect(
      'SELECT hospital_id, name FROM patients WHERE uuid = ?',
      variables: [Variable<String>(snapshotUuid)],
    ).get();
    expect(patientRows, hasLength(1));
    expect(patientRows.single.read<int>('hospital_id'), hospitalB);
    expect(patientRows.single.read<String>('name'), 'Hospital B Patient');

    final state = await database.customSelect(
      'SELECT hospital_id, sync_state FROM patient_sync_states '
      'WHERE patient_uuid = ?',
      variables: [Variable<String>(snapshotUuid)],
    ).getSingle();
    expect(state.read<int>('hospital_id'), hospitalB);
    expect(state.read<String>('sync_state'), 'PENDING');
  });

  test('does not overwrite a patient with a pending local outbox operation',
      () async {
    await insertPatient(
      uuid: snapshotUuid,
      hospitalId: hospitalA,
      id: 2,
      name: 'Local Patient Version',
    );
    await database.patientSyncDao.enqueue(
      operationId: 'outbox-operation-1',
      patientUuid: snapshotUuid,
      hospitalId: hospitalA,
      operation: 'UPDATE',
      payload: '{"name":"Local Patient Version"}',
      createdAt: timestamp,
    );

    await database.patientSyncDao.applyRemoteSnapshot(
      snapshot(name: 'Remote Patient Version'),
      hospitalId: hospitalA,
    );

    final patient = await database.customSelect(
      'SELECT name FROM patients WHERE uuid = ? AND hospital_id = ?',
      variables: [Variable<String>(snapshotUuid), Variable<int>(hospitalA)],
    ).getSingle();
    expect(patient.read<String>('name'), 'Local Patient Version');
    expect(
      await database.patientSyncDao.syncState(
        snapshotUuid,
        hospitalId: hospitalA,
      ),
      'PENDING',
    );
  });

  test('marks legacy duplicate UUIDs in the same hospital as a conflict',
      () async {
    // Simulate a legacy database that predates the global UUID constraint.
    await database
        .customStatement('DROP INDEX IF EXISTS idx_patients_uuid_unique');
    await database
        .customStatement('DROP TRIGGER IF EXISTS patients_uuid_unique_insert');
    await database
        .customStatement('DROP TRIGGER IF EXISTS patients_uuid_unique_update');

    await insertPatient(
      uuid: snapshotUuid,
      hospitalId: hospitalA,
      id: 3,
      name: 'Legacy Patient One',
    );
    await insertPatient(
      uuid: snapshotUuid,
      hospitalId: hospitalA,
      id: 4,
      name: 'Legacy Patient Two',
    );

    await database.patientSyncDao.applyRemoteSnapshot(
      snapshot(),
      hospitalId: hospitalA,
    );

    final patients = await database.customSelect(
      'SELECT id, name FROM patients WHERE uuid = ? AND hospital_id = ?',
      variables: [Variable<String>(snapshotUuid), Variable<int>(hospitalA)],
    ).get();
    expect(patients, hasLength(2));

    expect(
      await database.patientSyncDao.syncState(
        snapshotUuid,
        hospitalId: hospitalA,
      ),
      'CONFLICT',
    );
  });

  test('rolls back patient insertion when sync-state write fails', () async {
    // A missing version causes the sync-state bind/cast to fail after the
    // patient INSERT. The transaction must roll that INSERT back as well.
    final invalidSnapshot = snapshot();
    invalidSnapshot.remove('version');

    await expectLater(
      database.patientSyncDao.applyRemoteSnapshot(
        invalidSnapshot,
        hospitalId: hospitalA,
      ),
      throwsA(anything),
    );

    final patients = await database.customSelect(
      'SELECT COUNT(*) AS row_count FROM patients WHERE uuid = ?',
      variables: [Variable<String>(snapshotUuid)],
    ).getSingle();
    expect(patients.read<int>('row_count'), 0);

    final states = await database.customSelect(
      'SELECT COUNT(*) AS row_count FROM patient_sync_states '
      'WHERE patient_uuid = ?',
      variables: [Variable<String>(snapshotUuid)],
    ).getSingle();
    expect(states.read<int>('row_count'), 0);
  });
}
