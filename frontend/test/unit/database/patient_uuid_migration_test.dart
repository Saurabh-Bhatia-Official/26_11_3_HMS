import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';

void main() {
  late Directory tempDirectory;
  late String databasePath;

  const duplicateUuid = '11111111-1111-4111-8111-111111111111';
  const uniqueUuid = '22222222-2222-4222-8222-222222222222';
  const createdAt = '2026-12-03T10:00:00.000Z';

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'patient_uuid_migration_test_',
    );
    databasePath = '${tempDirectory.path}${Platform.pathSeparator}test.sqlite';
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<AppDatabase> createVersionFiveDatabase() async {
    final database = AppDatabase.forTestingAtVersion(
      NativeDatabase(File(databasePath)),
      5,
    );
    // This first query creates the schema using the version-5 test setting.
    await database.customSelect('SELECT 1').get();
    return database;
  }

  Future<AppDatabase> openVersionSixDatabase() async {
    final database = AppDatabase.forTesting(
      NativeDatabase(File(databasePath)),
    );
    // This query runs the real v5 -> v6 MigrationStrategy upgrade.
    await database.customSelect('SELECT 1').get();
    return database;
  }

  Future<void> insertLegacyPatient(
    AppDatabase database, {
    required int hospitalId,
    required String uuid,
    required String uhid,
    required String name,
  }) {
    return database.customStatement(
      '''
      INSERT INTO patients (
        hospital_id, uuid, uhid, name, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?)
      ''',
      [hospitalId, uuid, uhid, name, createdAt, createdAt],
    );
  }

  group('Patient UUID uniqueness migration v5 -> v6', () {
    test('creates a global unique index when no legacy duplicates exist',
        () async {
      final versionFive = await createVersionFiveDatabase();
      await insertLegacyPatient(
        versionFive,
        hospitalId: 100,
        uuid: duplicateUuid,
        uhid: 'HOSP-A-001',
        name: 'Hospital A Patient',
      );
      await versionFive.close();

      final versionSix = await openVersionSixDatabase();
      addTearDown(versionSix.close);

      final indexes = await versionSix
          .customSelect(
            "SELECT name FROM sqlite_master "
            "WHERE type = 'index' AND name = 'idx_patients_uuid_unique'",
          )
          .get();

      expect(indexes, hasLength(1));

      await expectLater(
        insertLegacyPatient(
          versionSix,
          hospitalId: 200,
          uuid: duplicateUuid,
          uhid: 'HOSP-B-001',
          name: 'Duplicate UUID Patient',
        ),
        throwsA(isA<Exception>()),
      );

      final patientCount = await versionSix
          .customSelect(
            'SELECT COUNT(*) AS count FROM patients',
          )
          .getSingle();
      expect(patientCount.read<int>('count'), 1);
    });

    test('preserves legacy duplicates and blocks new duplicate inserts',
        () async {
      final versionFive = await createVersionFiveDatabase();
      await insertLegacyPatient(
        versionFive,
        hospitalId: 100,
        uuid: duplicateUuid,
        uhid: 'HOSP-A-001',
        name: 'Hospital A Patient',
      );
      await insertLegacyPatient(
        versionFive,
        hospitalId: 200,
        uuid: duplicateUuid,
        uhid: 'HOSP-B-001',
        name: 'Hospital B Patient',
      );
      await versionFive.close();

      final versionSix = await openVersionSixDatabase();
      addTearDown(versionSix.close);

      final legacyRows = await versionSix.customSelect(
        'SELECT hospital_id, uhid, name FROM patients '
        'WHERE uuid = ? ORDER BY hospital_id',
        variables: [const Variable<String>(duplicateUuid)],
      ).get();

      expect(legacyRows, hasLength(2));
      expect(legacyRows.map((row) => row.read<int>('hospital_id')), [100, 200]);
      expect(legacyRows.map((row) => row.read<String>('uhid')),
          ['HOSP-A-001', 'HOSP-B-001']);

      final uniqueIndex = await versionSix
          .customSelect(
            "SELECT name FROM sqlite_master "
            "WHERE type = 'index' AND name = 'idx_patients_uuid_unique'",
          )
          .get();
      expect(uniqueIndex, isEmpty);

      final insertTrigger = await versionSix
          .customSelect(
            "SELECT name FROM sqlite_master "
            "WHERE type = 'trigger' "
            "AND name = 'patients_uuid_unique_insert'",
          )
          .get();
      expect(insertTrigger, hasLength(1));

      await expectLater(
        insertLegacyPatient(
          versionSix,
          hospitalId: 300,
          uuid: duplicateUuid,
          uhid: 'HOSP-C-001',
          name: 'New Duplicate UUID Patient',
        ),
        throwsA(isA<Exception>()),
      );

      final finalCount = await versionSix
          .customSelect(
            'SELECT COUNT(*) AS count FROM patients',
          )
          .getSingle();
      expect(finalCount.read<int>('count'), 2);
    });

    test('allows a different UUID while legacy duplicates remain', () async {
      final versionFive = await createVersionFiveDatabase();
      await insertLegacyPatient(
        versionFive,
        hospitalId: 100,
        uuid: duplicateUuid,
        uhid: 'HOSP-A-001',
        name: 'Hospital A Patient',
      );
      await insertLegacyPatient(
        versionFive,
        hospitalId: 200,
        uuid: duplicateUuid,
        uhid: 'HOSP-B-001',
        name: 'Hospital B Patient',
      );
      await versionFive.close();

      final versionSix = await openVersionSixDatabase();
      addTearDown(versionSix.close);

      await insertLegacyPatient(
        versionSix,
        hospitalId: 300,
        uuid: uniqueUuid,
        uhid: 'HOSP-C-001',
        name: 'Different UUID Patient',
      );

      final patientCount = await versionSix
          .customSelect(
            'SELECT COUNT(*) AS count FROM patients',
          )
          .getSingle();
      expect(patientCount.read<int>('count'), 3);
    });
  });
}
