import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/tables/patient_allergies_table.dart';
import 'package:hospital_management/data/database/tables/patients_table.dart';

void main() {
  late AppDatabase db;

  const hospitalA = 100;
  const hospitalB = 200;
  const now = '2026-12-03T10:00:00.000Z';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> addPatient({
    required int hospitalId,
    required String uuid,
    required String uhid,
    required String name,
    String? phone,
  }) {
    return db.patientsDao.insertPatient(
      PatientsCompanion(
        hospitalId: Value(hospitalId),
        uuid: Value(uuid),
        uhid: Value(uhid),
        name: Value(name),
        phone: Value(phone),
        createdAt: const Value(now),
        updatedAt: const Value(now),
      ),
      hospitalId: hospitalId,
    );
  }

  Future<int> addAllergy({
    required int patientId,
    required String allergen,
  }) {
    return db.patientsDao.insertAllergy(
      PatientAllergiesCompanion(
        patientId: Value(patientId),
        allergen: Value(allergen),
        reaction: const Value('Rash'),
        severity: const Value('MILD'),
        createdAt: const Value(now),
      ),
      hospitalId: hospitalB,
    );
  }

  group('PatientsDao hospital isolation', () {
    late int patientAId;
    late int patientBId;

    setUp(() async {
      patientAId = await addPatient(
        hospitalId: hospitalA,
        uuid: '11111111-1111-4111-8111-111111111111',
        uhid: 'A-UHID-001',
        name: 'Hospital A Patient',
        phone: '9000000001',
      );

      patientBId = await addPatient(
        hospitalId: hospitalB,
        uuid: '22222222-2222-4222-8222-222222222222',
        uhid: 'B-UHID-001',
        name: 'Hospital B Patient',
        phone: '9000000002',
      );
    });

    test('getAllPatients returns only records for the requested hospital',
        () async {
      final patientsA = await db.patientsDao.getAllPatients(
        hospitalId: hospitalA,
      );
      final patientsB = await db.patientsDao.getAllPatients(
        hospitalId: hospitalB,
      );

      expect(patientsA.map((patient) => patient.id), [patientAId]);
      expect(patientsB.map((patient) => patient.id), [patientBId]);
    });

    test('searchPatients does not return another hospital patient', () async {
      final resultsA = await db.patientsDao.searchPatients(
        'Patient',
        hospitalId: hospitalA,
      );
      final resultsB = await db.patientsDao.searchPatients(
        'Patient',
        hospitalId: hospitalB,
      );

      expect(resultsA.map((patient) => patient.id), [patientAId]);
      expect(resultsB.map((patient) => patient.id), [patientBId]);
    });

    test('find methods cannot read another hospital patient', () async {
      expect(
        await db.patientsDao.findPatientById(
          patientBId,
          hospitalId: hospitalA,
        ),
        isNull,
      );

      expect(
        await db.patientsDao.findPatientByUhid(
          'B-UHID-001',
          hospitalId: hospitalA,
        ),
        isNull,
      );

      expect(
        await db.patientsDao.findPatientByPhone(
          '9000000002',
          hospitalId: hospitalA,
        ),
        isNull,
      );
    });

    test('updatePatient cannot modify a patient owned by another hospital',
        () async {
      final changed = await db.patientsDao.updatePatient(
        PatientsCompanion(
          id: Value(patientBId),
          hospitalId: const Value(hospitalA),
          name: const Value('Modified by Hospital A'),
        ),
        hospitalId: hospitalA,
      );

      final patientB = await db.patientsDao.findPatientById(
        patientBId,
        hospitalId: hospitalB,
      );

      expect(changed, isFalse);
      expect(patientB?.name, 'Hospital B Patient');
      expect(patientB?.hospitalId, hospitalB);
    });

    test('softDeletePatient cannot delete another hospital patient', () async {
      await db.patientsDao.softDeletePatient(
        patientBId,
        hospitalId: hospitalA,
      );

      final patientB = await db.patientsDao.findPatientById(
        patientBId,
        hospitalId: hospitalB,
      );

      expect(patientB, isNotNull);
      expect(patientB?.isDeleted, isFalse);
    });

    test('insertPatient rejects a hospitalId mismatch', () async {
      expect(
        () => db.patientsDao.insertPatient(
          PatientsCompanion(
            hospitalId: const Value(hospitalB),
            uuid: const Value('33333333-3333-4333-8333-333333333333'),
            uhid: const Value('B-UHID-002'),
            name: const Value('Wrong Hospital Insert'),
            createdAt: const Value(now),
            updatedAt: const Value(now),
          ),
          hospitalId: hospitalA,
        ),
        throwsArgumentError,
      );
    });

    test('allergy reads are restricted to the owning hospital', () async {
      await addAllergy(
        patientId: patientBId,
        allergen: 'Peanuts',
      );

      final allergiesA = await db.patientsDao.getAllergiesForPatient(
        patientBId,
        hospitalId: hospitalA,
      );
      final allergiesB = await db.patientsDao.getAllergiesForPatient(
        patientBId,
        hospitalId: hospitalB,
      );

      expect(allergiesA, isEmpty);
      expect(allergiesB, hasLength(1));
      expect(allergiesB.single.allergen, 'Peanuts');
    });

    test('adding an allergy to another hospital patient is rejected', () async {
      expect(
        db.patientsDao.insertAllergy(
          PatientAllergiesCompanion(
            patientId: Value(patientBId),
            allergen: const Value('Dust'),
            reaction: const Value('Sneezing'),
            severity: const Value('MILD'),
            createdAt: const Value(now),
          ),
          hospitalId: hospitalA,
        ),
        throwsA(isA<StateError>()),
      );

      final allergiesB = await db.patientsDao.getAllergiesForPatient(
        patientBId,
        hospitalId: hospitalB,
      );

      expect(allergiesB, isEmpty);
    });

    test('deleting an allergy from another hospital does not remove it',
        () async {
      final allergyId = await addAllergy(
        patientId: patientBId,
        allergen: 'Shellfish',
      );

      await db.patientsDao.deleteAllergy(
        allergyId,
        hospitalId: hospitalA,
      );

      final allergiesB = await db.patientsDao.getAllergiesForPatient(
        patientBId,
        hospitalId: hospitalB,
      );

      expect(allergiesB, hasLength(1));
      expect(allergiesB.single.id, allergyId);
    });
  });
}
