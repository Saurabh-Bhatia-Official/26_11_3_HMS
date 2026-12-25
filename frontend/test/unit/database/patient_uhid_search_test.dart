import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  const hospitalKeyA = 'uuid:11111111-1111-4111-8111-111111111111';
  const hospitalKeyB = 'uuid:22222222-2222-4222-8222-222222222222';
  const patientAUuid = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const patientBUuid = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const nowIso = '2026-12-25T00:00:00Z';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
  });

  tearDown(() async {
    await db.close();
  });

  test(
      'searchPatients matches partial/full canonical UHID, local UHID, name, and phone case-insensitively with whitespace tolerance and tenant isolation',
      () async {
    // Hospital A patient with provisional local UHID and server canonical UHID
    await db.patientsDao.insertPatient(
      const PatientsCompanion(
        uuid: Value(patientAUuid),
        hospitalKey: Value(hospitalKeyA),
        uhid: Value('UHID-0001'),
        name: Value('Aarav Sharma'),
        gender: Value('Male'),
        ageYears: Value(34),
        phone: Value('9876543210'),
        createdAt: Value(nowIso),
        updatedAt: Value(nowIso),
      ),
      hospitalKey: hospitalKeyA,
    );
    await db.patientSyncDao.acknowledge(
      operationId: 'op-a-1',
      patientUuid: patientAUuid,
      serverPatientId: 101,
      canonicalUhid: 'UHID-384920112233',
      serverVersion: 1,
      serverStatus: 'ACTIVE',
      updatedAt: nowIso,
      hospitalKey: hospitalKeyA,
    );

    // Hospital B patient with similar UHID prefix must NEVER leak into Hospital A
    await db.patientsDao.insertPatient(
      const PatientsCompanion(
        uuid: Value(patientBUuid),
        hospitalKey: Value(hospitalKeyB),
        uhid: Value('UHID-0002'),
        name: Value('Meera Nair'),
        gender: Value('Female'),
        ageYears: Value(29),
        phone: Value('9123456789'),
        createdAt: Value(nowIso),
        updatedAt: Value(nowIso),
      ),
      hospitalKey: hospitalKeyB,
    );
    await db.patientSyncDao.acknowledge(
      operationId: 'op-b-1',
      patientUuid: patientBUuid,
      serverPatientId: 202,
      canonicalUhid: 'UHID-399999999999',
      serverVersion: 1,
      serverStatus: 'ACTIVE',
      updatedAt: nowIso,
      hospitalKey: hospitalKeyB,
    );

    // Partial canonical UHID search
    final partialCanonical = await db.patientsDao.searchPatients(
      'UHID-3',
      hospitalKey: hospitalKeyA,
    );
    expect(partialCanonical.map((p) => p.uuid), equals([patientAUuid]));

    // Case-insensitive + whitespace-tolerant partial canonical UHID search
    final lowerWhitespace = await db.patientsDao.searchPatients(
      '  uhid-3849  ',
      hospitalKey: hospitalKeyA,
    );
    expect(lowerWhitespace.map((p) => p.uuid), equals([patientAUuid]));

    // Full canonical UHID search
    final fullCanonical = await db.patientsDao.searchPatients(
      'UHID-384920112233',
      hospitalKey: hospitalKeyA,
    );
    expect(fullCanonical.map((p) => p.uuid), equals([patientAUuid]));

    // Local provisional UHID search still works
    final localUhid = await db.patientsDao.searchPatients(
      'UHID-0001',
      hospitalKey: hospitalKeyA,
    );
    expect(localUhid.map((p) => p.uuid), equals([patientAUuid]));

    // Name search (case-insensitive & partial)
    final byName = await db.patientsDao.searchPatients(
      '  sharma ',
      hospitalKey: hospitalKeyA,
    );
    expect(byName.map((p) => p.uuid), equals([patientAUuid]));

    // Phone search (partial)
    final byPhone = await db.patientsDao.searchPatients(
      '654321',
      hospitalKey: hospitalKeyA,
    );
    expect(byPhone.map((p) => p.uuid), equals([patientAUuid]));

    // Non-matching UHID returns empty
    final noMatch = await db.patientsDao.searchPatients(
      'UHID-9999',
      hospitalKey: hospitalKeyA,
    );
    expect(noMatch, isEmpty);

    // Hospital B query never returns Hospital A's patient
    final hospitalBOnly = await db.patientsDao.searchPatients(
      'UHID-3',
      hospitalKey: hospitalKeyB,
    );
    expect(hospitalBOnly.map((p) => p.uuid), equals([patientBUuid]));
  });
}
