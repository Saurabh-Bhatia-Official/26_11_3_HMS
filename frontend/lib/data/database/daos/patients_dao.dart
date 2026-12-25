import 'package:drift/drift.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/tables/patient_allergies_table.dart';
import 'package:hospital_management/data/database/tables/patients_table.dart';

part 'patients_dao.g.dart';

@DriftAccessor(tables: [Patients, PatientAllergies])
class PatientsDao extends DatabaseAccessor<AppDatabase>
    with _$PatientsDaoMixin {
  PatientsDao(super.db);

  String _requireHospitalKey([String? explicitKey]) =>
      TenantScope.requireScopedHospitalKey(
        explicitKey ?? db.activeHospitalKey,
      );

  // ── Patients ──────────────────────────────────────────────────────────────

  Future<int> insertPatient(
    PatientsCompanion companion, {
    String? hospitalKey,
  }) {
    final companionKey =
        companion.hospitalKey.present ? companion.hospitalKey.value : null;
    if (hospitalKey != null &&
        companionKey != null &&
        hospitalKey.trim() != companionKey.trim()) {
      throw const TenantContextException(
        'Mismatched hospitalKey on PatientsCompanion insert.',
      );
    }
    final key = _requireHospitalKey(hospitalKey ?? companionKey);
    final scoped = companion.copyWith(hospitalKey: Value(key));
    return into(patients).insert(scoped);
  }

  Future<bool> updatePatient(
    PatientsCompanion companion, {
    String? hospitalKey,
  }) async {
    final companionKey =
        companion.hospitalKey.present ? companion.hospitalKey.value : null;
    if (hospitalKey != null &&
        companionKey != null &&
        hospitalKey.trim() != companionKey.trim()) {
      throw const TenantContextException(
        'Mismatched hospitalKey on PatientsCompanion update.',
      );
    }
    final key = _requireHospitalKey(hospitalKey ?? companionKey);
    if (!companion.id.present) {
      throw ArgumentError('Patient id is required for updatePatient.');
    }
    final id = companion.id.value;
    final scoped = companion.copyWith(hospitalKey: Value(key));
    final updated = await (update(patients)
          ..where((t) => t.id.equals(id) & t.hospitalKey.equals(key)))
        .write(scoped);
    return updated > 0;
  }

  Future<void> softDeletePatient(int id, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    await (update(patients)
          ..where((t) => t.id.equals(id) & t.hospitalKey.equals(key)))
        .write(
      PatientsCompanion(
        isDeleted: const Value(true),
        updatedAt: Value(DateTime.now().toIso8601String()),
      ),
    );
  }

  Future<PatientRow?> findPatientById(int id, {String? hospitalKey}) {
    final key = _requireHospitalKey(hospitalKey);
    return (select(patients)
          ..where(
            (t) =>
                t.id.equals(id) &
                t.hospitalKey.equals(key) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
  }

  Future<PatientRow?> findPatientByUhid(
    String uhid, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final direct = await (select(patients)
          ..where(
            (t) =>
                t.uhid.equals(uhid) &
                t.hospitalKey.equals(key) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
    if (direct != null) return direct;
    final stateRows = await customSelect(
      'SELECT patient_uuid FROM patient_sync_states '
      'WHERE canonical_uhid = ? AND hospital_key = ? LIMIT 1',
      variables: [Variable<String>(uhid), Variable<String>(key)],
    ).get();
    if (stateRows.isEmpty) return null;
    final uuid = stateRows.first.read<String?>('patient_uuid');
    if (uuid == null || uuid.isEmpty) return null;
    return findPatientByUuid(uuid, hospitalKey: key);
  }

  Future<PatientRow?> findPatientByUuid(String uuid, {String? hospitalKey}) {
    final key = _requireHospitalKey(hospitalKey);
    return (select(patients)
          ..where(
            (t) =>
                t.uuid.equals(uuid) &
                t.hospitalKey.equals(key) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
  }

  Future<List<PatientRow>> searchPatients(
    String query, {
    int limit = 20,
    int offset = 0,
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return getAllPatients(limit: limit, offset: offset, hospitalKey: key);
    }
    final pattern = '%${trimmed.toLowerCase()}%';
    final rows = await customSelect(
      'SELECT p.* FROM patients p '
      'LEFT JOIN patient_sync_states s '
      '  ON s.patient_uuid = p.uuid AND s.hospital_key = p.hospital_key '
      'WHERE p.hospital_key = ? AND p.is_deleted = 0 AND ('
      "  LOWER(COALESCE(p.name, '')) LIKE ? "
      "  OR LOWER(COALESCE(p.uhid, '')) LIKE ? "
      "  OR LOWER(COALESCE(s.canonical_uhid, '')) LIKE ? "
      "  OR LOWER(COALESCE(p.phone, '')) LIKE ?"
      ') '
      'ORDER BY p.name ASC '
      'LIMIT ? OFFSET ?',
      variables: [
        Variable<String>(key),
        Variable<String>(pattern),
        Variable<String>(pattern),
        Variable<String>(pattern),
        Variable<String>(pattern),
        Variable<int>(limit),
        Variable<int>(offset),
      ],
      readsFrom: {patients},
    ).get();
    return rows.map((row) => patients.map(row.data)).toList();
  }

  Future<List<PatientRow>> getAllPatients({
    int limit = 50,
    int offset = 0,
    String? hospitalKey,
  }) {
    final key = _requireHospitalKey(hospitalKey);
    return (select(patients)
          ..where((t) => t.hospitalKey.equals(key) & t.isDeleted.equals(false))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
          ..limit(limit, offset: offset))
        .get();
  }

  Future<PatientRow?> findPatientByPhone(String phone, {String? hospitalKey}) {
    final key = _requireHospitalKey(hospitalKey);
    return (select(patients)
          ..where(
            (t) =>
                t.phone.equals(phone) &
                t.hospitalKey.equals(key) &
                t.isDeleted.equals(false),
          ))
        .getSingleOrNull();
  }

  // ── Allergies ─────────────────────────────────────────────────────────────

  Future<List<PatientAllergyRow>> getAllergiesForPatient(
    int patientId, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    final query = select(patientAllergies).join([
      innerJoin(
        patients,
        patients.id.equalsExp(patientAllergies.patientId),
      ),
    ])
      ..where(
        patientAllergies.patientId.equals(patientId) &
            patientAllergies.hospitalKey.equals(key) &
            patients.hospitalKey.equals(key) &
            patients.isDeleted.equals(false),
      )
      ..orderBy([OrderingTerm.asc(patientAllergies.allergen)]);

    final rows = await query.get();
    return rows.map((row) => row.readTable(patientAllergies)).toList();
  }

  Future<int> insertAllergy(
    PatientAllergiesCompanion companion, {
    String? hospitalKey,
  }) async {
    final key = _requireHospitalKey(hospitalKey);
    if (!companion.patientId.present) {
      throw ArgumentError('patientId is required for insertAllergy.');
    }
    final parent = await findPatientById(
      companion.patientId.value,
      hospitalKey: key,
    );
    if (parent == null) {
      throw const TenantContextException(
        'Cannot add allergy for a patient outside the active hospital.',
      );
    }
    return into(patientAllergies).insert(
      companion.copyWith(hospitalKey: Value(key)),
    );
  }

  Future<void> deleteAllergy(int allergyId, {String? hospitalKey}) async {
    final key = _requireHospitalKey(hospitalKey);
    await (delete(patientAllergies)
          ..where((t) => t.id.equals(allergyId) & t.hospitalKey.equals(key)))
        .go();
  }
}
