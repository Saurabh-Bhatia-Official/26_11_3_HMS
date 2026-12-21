import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/models/ipd_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.hmsDao.initTablesAndSeed();
  });

  tearDown(() async {
    await db.close();
  });

  test(
      'offline ward -> room -> bed hierarchy persists and isolates per hospital',
      () async {
    const hospA = 'uuid:11111111-1111-4111-8111-111111111111';
    const hospB = 'uuid:22222222-2222-4222-8222-222222222222';

    final wardA = await db.hmsDao.insertWard(
      name: 'General Ward',
      wardCode: 'GEN-A',
      description: 'Ground floor',
      hospitalKey: hospA,
      enqueueSync: true,
    );
    final roomA = await db.hmsDao.insertRoom(
      wardId: wardA.id,
      roomNumber: '101',
      roomType: 'General',
      floor: '1',
      hospitalKey: hospA,
      enqueueSync: true,
    );
    final bedIdA = await db.hmsDao.insertBed(
      BedModel(
        id: 0,
        bedNo: 'B-101',
        ward: wardA.name,
        wardId: wardA.id,
        roomId: roomA.id,
        roomNo: roomA.roomNumber,
        type: 'General',
        tariffPaise: 80000,
        status: 'Available',
      ),
      hospitalKey: hospA,
      enqueueSync: true,
    );

    expect(bedIdA, greaterThan(0));
    expect((await db.hmsDao.getAllWards(hospitalKey: hospA)).length, 1);
    expect(
        (await db.hmsDao.getAllRooms(wardId: wardA.id, hospitalKey: hospA))
            .length,
        1);
    expect((await db.hmsDao.getAllWards(hospitalKey: hospB)), isEmpty);
    expect((await db.hmsDao.getAllRooms(hospitalKey: hospB)), isEmpty);
  });

  test('sync orders ward -> room -> bed and reconciles server IDs', () async {
    const hosp = 'uuid:33333333-3333-4333-8333-333333333333';
    final ward = await db.hmsDao.insertWard(
      name: 'ICU Ward',
      wardCode: 'ICU-1',
      hospitalKey: hosp,
      enqueueSync: true,
    );
    final room = await db.hmsDao.insertRoom(
      wardId: ward.id,
      roomNumber: 'ICU-101',
      roomType: 'ICU',
      hospitalKey: hosp,
      enqueueSync: true,
    );
    await db.hmsDao.insertBed(
      BedModel(
        id: 0,
        bedNo: 'ICU-B1',
        ward: ward.name,
        wardId: ward.id,
        roomId: room.id,
        roomNo: room.roomNumber,
        type: 'ICU',
        tariffPaise: 250000,
        status: 'Available',
      ),
      hospitalKey: hosp,
      enqueueSync: true,
    );

    final callOrder = <String>[];
    final mockClient = MockClient((request) async {
      final body = request.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(request.body) as Map<String, dynamic>;
      callOrder.add(request.url.path);

      if (request.url.path == '/api/v1/facilities/wards' &&
          request.method == 'POST') {
        return http.Response(
          jsonEncode({
            'id': 501,
            'uuid': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            'name': body['name'],
            'wardCode': body['wardCode'],
            'active': true,
          }),
          201,
        );
      }
      if (request.url.path == '/api/v1/facilities/rooms' &&
          request.method == 'POST') {
        expect(body['wardId'], 501);
        return http.Response(
          jsonEncode({
            'id': 601,
            'uuid': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
            'wardId': 501,
            'roomNumber': body['roomNumber'],
            'roomType': body['roomType'],
            'active': true,
          }),
          201,
        );
      }
      if (request.url.path == '/api/v1/facilities/beds' &&
          request.method == 'POST') {
        expect(body['roomId'], 601);
        return http.Response(
          jsonEncode({
            'id': 701,
            'roomId': 601,
            'bedNo': body['bedNo'],
            'bedType': body['bedType'],
            'dailyTariffPaise': body['dailyTariffPaise'],
            'status': 'AVAILABLE',
          }),
          201,
        );
      }
      return http.Response('{}', 200);
    });

    final api = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: mockClient,
    );
    final sync = HmsSyncService(
      db,
      api,
      isAuthenticated: true,
      isHospitalScoped: true,
      hospitalKey: hosp,
      activeHospitalKeyResolver: () => hosp,
    );

    final errors = await sync.syncPending();
    expect(errors, isEmpty);
    expect(callOrder, [
      '/api/v1/facilities/wards',
      '/api/v1/facilities/rooms',
      '/api/v1/facilities/beds',
    ]);

    final syncedWard = await db.hmsDao.getWardById(ward.id, hospitalKey: hosp);
    final syncedRoom = await db.hmsDao.getRoomById(room.id, hospitalKey: hosp);
    final syncedBeds = await db.hmsDao.getAllBeds(hospitalKey: hosp);

    expect(syncedWard?.serverId, 501);
    expect(syncedRoom?.serverId, 601);
    expect(syncedRoom?.serverWardId, 501);
    expect(syncedBeds.single.serverId, 701);
    expect(syncedBeds.single.roomId, room.id);
  });

  test('retryTransientFailedSyncOperations skips conflicts and auth errors',
      () async {
    const hosp = 'uuid:44444444-4444-4444-8444-444444444444';
    for (final entry in [
      (
        'op-conflict',
        'Sync conflict for op-conflict: Bed is not available. The operation was not marked complete; reconcile it before retrying.'
      ),
      ('op-doctor', 'Only a doctor may author an OPD consultation'),
      ('op-transition', 'Invalid OPD visit status transition'),
      ('op-transient', 'Temporary 503 server error'),
    ]) {
      await db.hmsDao.enqueueSyncOperation(
        operationId: entry.$1,
        resourceType: 'visit-status',
        method: 'PATCH',
        path: '/api/v1/opd/visits/by-uuid/test/status',
        payloadJson: '{}',
        hospitalKey: hosp,
      );
      await db.hmsDao.markSyncOperationFailed(
        entry.$1,
        entry.$2,
        hospitalKey: hosp,
      );
    }

    await db.hmsDao.retryTransientFailedSyncOperations(hospitalKey: hosp);

    expect(
      await db.hmsDao.getSyncOperationStatus('op-conflict', hospitalKey: hosp),
      'failed',
    );
    expect(
      await db.hmsDao.getSyncOperationStatus('op-doctor', hospitalKey: hosp),
      'failed',
    );
    expect(
      await db.hmsDao
          .getSyncOperationStatus('op-transition', hospitalKey: hosp),
      'failed',
    );
    expect(
      await db.hmsDao.getSyncOperationStatus('op-transient', hospitalKey: hosp),
      'pending',
    );
  });

  test('insertIpdAdmission atomically prevents double bed allocation',
      () async {
    const hosp = 'uuid:55555555-5555-4555-8555-555555555555';
    final ward = await db.hmsDao.insertWard(
      name: 'Ward A',
      wardCode: 'WA',
      hospitalKey: hosp,
    );
    final room = await db.hmsDao.insertRoom(
      wardId: ward.id,
      roomNumber: '101',
      roomType: 'General',
      hospitalKey: hosp,
    );
    await db.hmsDao.insertBed(
      BedModel(
        id: 0,
        bedNo: 'B1',
        ward: 'Ward A',
        wardId: ward.id,
        roomId: room.id,
        roomNo: '101',
        type: 'General',
        tariffPaise: 50000,
        status: 'Available',
      ),
      hospitalKey: hosp,
    );

    const admission1 = IpdAdmissionModel(
      id: 0,
      patientName: 'Alice',
      uhid: 'UHID-1',
      ward: 'Ward A',
      bedNo: 'B1',
      doctorName: 'Dr. One',
      admitDate: '21/12/2026',
      days: 1,
      diagnosis: 'Obs',
      status: 'Admitted',
      depositPaise: 100000,
      notes: [],
      medications: [],
    );
    const admission2 = IpdAdmissionModel(
      id: 0,
      patientName: 'Bob',
      uhid: 'UHID-2',
      ward: 'Ward A',
      bedNo: 'B1',
      doctorName: 'Dr. One',
      admitDate: '21/12/2026',
      days: 1,
      diagnosis: 'Obs',
      status: 'Admitted',
      depositPaise: 100000,
      notes: [],
      medications: [],
    );

    await db.hmsDao.insertIpdAdmission(admission1, hospitalKey: hosp);
    await expectLater(
      () => db.hmsDao.insertIpdAdmission(admission2, hospitalKey: hosp),
      throwsA(isA<StateError>()),
    );
  });

  test('BackendApiClient fast-fails via offline cooldown after failure',
      () async {
    var calls = 0;
    final mockClient = MockClient((_) async {
      calls++;
      throw http.ClientException('connection refused');
    });
    final api = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: mockClient,
    );

    expect(await api.isBackendReachable(), isFalse);
    expect(calls, 1);
    expect(api.isLikelyOffline, isTrue);

    // Subsequent call within cooldown short-circuits immediately.
    await expectLater(
      () => api.get('/api/v1/facilities/wards'),
      throwsA(isA<BackendConnectionException>()),
    );
    expect(calls, 1);
  });
}
