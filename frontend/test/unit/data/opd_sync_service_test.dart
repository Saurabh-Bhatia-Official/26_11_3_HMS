import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';

class _FakeApi extends BackendApiClient {
  _FakeApi() : super(baseUrl: 'https://api.example.test');
  final calls = <String>[];
  @override
  bool get isConfigured => true;
  @override
  Future<dynamic> post(String path,
      {Object? body, String? idempotencyKey}) async {
    calls.add('POST $path');
    final cancellation =
        RegExp(r'^/api/ipd/admissions/([^/]+)/cancel$').firstMatch(path);
    if (cancellation != null)
      return {'uuid': cancellation.group(1), 'status': 'CANCELLED'};
    if (path == '/api/ipd/admissions' && body is Map) {
      return {
        'id': 91,
        'uuid': body['uuid'],
        'admissionNumber': 'IPD-20261128-1234567890ABCDEF',
      };
    }
    if (path == '/api/visits' && body is Map) {
      return {'id': 82, 'uuid': body['uuid']};
    }
    return {'id': 81, 'uuid': 'server-visit-uuid'};
  }

  @override
  Future<dynamic> put(String path, {Object? body}) async {
    calls.add('PUT $path');
    return {'ok': true};
  }

  @override
  Future<dynamic> patch(String path, {Object? body}) async {
    calls.add('PATCH $path');
    return {'ok': true};
  }
}

class _OfflineApi extends _FakeApi {
  @override
  Future<dynamic> post(String path,
      {Object? body, String? idempotencyKey}) async {
    calls.add('POST $path');
    throw const BackendConnectionException();
  }
}

class _CancelOfflineApi extends _FakeApi {
  @override
  Future<dynamic> post(String path,
      {Object? body, String? idempotencyKey}) async {
    if (path.endsWith('/cancel')) {
      calls.add('POST $path');
      throw const BackendConnectionException();
    }
    return super.post(path, body: body, idempotencyKey: idempotencyKey);
  }
}

