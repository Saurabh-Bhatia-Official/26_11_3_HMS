import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    db.activeHospitalKeyResolver = () => 'uuid:11111111-1111-4111-8111-111111111111';
    await db.open();
    await db.customStatement('''CREATE TABLE IF NOT EXISTS sync_outbox (
      operation_id TEXT PRIMARY KEY, resource_type TEXT NOT NULL, method TEXT NOT NULL,
      path TEXT NOT NULL, payload_json TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
      attempts INTEGER NOT NULL DEFAULT 0, created_at TEXT, completed_at TEXT, last_error TEXT
    )''');
    await db.customStatement('''CREATE TABLE IF NOT EXISTS beds (
      id INTEGER PRIMARY KEY, bed_no TEXT UNIQUE, ward TEXT, bed_type TEXT,
      tariff_paise INTEGER, status TEXT, patient_name TEXT, uhid TEXT, created_at TEXT
    )''');
    await db.customStatement('''
      INSERT INTO ipd_admissions (
        uuid, hospital_key, patient_name, uhid, ward, bed_no, doctor_name, admit_date,
        status, diagnosis
      ) VALUES ('admission-1', 'uuid:11111111-1111-4111-8111-111111111111',
        'Test Patient', 'UHID-1', 'General', 'B-1', 'Dr Test', '2026-11-28',
        'Discharged', 'Stable')
    ''');
  });

  tearDown(() async => db.close());

  test('fresh schema creates nullable discharge JSON column', () async {
    final columns = await db.customSelect('PRAGMA table_info(ipd_admissions)').get();
    final discharge = columns.singleWhere(
      (column) => column.data['name'] == 'discharge_info_json',
    );
    expect(discharge.data['type'], 'TEXT');
    expect(discharge.data['notnull'], 0);
    expect(db.schemaVersion, greaterThanOrEqualTo(4));
  });

  test('additive table upgrade preserves existing admission data', () async {
    await db.customStatement(
      'ALTER TABLE ipd_admissions DROP COLUMN discharge_info_json',
    );

    await db.hmsDao.initTablesAndSeed();

    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    expect(admission.uuid, 'admission-1');
    expect(admission.patientName, 'Test Patient');
    expect(admission.diagnosis, 'Stable');
    final columns = await db.customSelect('PRAGMA table_info(ipd_admissions)').get();
    expect(columns.any((column) =>
        column.data['name'] == 'discharge_info_json'), isTrue);
  });

  test('partial response preserves local values and merges non-null fields', () async {
    await db.hmsDao.mergeRemoteIpdDischarge('admission-1', {
      'dischargeDate': '2026-11-27T10:00:00Z',
      'disposition': 'Home',
      'followUp': 'Review in one week',
      'summary': 'Existing physician summary',
    });

    await db.hmsDao.mergeRemoteIpdDischarge('admission-1', {
      'dischargeDate': null,
      'disposition': 'Home with support',
      'followUp': null,
    });

    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    expect(admission.dischargeInfo['dischargeDate'], '2026-11-27T10:00:00Z');
    expect(admission.dischargeInfo['disposition'], 'Home with support');
    expect(admission.dischargeInfo['followUp'], 'Review in one week');
    expect(admission.dischargeSummary, 'Existing physician summary');
  });

  test('nurse response persists only permitted discharge and medication data',
      () async {
    await db.hmsDao.mergeRemoteIpdDischarge(
      'admission-1',
      {
        'dischargeDate': '2026-11-27T10:00:00Z',
        'disposition': 'Home',
        'followUp': 'Review in one week',
        'summary': 'Restricted physician summary',
        'dischargedBy': 99,
      },
      treatments: [
        {'recordType': 'MEDICATION', 'details': 'Take medicine'},
        {'recordType': 'PROCEDURE', 'details': 'Restricted procedure'},
      ],
      nurse: true,
    );

    final rows = await db.customSelect(
      'SELECT discharge_info_json FROM ipd_admissions WHERE uuid = ?',
      variables: [Variable.withString('admission-1')],
    ).get();
    final saved = jsonDecode(rows.single.data['discharge_info_json'] as String)
        as Map<String, dynamic>;
    expect(saved.keys, containsAll(['dischargeDate', 'disposition', 'followUp']));
    expect(saved.containsKey('summary'), isFalse);
    expect(saved.containsKey('dischargedBy'), isFalse);
    expect(saved['treatments'], [
      {'recordType': 'MEDICATION', 'details': 'Take medicine'},
    ]);

    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    expect(admission.dischargeDate, '2026-11-27T10:00:00Z');
    expect(admission.dischargeSummary, isEmpty);
  });

  test('authorized doctor response retains complete compatible discharge data',
      () async {
    await db.hmsDao.mergeRemoteIpdDischarge(
      'admission-1',
      {
        'uuid': 'discharge-1',
        'dischargeDate': '2026-11-27T10:00:00Z',
        'disposition': 'Home',
        'followUp': 'Review in one week',
        'summary': 'Physician summary',
        'dischargedBy': 99,
      },
      treatments: [
        {'recordType': 'PROCEDURE', 'details': 'Procedure'},
      ],
    );

    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    expect(admission.dischargeSummary, 'Physician summary');
    expect(admission.dischargeInfo['dischargedBy'], 99);
    expect(admission.dischargeInfo['treatments'], [
      {'recordType': 'PROCEDURE', 'details': 'Procedure'},
    ]);
  });

  test('nurse read projection filters previously cached restricted fields',
      () async {
    await db.hmsDao.mergeRemoteIpdDischarge(
      'admission-1',
      {
        'dischargeDate': '2026-11-27T10:00:00Z',
        'disposition': 'Home',
        'followUp': 'Review in one week',
        'summary': 'Previously cached physician summary',
        'dischargedBy': 99,
      },
      treatments: [
        {'recordType': 'MEDICATION', 'details': 'Permitted medicine'},
        {'recordType': 'PROCEDURE', 'details': 'Restricted care'},
      ],
    );

    final full = (await db.hmsDao.getAllIpdAdmissions()).single;
    final nurseView = full.nurseSafeView();

    expect(full.dischargeSummary, 'Previously cached physician summary');
    expect(nurseView.dischargeSummary, isEmpty);
    expect(nurseView.dischargeInfo.keys,
        containsAll(['dischargeDate', 'disposition', 'followUp', 'treatments']));
    expect(nurseView.dischargeInfo.containsKey('summary'), isFalse);
    expect(nurseView.dischargeInfo.containsKey('dischargedBy'), isFalse);
    expect(nurseView.dischargeInfo['treatments'], [
      {'recordType': 'MEDICATION', 'details': 'Permitted medicine'},
    ]);
  });

  test('offline local detail and pending sync operation survive remote merge',
      () async {
    await db.hmsDao.enqueueSyncOperation(
      operationId: 'pending-discharge',
      resourceType: 'ipd-discharge',
      method: 'POST',
      path: '/api/ipd/admissions/admission-1/discharge',
      payloadJson: '{"uuid":"pending-discharge"}',
    );
    await db.hmsDao.mergeRemoteIpdDischarge(
      'admission-1',
      {'dischargeDate': '2026-11-27T10:00:00Z'},
    );

    final detail = await db.hmsDao.getIpdAdmissionById(1);
    expect(detail?.patientName, 'Test Patient');
    expect(detail?.dischargeDate, '2026-11-27T10:00:00Z');
    expect(await db.hmsDao.getPendingSyncOperations(), hasLength(1));
  });

  test('definitely unsent admission is retained and pending create/care are terminally suppressed', () async {
    await db.customStatement("UPDATE ipd_admissions SET status='Admitted' WHERE uuid='admission-1'");
    await db.customStatement("INSERT INTO beds(hospital_key,bed_no,ward,bed_type,status,patient_name,uhid) VALUES('uuid:11111111-1111-4111-8111-111111111111','B-1','General','GEN','Occupied','Test Patient','UHID-1')");
    await db.hmsDao.enqueueSyncOperation(operationId: 'admission-1', resourceType: 'admission',
      method: 'POST', path: '/api/ipd/admissions', payloadJson: '{"uuid":"admission-1"}');
    await db.hmsDao.enqueueSyncOperation(operationId: 'care-1', resourceType: 'ipd-treatment',
      method: 'POST', path: '/api/ipd/admissions/admission-1/treatments', payloadJson: '{}');
    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    await db.hmsDao.cancelIpdAdmission(admission: admission, reason: 'Entered in error', actor: 'admin', remoteSession: true);

    final saved = await db.hmsDao.getIpdAdmissionById(admission.id);
    expect(saved?.status, 'CANCELLED');
    expect(await db.hmsDao.getSyncOperationStatus('admission-1'), 'cancelled');
    expect(await db.hmsDao.getSyncOperationStatus('care-1'), 'cancelled');
    expect(await db.hmsDao.getPendingSyncOperations(), isEmpty);
    final bed = await db.customSelect("SELECT status FROM beds WHERE bed_no='B-1'").getSingle();
    expect(bed.data['status'], 'Available');
    final audit = await db.customSelect("SELECT count(*) AS n FROM audit_logs WHERE action='CANCEL'").getSingleOrNull();
    expect(audit?.data['n'], 1);
  });

  test('delivery-uncertain create is retained and cancellation queues behind stable admission UUID', () async {
    await db.customStatement("UPDATE ipd_admissions SET status='Admitted' WHERE uuid='admission-1'");
    await db.hmsDao.enqueueSyncOperation(operationId: 'admission-1', resourceType: 'admission',
      method: 'POST', path: '/api/ipd/admissions', payloadJson: '{"uuid":"admission-1"}');
    await db.hmsDao.markSyncOperationFailed('admission-1', 'connection dropped after send');
    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    await db.hmsDao.cancelIpdAdmission(admission: admission, reason: 'Entered in error', actor: 'admin', remoteSession: true);
    expect(await db.hmsDao.getSyncOperationStatus('admission-1'), 'pending');
    expect(await db.hmsDao.getSyncOperationStatus('ipd-cancel-admission-1'), 'pending');
    final pending = await db.hmsDao.getPendingSyncOperations();
    expect(pending.map((op) => op['resource_type']), containsAll(['admission', 'ipd-cancel']));
    final cancel = pending.singleWhere((op) => op['resource_type'] == 'ipd-cancel');
    expect(cancel['path'], '/api/ipd/admissions/admission-1/cancel');
    expect(cancel['payload_json'], '{"reason":"Entered in error"}');
  });

  test('attempted care delivery blocks local cancellation until server state is reconciled', () async {
    await db.customStatement("UPDATE ipd_admissions SET status='Admitted' WHERE uuid='admission-1'");
    await db.hmsDao.enqueueSyncOperation(operationId: 'care-uncertain', resourceType: 'ipd-treatment',
      method: 'POST', path: '/api/ipd/admissions/admission-1/treatments', payloadJson: '{}');
    await db.hmsDao.markSyncOperationFailed('care-uncertain', 'uncertain delivery');
    final admission = (await db.hmsDao.getAllIpdAdmissions()).single;
    await expectLater(
      db.hmsDao.cancelIpdAdmission(admission: admission, reason: 'Entered in error', actor: 'admin', remoteSession: true),
      throwsStateError,
    );
    expect((await db.hmsDao.getIpdAdmissionById(admission.id))?.status, 'Admitted');
    expect(await db.hmsDao.getSyncOperationStatus('care-uncertain'), 'failed');
  });

  test('server cancellation updates historical local row and stale active response cannot resurrect it', () async {
    await db.customStatement("UPDATE ipd_admissions SET status='CANCELLED', diagnosis='Local history' WHERE uuid='admission-1'");
    await db.hmsDao.insertRemoteIpdAdmission({
      'uuid': 'admission-1', 'status': 'ADMITTED', 'patientName': 'Remote Name',
      'uhid': 'REMOTE-UHID', 'reason': 'Stale active response',
      'bed': {'bedNo': 'B-1', 'wardName': 'General'},
    });
    var saved = (await db.hmsDao.getAllIpdAdmissions()).single;
    expect(saved.status, 'CANCELLED');
    expect(saved.patientName, 'Test Patient');
    expect(saved.diagnosis, 'Local history');

    await db.hmsDao.insertRemoteIpdAdmission({
      'uuid': 'admission-1', 'status': 'CANCELLED', 'patientName': 'Test Patient',
      'uhid': 'UHID-1', 'reason': 'Server cancellation',
      'bed': {'bedNo': 'B-1', 'wardName': 'General'},
    });
    saved = (await db.hmsDao.getAllIpdAdmissions()).single;
    expect(saved.status, 'CANCELLED');
    expect(saved.diagnosis, 'Local history');
  });
}
