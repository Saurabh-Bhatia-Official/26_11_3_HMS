import 'package:drift/drift.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/tables/patient_allergies_table.dart';
import 'package:hospital_management/data/database/tables/patients_table.dart';

part 'patients_dao.g.dart';

@DriftAccessor(tables: [Patients, PatientAllergies])
class PatientsDao extends DatabaseAccessor<AppDatabase>
    with _$PatientsDaoMixin {
  PatientsDao(super.db);

  // Patients

  Future<int> insertPatient(
    PatientsCompanion companion, {
    required int hospitalId,
  }) {
    if (!companion.hospitalId.present ||
        companion.hospitalId.value != hospitalId) {
      throw ArgumentError(
        'Patient hospitalId must match the active hospital.',
      );
    }

    return into(patients).insert(companion);
  }

  Future<bool> updatePatient(
    PatientsCompanion companion, {
    required int hospitalId,
  }) async {
    if (!companion.id.present) return false;

    final id = companion.id.value;

    // Do not allow an update to move a patient to another hospital.
    final updateCompanion = companion.copyWith(
      id: const Value.absent(),
      hospitalId: const Value.absent(),
    );

    final changed = await (update(patients)
          ..where(
            (t) => t.id.equals(id) & t.hospitalId.equals(hospitalId),
          ))
        .write(updateCompanion);

    return changed > 0;
  }

  Future<void> softDeletePatient(
    int id, {
    required int hospitalId,
  }) async {
    await (update(patients)
          ..where(
            (t) => t.id.equals(id) & t.hospitalId.equals(hospitalId),
          ))
        .write(
      PatientsCompanion(
        isDeleted: const Value(true),
        updatedAt: Value(DateTime.now().toIso8601String()),
      ),
    );
  }

  Future<PatientRow?> findPatientById(
    int id, {
    required int hospitalId,
  }) {
    return (select(patients)
          ..where(
            (t) =>
                t.id.equals(id) &
                t.hospitalId.equals(hospitalId) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
  }

  Future<PatientRow?> findPatientByUhid(
    String uhid, {
    required int hospitalId,
  }) {
    return (select(patients)
          ..where(
            (t) =>
                t.uhid.equals(uhid) &
                t.hospitalId.equals(hospitalId) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
  }

  Future<List<PatientRow>> searchPatients(
    String query, {
    required int hospitalId,
    int limit = 20,
    int offset = 0,
  }) {
    final q = '%$query%';

    return (select(patients)
          ..where(
            (t) =>
                t.hospitalId.equals(hospitalId) &
                t.isDeleted.equals(false) &
                (t.name.like(q) | t.uhid.like(q) | t.phone.like(q)),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.name)])
          ..limit(limit, offset: offset))
        .get();
  }

  Future<List<PatientRow>> getAllPatients({
    required int hospitalId,
    int limit = 50,
    int offset = 0,
  }) {
    return (select(patients)
          ..where(
            (t) => t.hospitalId.equals(hospitalId) & t.isDeleted.equals(false),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
          ..limit(limit, offset: offset))
        .get();
  }

  Future<PatientRow?> findPatientByPhone(
    String phone, {
    required int hospitalId,
  }) {
    return (select(patients)
          ..where(
            (t) =>
                t.phone.equals(phone) &
                t.hospitalId.equals(hospitalId) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
  }

  // Allergies

  Future<List<PatientAllergyRow>> getAllergiesForPatient(
    int patientId, {
    required int hospitalId,
  }) async {
    final query = select(patientAllergies).join([
      innerJoin(
        patients,
        patients.id.equalsExp(patientAllergies.patientId),
      ),
    ])
      ..where(
        patientAllergies.patientId.equals(patientId) &
            patients.hospitalId.equals(hospitalId) &
            patients.isDeleted.equals(false),
      )
      ..orderBy([OrderingTerm.asc(patientAllergies.allergen)]);

    final rows = await query.get();

    return rows.map((row) => row.readTable(patientAllergies)).toList();
  }

  Future<int> insertAllergy(
    PatientAllergiesCompanion companion, {
    required int hospitalId,
  }) {
    if (!companion.patientId.present) {
      throw ArgumentError('Allergy must have a patientId.');
    }

    final patientId = companion.patientId.value;

    return transaction(() async {
      final patient = await findPatientById(
        patientId,
        hospitalId: hospitalId,
      );

      if (patient == null) {
        throw StateError(
          'Cannot add an allergy: patient does not belong to this hospital.',
        );
      }

      return into(patientAllergies).insert(companion);
    });
  }

  Future<void> deleteAllergy(
    int allergyId, {
    required int hospitalId,
  }) {
    return transaction(() async {
      final query = select(patientAllergies).join([
        innerJoin(
          patients,
          patients.id.equalsExp(patientAllergies.patientId),
        ),
      ])
        ..where(
          patientAllergies.id.equals(allergyId) &
              patients.hospitalId.equals(hospitalId),
        );

      final allergy = await query.getSingleOrNull();

      if (allergy == null) return;

      await (delete(patientAllergies)..where((t) => t.id.equals(allergyId)))
          .go();
    });
  }
}