void main() {
  late AppDatabase db;
  late _FakeApi api;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    db.activeHospitalKeyResolver =
        () => 'uuid:11111111-1111-4111-8111-111111111111';
    await db.open();
    await db.hmsDao.initTablesAndSeed();
    api = _FakeApi();
  });
  tearDown(() => db.close());

  test('sync status aggregates general and patient outboxes per hospital',
      () async {
    const hospitalKey = 'uuid:11111111-1111-4111-8111-111111111111';
    const patientUuid = 'd9428888-122b-4f79-b4c8-639e5d8110a1';
    const patientOperationId = 'a9428888-122b-4f79-b4c8-639e5d8110a2';
    const generalOperationId = 'b9428888-122b-4f79-b4c8-639e5d8110a3';

    db.activeHospitalKeyResolver = () => hospitalKey;
    await db.patientSyncDao.enqueue(
      operationId: patientOperationId,
      patientUuid: patientUuid,
      operation: 'CREATE',
      payload: jsonEncode({'uuid': patientUuid, 'name': 'Sync Status Patient'}),
      createdAt: DateTime.utc(2026).toIso8601String(),
      hospitalKey: hospitalKey,
    );
    await db.hmsDao.enqueueSyncOperation(
      operationId: generalOperationId,
      resourceType: 'visit',
      method: 'POST',
      path: '/api/v1/opd/visits',
      payloadJson: jsonEncode({'uuid': 'visit-status-uuid'}),
      hospitalKey: hospitalKey,
    );

    final service = HmsSyncService(
      db,
      api,
      hospitalKey: hospitalKey,
      activeHospitalKeyResolver: () => hospitalKey,
    );
    var status = await service.getStatus();
    expect(status.pendingCount, 2);
    expect(status.failedCount, 0);
    expect(status.isClean, isFalse);

    final patientEntry =
        (await db.patientSyncDao.pending(hospitalKey: hospitalKey)).single;
    await db.patientSyncDao.markFailure(
      entry: patientEntry,
      state: 'CONFLICT',
      errorCode: 'TEST_CONFLICT',
      updatedAt: DateTime.utc(2026).toIso8601String(),
      hospitalKey: hospitalKey,
    );
    await db.hmsDao.markSyncOperationFailed(
      generalOperationId,
      'Test failure',
      hospitalKey: hospitalKey,
    );

    status = await service.getStatus();
    expect(status.pendingCount, 0);
    expect(status.failedCount, 2);
    expect(status.hasIssues, isTrue);
    expect(status.isClean, isFalse);
  });

  test(
      'syncs visit once, saves server mapping, then sends dependent OPD updates',
      () async {
    const uuid = 'local-visit-uuid';
    await db.hmsDao.enqueueSyncOperation(
        operationId: uuid,
        resourceType: 'visit',
        method: 'POST',
        path: '/api/v1/opd/visits',
        payloadJson: jsonEncode({'uuid': uuid, 'localVisitId': 17}));
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await db.hmsDao.enqueueSyncOperation(
        operationId: '$uuid-consultation-1',
        resourceType: 'consultation',
        method: 'PUT',
        path: '/api/v1/opd/visits/by-uuid/$uuid/consultation',
        payloadJson: '{}');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await db.hmsDao.enqueueSyncOperation(
        operationId: '$uuid-vitals-1',
        resourceType: 'vitals',
        method: 'PUT',
        path: '/api/v1/opd/visits/by-uuid/$uuid/vitals',
        payloadJson: '{}');

    final errors = await HmsSyncService(db, api).syncPending();

    expect(errors, isEmpty);
    expect(api.calls, [
      'POST /api/v1/opd/visits',
      'PUT /api/v1/opd/visits/by-uuid/$uuid/consultation',
      'PUT /api/v1/opd/visits/by-uuid/$uuid/vitals',
    ]);
    final mapping = await db.hmsDao.getOpdServerMapping(uuid);
    expect(mapping?['local_visit_id'], 17);
    expect(mapping?['server_visit_id'], 81);
    expect(mapping?['server_visit_uuid'], 'server-visit-uuid');
    expect(await db.hmsDao.getPendingSyncCount(), 0);
  });

  test('API connection failure leaves the local consultation record intact',
      () async {
    final id = await db.hmsDao.insertOpdVisit(const OpdVisitModel(
      id: 0,
      uuid: 'offline-opd-uuid',
      tokenNo: '1',
      patientName: 'Local Patient',
      uhid: 'UHID-1',
      doctorName: 'Doctor',
      department: 'Medicine',
      ageGender: '',
      status: 'Completed',
      complaint: 'Local complaint',
      history: 'Local history',
      examination: 'Local examination',
      diagnosis: 'Local diagnosis',
      advice: 'Local advice',
      bpSys: '',
      bpDia: '',
      pulse: '',
      temp: '',
      spo2: '',
      weight: '',
      height: '',
      medications: [],
    ));
    await db.hmsDao.enqueueSyncOperation(
        operationId: 'offline-opd-uuid',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/v1/opd/visits',
        payloadJson: '{"uuid":"offline-opd-uuid"}');
    final errors = await HmsSyncService(db, _OfflineApi()).syncPending();
    final persisted = await db.hmsDao.getOpdVisitById(id);
    expect(errors, isNotEmpty);
    expect(persisted?.complaint, 'Local complaint');
    expect(persisted?.diagnosis, 'Local diagnosis');
    expect(await db.hmsDao.getPendingSyncCount(), 1);
  });

  test('IPD admission UUID acknowledgement completes one stable queued POST',
      () async {
    const uuid = '4e1bb8d0-55e8-4535-bc8e-a9eb814ed117';
    await db.hmsDao.enqueueSyncOperation(
      operationId: uuid,
      resourceType: 'admission',
      method: 'POST',
      path: '/api/ipd/admissions',
      payloadJson: jsonEncode({
        'uuid': uuid,
        'patientUuid': 'patient-uuid',
        'visitUuid': 'visit-uuid',
        'bedNo': 'A-1',
        'wardName': 'General',
        'admitDate': '2026-11-28T00:00:00Z',
        'reason': 'Observation',
      }),
    );
    await db.hmsDao.enqueueSyncOperation(
      operationId: uuid,
      resourceType: 'admission',
      method: 'POST',
      path: '/api/ipd/admissions',
      payloadJson: '{"uuid":"$uuid"}',
    );

    final errors = await HmsSyncService(db, api).syncPending();

    expect(errors, isEmpty);
    expect(api.calls, ['POST /api/ipd/admissions']);
    expect(await db.hmsDao.getPendingSyncCount(), 0);
  });

  test(
      'uncertain admission is acknowledged before queued cancellation and has no bed PUT',
      () async {
    const uuid = '5fe8dfee-5e11-4c5e-8842-5c41a6d6df63';
    await db.hmsDao.enqueueSyncOperation(
        operationId: uuid,
        resourceType: 'admission',
        method: 'POST',
        path: '/api/ipd/admissions',
        payloadJson: jsonEncode({
          'uuid': uuid,
          'patientUuid': 'p',
          'visitUuid': 'v',
          'bedNo': 'A-1',
          'wardName': 'General',
          'admitDate': '2026-11-28T00:00:00Z',
          'reason': 'Observation',
        }));
    await db.hmsDao.markSyncOperationFailed(uuid, 'uncertain delivery');
    await db.customStatement(
        "UPDATE sync_outbox SET status='pending' WHERE operation_id='$uuid'");
    await db.hmsDao.enqueueSyncOperation(
        operationId: 'ipd-cancel-$uuid',
        resourceType: 'ipd-cancel',
        method: 'POST',
        path: '/api/ipd/admissions/$uuid/cancel',
        payloadJson: '{"reason":"Entered in error"}');

    final errors = await HmsSyncService(db, api).syncPending();
    expect(errors, isEmpty);
    expect(api.calls,
        ['POST /api/ipd/admissions', 'POST /api/ipd/admissions/$uuid/cancel']);
    expect(await db.hmsDao.getSyncOperationStatus(uuid), 'completed');
    expect(await db.hmsDao.getSyncOperationStatus('ipd-cancel-$uuid'),
        'completed');
    expect(await db.hmsDao.getPendingSyncCount(), 0);
  });

  test(
      'cancellation API connection failure retains local cancelled row and pending retry',
      () async {
    await db.customStatement('''
      INSERT INTO ipd_admissions (
        uuid, hospital_key, visit_uuid, patient_name, uhid, ward, bed_no, doctor_name,
        admit_date, days, diagnosis, status, deposit_paise, notes_json,
        medications_json, created_at
      ) VALUES (
        'admission-1', 'uuid:11111111-1111-4111-8111-111111111111',
        'visit-1', 'Local Patient', 'UHID-1', 'General', 'A-1', 'Doctor',
        '2026-11-28', 1, 'Observation', 'Admitted',
        0, '[]', '[]', '2026-11-28T00:00:00Z'
      )
    ''');
    final local = (await db.hmsDao.getAllIpdAdmissions()).single;
    await db.hmsDao.cancelIpdAdmission(
        admission: local,
        reason: 'Entered in error',
        actor: 'admin',
        remoteSession: true);
    final errors = await HmsSyncService(db, _CancelOfflineApi()).syncPending();
    expect(errors, isNotEmpty);
    expect(
        (await db.hmsDao.getIpdAdmissionById(local.id))?.status, 'CANCELLED');
    expect(await db.hmsDao.getSyncOperationStatus('ipd-cancel-admission-1'),
        'pending');

    final retryErrors = await HmsSyncService(db, api).syncPending();
    expect(retryErrors, isEmpty);
    expect(api.calls, ['POST /api/ipd/admissions/admission-1/cancel']);
    expect(await db.hmsDao.getSyncOperationStatus('ipd-cancel-admission-1'),
        'completed');
  });

  test(
      'IPD care operations run only after visit and admission acknowledgements',
      () async {
    const visitUuid = 'e1b54389-681d-40a4-bfad-1042f8d61e00';
    const admissionUuid = '38a91054-3c49-41b7-83ed-71fd76699d80';
    const noteUuid = 'a25bd814-d554-4835-b7d9-09c3cce677d9';
    await db.hmsDao.enqueueSyncOperation(
      operationId: noteUuid,
      resourceType: 'ipd-nursing-note',
      method: 'POST',
      path: '/api/ipd/admissions/$admissionUuid/nursing-notes',
      payloadJson: jsonEncode({'uuid': noteUuid, 'note': 'Stable'}),
    );
    await db.hmsDao.enqueueSyncOperation(
      operationId: admissionUuid,
      resourceType: 'admission',
      method: 'POST',
      path: '/api/ipd/admissions',
      payloadJson: jsonEncode({
        'uuid': admissionUuid,
        'patientUuid': 'patient-uuid',
        'visitUuid': visitUuid,
        'bedNo': 'A-1',
        'wardName': 'General',
        'admitDate': '2026-11-28T00:00:00Z',
        'reason': 'Observation',
      }),
    );
    await db.hmsDao.enqueueSyncOperation(
      operationId: visitUuid,
      resourceType: 'visit',
      method: 'POST',
      path: '/api/visits',
      payloadJson: jsonEncode({'uuid': visitUuid}),
    );

    final errors = await HmsSyncService(db, api).syncPending();

    expect(errors, isEmpty);
    expect(api.calls, [
      'POST /api/visits',
      'POST /api/ipd/admissions',
      'POST /api/ipd/admissions/$admissionUuid/nursing-notes',
    ]);
    expect(await db.hmsDao.getPendingSyncCount(), 0);
  });

  test('IPD admission remains locally stored when the API is unavailable',
      () async {
    await db.customStatement('''
      INSERT INTO beds (hospital_key, bed_no, ward, bed_type, tariff_paise, status)
      VALUES ('uuid:11111111-1111-4111-8111-111111111111',
        'IPD-OFFLINE-1', 'Offline Ward', 'general', 0, 'available')
    ''');
    final available = (await db.hmsDao.getAllBeds())
        .singleWhere((bed) => bed.bedNo == 'IPD-OFFLINE-1');
    final uuid = 'offline-ipd-${DateTime.now().microsecondsSinceEpoch}';
    await db.hmsDao.insertIpdAdmission(IpdAdmissionModel(
      id: 0,
      uuid: uuid,
      visitUuid: 'offline-visit-uuid',
      patientName: 'Offline Patient',
      uhid: 'OFFLINE-1',
      ward: available.ward,
      bedNo: available.bedNo,
      doctorName: 'Local Doctor',
      admitDate: '28/11/2026',
      days: 1,
      diagnosis: 'Observation',
      status: 'Admitted',
      depositPaise: 5000,
      notes: const [],
      medications: const [],
    ));
    await db.hmsDao.enqueueSyncOperation(
      operationId: uuid,
      resourceType: 'admission',
      method: 'POST',
      path: '/api/ipd/admissions',
      payloadJson: jsonEncode({'uuid': uuid}),
    );

    final errors = await HmsSyncService(db, _OfflineApi()).syncPending();
    final saved = (await db.hmsDao.getAllIpdAdmissions())
        .where((admission) => admission.uuid == uuid)
        .single;

    expect(errors, isNotEmpty);
    expect(saved.patientName, 'Offline Patient');
    expect(saved.status, 'Admitted');
    final pending = await db.hmsDao.getPendingSyncOperations();
    expect(
        pending.any((operation) => operation['operation_id'] == uuid), isTrue);
  });
}
