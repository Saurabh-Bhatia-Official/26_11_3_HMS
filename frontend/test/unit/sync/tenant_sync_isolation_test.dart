import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/patient_api_client.dart';
import 'package:hospital_management/data/repositories/patient_repository_impl.dart';
import 'package:hospital_management/data/sync/patient_sync_coordinator.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospAUuid = '11111111-1111-4111-8111-111111111111';
const _hospBUuid = '22222222-2222-4222-8222-222222222222';
const _hospAKey = 'uuid:$_hospAUuid';
const _hospBKey = 'uuid:$_hospBUuid';

class _MemoryOnlineTokenStore implements OnlineTokenStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

Future<OnlineHospitalSessionNotifier> _signInOnlineHospital({
  required String hospitalId,
  required String hospitalUuid,
  required String hospitalName,
  required String username,
}) async {
  final tokenStore = _MemoryOnlineTokenStore();
  final authApi = HospitalApiClient(
    baseUri: Uri.parse('https://auth.test'),
    client: MockClient((request) async {
      if (request.url.path == '/api/auth/hospital-login') {
        return http.Response(
          jsonEncode({
            'accessToken': 'token-$hospitalId',
            'refreshToken': 'refresh-$hospitalId',
            'tokenType': 'Bearer',
            'expiresIn': 900,
            'user': {
              'id': 1,
              'username': username,
              'fullName': '$hospitalName Admin',
              'role': 'HOSPITAL_SUPER_ADMIN',
              'hospitalId': hospitalId,
              'hospitalUuid': hospitalUuid,
            },
          }),
          200,
        );
      }
      if (request.url.path == '/api/auth/me') {
        return http.Response(
          jsonEncode({
            'id': 1,
            'username': username,
            'fullName': '$hospitalName Admin',
            'role': 'HOSPITAL_SUPER_ADMIN',
            'hospitalId': hospitalId,
            'hospitalUuid': hospitalUuid,
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/hospitals/me') {
        return http.Response(
          jsonEncode({
            'hospitalId': hospitalId,
            'hospitalUuid': hospitalUuid,
            'name': hospitalName,
            'code': hospitalId,
            'type': 'General',
          }),
          200,
        );
      }
      if (request.url.path == '/api/auth/logout') {
        return http.Response('', 204);
      }
      return http.Response('{"error":"not found"}', 404);
    }),
  );
  final session = OnlineHospitalSessionNotifier(
    authApi,
    tokenStore,
    autoRestore: false,
  );
  final err = await session.login(
    hospitalId: hospitalId,
    username: username,
    password: 'StrongPassword9!',
  );
  expect(err, isNull);
  return session;
}

Patient _patientDraft(String name, String uuid) => Patient(
      id: 0,
      uuid: uuid,
      uhid: '',
      name: name,
      gender: 'Female',
      ageYears: 34,
      phone: '9999999999',
      createdAt: DateTime(2026, 1, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues(const {});

  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
  });

  tearDown(() async {
    await db.close();
  });

  group('PatientRepositoryImpl multi-hospital isolation', () {
    test('separates patients, UHID prefixes/sequences, and status sync state',
        () async {
      String? activeKey = _hospAKey;
      final repo = PatientRepositoryImpl(
        db,
        activeHospitalKeyResolver: () => activeKey,
      );

      await db.settingsDao.upsertHospitalSetting(
        'uhid_prefix',
        'HA',
        hospitalKey: _hospAKey,
      );
      await db.settingsDao.upsertHospitalSetting(
        'uhid_prefix',
        'HB',
        hospitalKey: _hospBKey,
      );

      final createdA = await repo.create(
        _patientDraft('Alice Alpha', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
      );
      expect(createdA.uhid, 'HA-000001');

      activeKey = _hospBKey;
      final createdB = await repo.create(
        _patientDraft('Bob Beta', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
      );
      expect(createdB.uhid, 'HB-000001');

      // Hospital B cannot see or mutate Hospital A's patient
      expect(await repo.findById(createdA.id), isNull);
      expect(await repo.search('Alice'), isEmpty);
      await expectLater(
        repo.changeStatus(createdA.id, 'INACTIVE'),
        throwsA(isA<StateError>()),
      );

      // Switch back to Hospital A and verify changeStatus uses v5 composite conflict
      activeKey = _hospAKey;
      await repo.changeStatus(createdA.id, 'INACTIVE');
      final pendingA = await db.patientSyncDao.pending(hospitalKey: _hospAKey);
      expect(
          pendingA.map((e) => e.operation), containsAll(['CREATE', 'STATUS']));

      // Active hospital null throws TenantContextException
      activeKey = null;
      await expectLater(
        repo.getAll(),
        throwsA(isA<TenantContextException>()),
      );
    });
  });

  group('PatientSyncCoordinator multi-hospital isolation', () {
    test(
        'pushes only active hospital outbox, never replays quarantined NULL rows, and scopes pulls',
        () async {
      final session = await _signInOnlineHospital(
        hospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Hospital A',
        username: 'admin_a',
      );
      addTearDown(session.dispose);

      // Seed Hospital A, Hospital B, and quarantined (NULL hospital_key) rows
      await db.customStatement(
        'INSERT INTO patients (hospital_key, uuid, uhid, name, created_at, updated_at, is_deleted) '
        "VALUES (?, ?, ?, 'Pat A', '2026-01-01', '2026-01-01', 0)",
        [_hospAKey, '11111111-1111-4111-8111-000000000001', 'A-001'],
      );
      await db.patientSyncDao.enqueue(
        operationId: 'op-patient-a',
        patientUuid: '11111111-1111-4111-8111-000000000001',
        operation: 'CREATE',
        payload: jsonEncode({
          'uuid': '11111111-1111-4111-8111-000000000001',
          'name': 'Pat A',
        }),
        createdAt: '2026-01-01',
        hospitalKey: _hospAKey,
      );

      await db.customStatement(
        'INSERT INTO patients (hospital_key, uuid, uhid, name, created_at, updated_at, is_deleted) '
        "VALUES (?, ?, ?, 'Pat B', '2026-01-01', '2026-01-01', 0)",
        [_hospBKey, '22222222-2222-4222-8222-000000000002', 'B-001'],
      );
      await db.patientSyncDao.enqueue(
        operationId: 'op-patient-b',
        patientUuid: '22222222-2222-4222-8222-000000000002',
        operation: 'CREATE',
        payload: jsonEncode({
          'uuid': '22222222-2222-4222-8222-000000000002',
          'name': 'Pat B',
        }),
        createdAt: '2026-01-01',
        hospitalKey: _hospBKey,
      );

      // Quarantined row (NULL hospital_key + QUARANTINED state)
      await db.customStatement(
        'INSERT INTO patient_sync_outbox (operation_id, hospital_key, patient_uuid, operation, payload, created_at, state) '
        "VALUES ('op-quarantined', NULL, '99999999-9999-4999-8999-999999999999', 'CREATE', '{}', '2026-01-01', 'PENDING')",
      );

      final sentUuids = <String>[];
      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/api/v1/patients') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            sentUuids.add(body['uuid'] as String);
            return http.Response(
              jsonEncode({
                'id': 501,
                'uuid': body['uuid'],
                'uhid': 'SRV-A-001',
                'version': 1,
                'status': 'ACTIVE',
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/patients') {
            return http.Response(
              jsonEncode({
                'totalPages': 1,
                'items': [
                  {
                    'id': 502,
                    'uuid': '11111111-1111-4111-8111-000000000099',
                    'uhid': 'SRV-A-099',
                    'version': 1,
                    'status': 'ACTIVE',
                    'name': 'Remote Patient A',
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          return http.Response('{"error":"unexpected"}', 400);
        }),
      );

      final coordinator = PatientSyncCoordinator(db, patientApi, session);
      final result = await coordinator.synchronize();

      expect(result.blocked, isFalse);
      expect(result.acknowledged, 1);
      expect(sentUuids, ['11111111-1111-4111-8111-000000000001']);

      // Hospital B's pending operation remains PENDING and was never touched
      final remainingB =
          await db.patientSyncDao.pending(hospitalKey: _hospBKey);
      expect(remainingB.map((e) => e.operationId), ['op-patient-b']);

      // Quarantined row was never touched
      final quarantinedRows = await db
          .customSelect(
            "SELECT state FROM patient_sync_outbox WHERE operation_id = 'op-quarantined'",
          )
          .get();
      expect(quarantinedRows.single.read<String>('state'), 'PENDING');

      // Pulled patient exists ONLY under Hospital A
      expect(
        await db.patientsDao.findPatientByUuid(
          '11111111-1111-4111-8111-000000000099',
          hospitalKey: _hospAKey,
        ),
        isNotNull,
      );
      expect(
        await db.patientsDao.findPatientByUuid(
          '11111111-1111-4111-8111-000000000099',
          hospitalKey: _hospBKey,
        ),
        isNull,
      );
    });

    test(
        'returns a failed sync result and retains the patient outbox when the server is unavailable',
        () async {
      final session = await _signInOnlineHospital(
        hospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Hospital A',
        username: 'admin_sync_failure',
      );
      addTearDown(session.dispose);

      const patientUuid = '33333333-3333-4333-8333-333333333333';
      await db.customStatement(
        'INSERT INTO patients (hospital_key, uuid, uhid, name, created_at, updated_at, is_deleted) '
        "VALUES (?, ?, ?, 'Pending Patient', '2026-01-01', '2026-01-01', 0)",
        [_hospAKey, patientUuid, 'A-PENDING'],
      );
      await db.patientSyncDao.enqueue(
        operationId: 'op-server-unavailable',
        patientUuid: patientUuid,
        operation: 'CREATE',
        payload: jsonEncode({'uuid': patientUuid, 'name': 'Pending Patient'}),
        createdAt: '2026-01-01',
        hospitalKey: _hospAKey,
      );

      var pullRequested = false;
      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/api/v1/patients') {
            return http.Response(
              jsonEncode({'message': 'Service temporarily unavailable'}),
              503,
            );
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/patients') {
            pullRequested = true;
            return http.Response(
              jsonEncode({'totalPages': 1, 'items': []}),
              200,
            );
          }
          return http.Response('{"error":"unexpected"}', 400);
        }),
      );

      final result =
          await PatientSyncCoordinator(db, patientApi, session).synchronize();

      expect(result.blocked, isFalse);
      expect(result.error, contains('HTTP 503'));
      expect(result.acknowledged, 0);
      expect(pullRequested, isFalse);
      expect(
        (await db.patientSyncDao.pending(hospitalKey: _hospAKey))
            .map((entry) => entry.operationId),
        ['op-server-unavailable'],
      );
      expect(
        await db.patientSyncDao.serverPatientId(
          patientUuid,
          hospitalKey: _hospAKey,
        ),
        isNull,
      );
      expect(
        await db.patientSyncDao.syncState(
          patientUuid,
          hospitalKey: _hospAKey,
        ),
        'PENDING',
      );
    });

    test(
        'synchronizes a patient status change with the acknowledged server version',
        () async {
      final session = await _signInOnlineHospital(
        hospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Hospital A',
        username: 'admin_status_success',
      );
      addTearDown(session.dispose);

      const patientUuid = '44444444-4444-4444-8444-444444444444';
      await db.customStatement(
        'INSERT INTO patients (hospital_key, uuid, uhid, name, created_at, updated_at, is_deleted) '
        "VALUES (?, ?, ?, 'Status Patient', '2026-01-01', '2026-01-01', 0)",
        [_hospAKey, patientUuid, 'A-STATUS'],
      );
      await db.customStatement(
        'INSERT INTO patient_sync_states '
        '(hospital_key, patient_uuid, server_patient_id, canonical_uhid, server_version, server_status, sync_state, updated_at) '
        "VALUES (?, ?, 804, 'SRV-A-804', 4, 'ACTIVE', 'SYNCED', '2026-01-01')",
        [_hospAKey, patientUuid],
      );
      await db.patientSyncDao.enqueue(
        operationId: 'op-status-success',
        patientUuid: patientUuid,
        operation: 'STATUS',
        payload: jsonEncode({'status': 'INACTIVE'}),
        baseVersion: 4,
        createdAt: '2026-01-02',
        hospitalKey: _hospAKey,
      );

      var patchCount = 0;
      var requestedVersion = -1;
      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.method == 'PATCH' &&
              request.url.path == '/api/v1/patients/$patientUuid/status') {
            patchCount++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            requestedVersion = (body['version'] as num).toInt();
            expect(body['status'], 'INACTIVE');
            return http.Response(
              jsonEncode({
                'id': 804,
                'uuid': patientUuid,
                'uhid': 'SRV-A-804',
                'version': 5,
                'status': 'INACTIVE',
                'hospitalUuid': _hospAUuid,
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/patients') {
            return http.Response(
                jsonEncode({'totalPages': 1, 'items': []}), 200);
          }
          return http.Response('{"error":"unexpected"}', 400);
        }),
      );

      final result =
          await PatientSyncCoordinator(db, patientApi, session).synchronize();

      expect(result.error, isNull);
      expect(result.blocked, isFalse);
      expect(result.acknowledged, 1);
      expect(patchCount, 1);
      expect(requestedVersion, 4);
      expect(
          await db.patientSyncDao
              .serverVersion(patientUuid, hospitalKey: _hospAKey),
          5);
      expect(
          await db.patientSyncDao
              .serverPatientId(patientUuid, hospitalKey: _hospAKey),
          804);
      expect(
          await db.patientSyncDao
              .syncState(patientUuid, hospitalKey: _hospAKey),
          'SYNCED');
      final state = await db.customSelect(
        'SELECT server_status FROM patient_sync_states WHERE patient_uuid = ? AND hospital_key = ?',
        variables: [
          const Variable<String>(patientUuid),
          const Variable<String>(_hospAKey)
        ],
      ).getSingle();
      expect(state.read<String>('server_status'), 'INACTIVE');
      expect(await db.patientSyncDao.pending(hospitalKey: _hospAKey), isEmpty);
    });

    test('retains a failed patient status change and previous server state',
        () async {
      final session = await _signInOnlineHospital(
        hospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Hospital A',
        username: 'admin_status_failure',
      );
      addTearDown(session.dispose);

      const patientUuid = '55555555-5555-4555-8555-555555555555';
      await db.customStatement(
        'INSERT INTO patients (hospital_key, uuid, uhid, name, created_at, updated_at, is_deleted) '
        "VALUES (?, ?, ?, 'Status Retry Patient', '2026-01-01', '2026-01-01', 0)",
        [_hospAKey, patientUuid, 'A-STATUS-RETRY'],
      );
      await db.customStatement(
        'INSERT INTO patient_sync_states '
        '(hospital_key, patient_uuid, server_patient_id, canonical_uhid, server_version, server_status, sync_state, updated_at) '
        "VALUES (?, ?, 805, 'SRV-A-805', 7, 'ACTIVE', 'SYNCED', '2026-01-01')",
        [_hospAKey, patientUuid],
      );
      await db.patientSyncDao.enqueue(
        operationId: 'op-status-failure',
        patientUuid: patientUuid,
        operation: 'STATUS',
        payload: jsonEncode({'status': 'INACTIVE'}),
        baseVersion: 7,
        createdAt: '2026-01-02',
        hospitalKey: _hospAKey,
      );

      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.method == 'PATCH' &&
              request.url.path == '/api/v1/patients/$patientUuid/status') {
            return http.Response('{"message":"temporarily unavailable"}', 503);
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/patients') {
            fail('Pull must not run after a failed status mutation.');
          }
          return http.Response('{"error":"unexpected"}', 400);
        }),
      );

      final result =
          await PatientSyncCoordinator(db, patientApi, session).synchronize();

      expect(result.error, contains('HTTP 503'));
      expect(result.blocked, isFalse);
      expect(result.acknowledged, 0);
      final pending = await db.patientSyncDao.pending(hospitalKey: _hospAKey);
      expect(pending.map((entry) => entry.operationId), ['op-status-failure']);
      expect(
          await db.patientSyncDao
              .serverVersion(patientUuid, hospitalKey: _hospAKey),
          7);
      expect(
          await db.patientSyncDao
              .syncState(patientUuid, hospitalKey: _hospAKey),
          'PENDING');
      final state = await db.customSelect(
        'SELECT server_status FROM patient_sync_states WHERE patient_uuid = ? AND hospital_key = ?',
        variables: [
          const Variable<String>(patientUuid),
          const Variable<String>(_hospAKey)
        ],
      ).getSingle();
      expect(state.read<String>('server_status'), 'ACTIVE');
    });

    test('rejects pulled snapshot belonging to another hospital', () async {
      final session = await _signInOnlineHospital(
        hospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Hospital A',
        username: 'admin_a',
      );
      addTearDown(session.dispose);

      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'totalPages': 1,
              'items': [
                {
                  'id': 900,
                  'uuid': '22222222-2222-4222-8222-999999999999',
                  'uhid': 'LEAK-B-001',
                  'version': 1,
                  'status': 'ACTIVE',
                  'name': 'Leak Patient B',
                  'hospitalUuid': _hospBUuid,
                }
              ],
            }),
            200,
          );
        }),
      );

      final coordinator = PatientSyncCoordinator(db, patientApi, session);
      final result = await coordinator.synchronize();

      expect(result.blocked, isTrue);
      expect(
        await db.patientsDao.findPatientByUuid(
          '22222222-2222-4222-8222-999999999999',
          hospitalKey: _hospAKey,
        ),
        isNull,
      );
    });

    test(
        'aborts mid-sync on logout or hospital switch without writing stale ACK or snapshots',
        () async {
      final session = await _signInOnlineHospital(
        hospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Hospital A',
        username: 'admin_a',
      );
      addTearDown(session.dispose);

      await db.customStatement(
        'INSERT INTO patients (hospital_key, uuid, uhid, name, created_at, updated_at, is_deleted) '
        "VALUES (?, ?, ?, 'Pat A', '2026-01-01', '2026-01-01', 0)",
        [_hospAKey, '11111111-1111-4111-8111-000000000010', 'A-010'],
      );
      await db.patientSyncDao.enqueue(
        operationId: 'op-switch-a',
        patientUuid: '11111111-1111-4111-8111-000000000010',
        operation: 'CREATE',
        payload: jsonEncode({
          'uuid': '11111111-1111-4111-8111-000000000010',
          'name': 'Pat A',
        }),
        createdAt: '2026-01-01',
        hospitalKey: _hospAKey,
      );

      final requestStarted = Completer<void>();
      final releaseServer = Completer<void>();
      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (!requestStarted.isCompleted) requestStarted.complete();
          await releaseServer.future;
          return http.Response(
            jsonEncode({
              'id': 777,
              'uuid': '11111111-1111-4111-8111-000000000010',
              'uhid': 'SRV-A-777',
              'version': 1,
              'status': 'ACTIVE',
              'hospitalUuid': _hospAUuid,
            }),
            201,
          );
        }),
      );

      final coordinator = PatientSyncCoordinator(db, patientApi, session);
      final syncFuture = coordinator.synchronize();
      await requestStarted.future;

      // User logs out of Hospital A before the response returns
      await session.logout();
      releaseServer.complete();

      final result = await syncFuture;
      expect(result.blocked, isTrue);
      expect(result.acknowledged, 0);

      // ACK was discarded; Hospital A outbox stays cleanly PENDING (not corrupted)
      final remainingA =
          await db.patientSyncDao.pending(hospitalKey: _hospAKey);
      expect(remainingA.map((e) => e.operationId), ['op-switch-a']);
      expect(
        await db.patientSyncDao.syncState(
          '11111111-1111-4111-8111-000000000010',
          hospitalKey: _hospAKey,
        ),
        'PENDING',
      );
    });
  });

  group('HmsSyncService & HmsRemoteRepository isolation', () {
    test(
        'scopes outbox push, retry, sync status keys, and bed/IPD pull per hospital',
        () async {
      String? activeKey = _hospAKey;
      db.activeHospitalKeyResolver = () => activeKey;

      // Seed matching bed_no 'B-101' in room 'R-101' in both hospitals
      await db.customStatement(
        'INSERT INTO beds (hospital_key, room_id, room_no, bed_no, ward, bed_type, tariff_paise, status, created_at) '
        "VALUES (?, 1, 'R-101', 'B-101', 'Ward A', 'General', 100000, 'Available', '2026-01-01')",
        [_hospAKey],
      );
      await db.customStatement(
        'INSERT INTO beds (hospital_key, room_id, room_no, bed_no, ward, bed_type, tariff_paise, status, created_at) '
        "VALUES (?, 1, 'R-101', 'B-101', 'Ward B', 'General', 100000, 'Available', '2026-01-01')",
        [_hospBKey],
      );

      // Queue one outbox operation in Hospital A, one in Hospital B, and one NULL quarantined row
      await db.hmsDao.enqueueSyncOperation(
        operationId: 'hms-op-a',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'localVisitId': 1, 'patientName': 'Visit A'}),
        hospitalKey: _hospAKey,
      );
      await db.hmsDao.enqueueSyncOperation(
        operationId: 'hms-op-b',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'localVisitId': 2, 'patientName': 'Visit B'}),
        hospitalKey: _hospBKey,
      );
      await db.customStatement(
        'INSERT INTO sync_outbox (operation_id, hospital_key, resource_type, method, path, payload_json, status, created_at) '
        "VALUES ('hms-quarantined', NULL, 'visit', 'POST', '/api/opd/visits', '{}', 'pending', '2026-01-01')",
      );

      // Failed op in B must not be retried when retrying failed ops for Hospital A
      await db.hmsDao.enqueueSyncOperation(
        operationId: 'hms-fail-b',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'patientName': 'Fail B'}),
        hospitalKey: _hospBKey,
      );
      await db.hmsDao.markSyncOperationFailed(
        'hms-fail-b',
        'Err B',
        hospitalKey: _hospBKey,
      );

      final sentPaths = <String>[];
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/opd/visits') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            sentPaths.add('${request.url.path}:${body['patientName']}');
            return http.Response(
              jsonEncode({
                'id': 88,
                'uuid': 'srv-visit-a',
                'hospitalUuid': _hospAUuid,
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/facilities/beds') {
            return http.Response(
              jsonEncode([
                {
                  'id': 501,
                  'bedNo': 'B-101',
                  'bedNumber': 'B-101',
                  'roomId': 1,
                  'roomNumber': 'R-101',
                  'wardName': 'Ward A',
                  'status': 'OCCUPIED',
                  'hospitalUuid': _hospAUuid,
                },
                {
                  // Cross-hospital bed record injected by mistake; must be ignored!
                  'id': 502,
                  'bedNo': 'B-101',
                  'bedNumber': 'B-101',
                  'roomId': 1,
                  'roomNumber': 'R-101',
                  'wardName': 'Ward B',
                  'status': 'CLEANING',
                  'hospitalUuid': _hospBUuid,
                },
              ]),
              200,
            );
          }
          if (request.url.path == '/api/ipd/admissions') {
            return http.Response('[]', 200);
          }
          if (request.url.path == '/api/sync/status') {
            return http.Response(jsonEncode({'peerConnected': false}), 200);
          }
          return http.Response('{}', 200);
        }),
      );

      final syncServiceA = HmsSyncService(
        db,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: _hospAKey,
        activeHospitalKeyResolver: () => activeKey,
      );

      await syncServiceA.retryFailedOperations();
      final errors = await syncServiceA.syncAll();
      expect(errors, isEmpty);
      expect(sentPaths, ['/api/opd/visits:Visit A']);

      // Hospital B's failed & pending rows remain untouched
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: _hospBKey), 1);
      expect(await db.hmsDao.getFailedSyncCount(hospitalKey: _hospBKey), 1);

      // Hospital A bed 'B-101' updated to Occupied; Hospital B bed 'B-101' untouched (Available)
      final bedA = await db.customSelect(
        "SELECT status FROM beds WHERE hospital_key = ? AND bed_no = 'B-101'",
        variables: [const Variable<String>(_hospAKey)],
      ).getSingle();
      final bedB = await db.customSelect(
        "SELECT status FROM beds WHERE hospital_key = ? AND bed_no = 'B-101'",
        variables: [const Variable<String>(_hospBKey)],
      ).getSingle();
      expect(bedA.read<String>('status'), 'Occupied');
      expect(bedB.read<String>('status'), 'Available');

      // Sync timestamps are isolated per hospital
      final statusA = await syncServiceA.getStatus();
      expect(statusA.lastSyncedAt, isNotNull);
      activeKey = _hospBKey;
      final syncServiceB = HmsSyncService(
        db,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: _hospBKey,
        activeHospitalKeyResolver: () => activeKey,
      );
      final statusB = await syncServiceB.getStatus();
      expect(statusB.lastSyncedAt, isNull);
      expect(statusB.pendingCount, 1);
      expect(statusB.failedCount, 1);

      // No active hospital returns safe idle status without crashing
      activeKey = null;
      final unauthSync = HmsSyncService(
        db,
        api,
        isAuthenticated: false,
        isHospitalScoped: false,
      );
      final idleStatus = await unauthSync.getStatus();
      expect(idleStatus.pendingCount, 0);
      expect(idleStatus.isSyncing, isFalse);
    });

    test('aborts HmsSyncService push if hospital switches mid-flight',
        () async {
      String? activeKey = _hospAKey;
      db.activeHospitalKeyResolver = () => activeKey;

      await db.hmsDao.enqueueSyncOperation(
        operationId: 'hms-inflight-a',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'patientName': 'Switch Mid Sync'}),
        hospitalKey: _hospAKey,
      );

      final requestStarted = Completer<void>();
      final finishResponse = Completer<void>();
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (!requestStarted.isCompleted) requestStarted.complete();
          await finishResponse.future;
          return http.Response(
            jsonEncode(
                {'id': 91, 'uuid': 'visit-91', 'hospitalUuid': _hospAUuid}),
            200,
          );
        }),
      );

      final syncService = HmsSyncService(
        db,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: _hospAKey,
        activeHospitalKeyResolver: () => activeKey,
      );

      final future = syncService.syncPending();
      await requestStarted.future;

      // Switch active hospital to B before HTTP completes
      activeKey = _hospBKey;
      finishResponse.complete();
      await future;

      // Outbox item must NOT be marked complete and last_synced_at must NOT be written
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: _hospAKey), 1);
      expect(
        await db.getSetting('last_synced_at', hospitalKey: _hospAKey),
        isNull,
      );
      expect(
        await db.getSetting('last_synced_at', hospitalKey: _hospBKey),
        isNull,
      );
    });

    test(
        'HmsRemoteRepository rejects stale responses and cross-hospital payloads',
        () async {
      String? activeKey = _hospAKey;

      // Cross-hospital response detection
      final mismatchedApi = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'uuid': 's1',
                'name': 'Dr. B',
                'role': 'DOCTOR',
                'hospitalUuid': _hospBUuid,
              }
            ]),
            200,
          );
        }),
      );
      final repoMismatch = HmsRemoteRepository(
        mismatchedApi,
        expectedHospitalKey: _hospAKey,
        activeHospitalKeyReader: () => activeKey,
      );
      await expectLater(
        repoMismatch.staff(),
        throwsA(isA<TenantContextException>()),
      );

      // Stale response after active hospital switch detection
      final started = Completer<void>();
      final release = Completer<void>();
      final slowApi = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          started.complete();
          await release.future;
          return http.Response(
            jsonEncode({'revenuePaise': 5000, 'hospitalUuid': _hospAUuid}),
            200,
          );
        }),
      );
      final repoStale = HmsRemoteRepository(
        slowApi,
        expectedHospitalKey: _hospAKey,
        activeHospitalKeyReader: () => activeKey,
      );
      final call = repoStale.reportSummary();
      await started.future;
      activeKey = _hospBKey;
      release.complete();

      await expectLater(call, throwsA(isA<TenantContextException>()));
    });
  });
}
