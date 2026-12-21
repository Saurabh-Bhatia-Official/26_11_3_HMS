import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:hospital_management/domain/entities/patient_allergy.dart';
import 'package:hospital_management/domain/repositories/patient_repository.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [PatientRepository].
class PatientRepositoryImpl implements PatientRepository {
  PatientRepositoryImpl(
    this._db, {
    String? hospitalKey,
    String? Function()? activeHospitalKeyResolver,
  })  : _explicitHospitalKey = hospitalKey,
        _activeHospitalKeyResolver = activeHospitalKeyResolver;

  final AppDatabase _db;
  final String? _explicitHospitalKey;
  final String? Function()? _activeHospitalKeyResolver;
  final _uuid = const Uuid();

  String _requireHospitalKey() {
    final key = _explicitHospitalKey ??
        _activeHospitalKeyResolver?.call() ??
        _db.activeHospitalKey;
    return TenantScope.requireScopedHospitalKey(key);
  }

  void _ensureHospitalStillActive(String capturedHospitalKey) {
    if (_explicitHospitalKey != null) {
      TenantScope.requireScopedHospitalKey(_explicitHospitalKey);
      return;
    }
    final current = _activeHospitalKeyResolver?.call() ?? _db.activeHospitalKey;
    if (current != capturedHospitalKey) {
      throw const TenantContextException(
        'Active hospital changed during patient repository operation.',
      );
    }
  }

  // ── Create / Update ───────────────────────────────────────────────────────

  @override
  Future<Patient> create(Patient patient) async {
    final hospitalKey = _requireHospitalKey();
    final now = DateTime.now().toIso8601String();
    final uuid = _isUuid(patient.uuid) ? patient.uuid : _uuid.v4();

    late final int id;
    late final String uhid;
    await _db.transaction(() async {
      _ensureHospitalStillActive(hospitalKey);
      uhid = await _generateUhidForHospital(hospitalKey);

      final companion = PatientsCompanion(
        hospitalKey: Value(hospitalKey),
        uuid: Value(uuid),
        uhid: Value(uhid),
        name: Value(patient.name),
        gender: Value(patient.gender),
        dob: Value(patient.dob?.toIso8601String()),
        ageYears: Value(patient.ageYears),
        phone: Value(patient.phone),
        altPhone: Value(patient.altPhone),
        email: Value(patient.email),
        address: Value(patient.address),
        city: Value(patient.city),
        state: Value(patient.state),
        pincode: Value(patient.pincode),
        bloodGroup: Value(patient.bloodGroup),
        emergencyContactName: Value(patient.emergencyContactName),
        emergencyContactPhone: Value(patient.emergencyContactPhone),
        idType: Value(patient.idType),
        idNumber: Value(patient.idNumber),
        photoPath: Value(patient.photoPath),
        isVip: Value(patient.isVip),
        notes: Value(patient.notes),
        createdAt: Value(now),
        updatedAt: Value(now),
        isDeleted: const Value(false),
      );

      _ensureHospitalStillActive(hospitalKey);
      id = await _db.patientsDao.insertPatient(
        companion,
        hospitalKey: hospitalKey,
      );
      await _enqueue(
        uuid,
        'CREATE',
        _patientPayload(patient, uuid),
        now,
        hospitalKey: hospitalKey,
      );
    });
    return patient.copyWith(
        id: id, uuid: uuid, uhid: uhid, createdAt: DateTime.parse(now));
  }

  @override
  Future<Patient> update(Patient patient) async {
    final hospitalKey = _requireHospitalKey();
    final now = DateTime.now().toIso8601String();

    final companion = PatientsCompanion(
      id: Value(patient.id),
      hospitalKey: Value(hospitalKey),
      uuid: Value(patient.uuid),
      uhid: Value(patient.uhid),
      name: Value(patient.name),
      gender: Value(patient.gender),
      dob: Value(patient.dob?.toIso8601String()),
      ageYears: Value(patient.ageYears),
      phone: Value(patient.phone),
      altPhone: Value(patient.altPhone),
      email: Value(patient.email),
      address: Value(patient.address),
      city: Value(patient.city),
      state: Value(patient.state),
      pincode: Value(patient.pincode),
      bloodGroup: Value(patient.bloodGroup),
      emergencyContactName: Value(patient.emergencyContactName),
      emergencyContactPhone: Value(patient.emergencyContactPhone),
      idType: Value(patient.idType),
      idNumber: Value(patient.idNumber),
      photoPath: Value(patient.photoPath),
      isVip: Value(patient.isVip),
      notes: Value(patient.notes),
      createdAt: Value(patient.createdAt.toIso8601String()),
      updatedAt: Value(now),
      isDeleted: Value(patient.isDeleted),
    );

    await _db.transaction(() async {
      _ensureHospitalStillActive(hospitalKey);
      final found = await _db.patientsDao.updatePatient(
        companion,
        hospitalKey: hospitalKey,
      );
      if (!found) throw StateError('Patient record no longer exists.');
      final version = await _db.patientSyncDao.serverVersion(
        patient.uuid,
        hospitalKey: hospitalKey,
      );
      _ensureHospitalStillActive(hospitalKey);
      await _enqueue(
        patient.uuid,
        'UPDATE',
        _patientPayload(patient, patient.uuid),
        now,
        baseVersion: version,
        hospitalKey: hospitalKey,
      );
    });
    return patient;
  }

  @override
  Future<void> softDelete(int id) async {
    final hospitalKey = _requireHospitalKey();
    final row = await _db.patientsDao.findPatientById(
      id,
      hospitalKey: hospitalKey,
    );
    if (row == null) return;
    final now = DateTime.now().toIso8601String();
    await _db.transaction(() async {
      _ensureHospitalStillActive(hospitalKey);
      await _db.patientsDao.softDeletePatient(id, hospitalKey: hospitalKey);
      final version = await _db.patientSyncDao.serverVersion(
        row.uuid,
        hospitalKey: hospitalKey,
      );
      await _enqueue(
        row.uuid,
        'ARCHIVE',
        const {},
        now,
        baseVersion: version,
        hospitalKey: hospitalKey,
      );
    });
  }

  @override
  Future<void> changeStatus(int id, String status) async {
    if (status != 'ACTIVE' && status != 'INACTIVE') {
      throw ArgumentError.value(
          status, 'status', 'Expected ACTIVE or INACTIVE');
    }
    final hospitalKey = _requireHospitalKey();
    final row = await _db.patientsDao.findPatientById(
      id,
      hospitalKey: hospitalKey,
    );
    if (row == null) throw StateError('Patient record no longer exists.');
    final now = DateTime.now().toIso8601String();
    await _db.transaction(() async {
      _ensureHospitalStillActive(hospitalKey);
      final version = await _db.patientSyncDao.serverVersion(
        row.uuid,
        hospitalKey: hospitalKey,
      );
      await _enqueue(
        row.uuid,
        'STATUS',
        {'status': status},
        now,
        baseVersion: version,
        hospitalKey: hospitalKey,
      );
    });
  }

  Future<void> _enqueue(
    String uuid,
    String operation,
    Map<String, dynamic> payload,
    String createdAt, {
    int? baseVersion,
    required String hospitalKey,
  }) =>
      _db.patientSyncDao.enqueue(
        operationId: _uuid.v4(),
        patientUuid: uuid,
        operation: operation,
        payload: jsonEncode(payload),
        baseVersion: baseVersion,
        createdAt: createdAt,
        hospitalKey: hospitalKey,
      );

  Map<String, dynamic> _patientPayload(Patient patient, String uuid) => {
        'uuid': uuid,
        'name': patient.name,
        'gender': patient.gender,
        'dateOfBirth': patient.dob?.toIso8601String().split('T').first,
        'ageYears': patient.ageYears,
        'phone': patient.phone,
        'alternatePhone': patient.altPhone,
        'email': patient.email,
        'address': patient.address,
        'city': patient.city,
        'state': patient.state,
        'pincode': patient.pincode,
        'bloodGroup': patient.bloodGroup,
        'emergencyContactName': patient.emergencyContactName,
        'emergencyContactPhone': patient.emergencyContactPhone,
        'isVip': patient.isVip,
        'notes': patient.notes,
      };

  bool _isUuid(String value) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
      ).hasMatch(value);

  // ── Queries ───────────────────────────────────────────────────────────────

  @override
  Future<Patient?> findById(int id) async {
    final hospitalKey = _requireHospitalKey();
    final row = await _db.patientsDao.findPatientById(
      id,
      hospitalKey: hospitalKey,
    );
    if (row == null) return null;
    _ensureHospitalStillActive(hospitalKey);
    return _mapRow(row, hospitalKey);
  }

  @override
  Future<Patient?> findByUhid(String uhid) async {
    final hospitalKey = _requireHospitalKey();
    final row = await _db.patientsDao.findPatientByUhid(
      uhid,
      hospitalKey: hospitalKey,
    );
    if (row == null) return null;
    _ensureHospitalStillActive(hospitalKey);
    return _mapRow(row, hospitalKey);
  }

  @override
  Future<List<Patient>> search(
    String query, {
    int limit = 20,
    int offset = 0,
  }) async {
    final hospitalKey = _requireHospitalKey();
    final rows = await _db.patientsDao.searchPatients(
      query,
      limit: limit,
      offset: offset,
      hospitalKey: hospitalKey,
    );
    _ensureHospitalStillActive(hospitalKey);
    return Future.wait(rows.map((row) => _mapRow(row, hospitalKey)));
  }

  @override
  Future<List<Patient>> getAll({int limit = 50, int offset = 0}) async {
    final hospitalKey = _requireHospitalKey();
    final rows = await _db.patientsDao.getAllPatients(
      limit: limit,
      offset: offset,
      hospitalKey: hospitalKey,
    );
    _ensureHospitalStillActive(hospitalKey);
    return Future.wait(rows.map((row) => _mapRow(row, hospitalKey)));
  }

  /// Generates the next UHID by atomically incrementing uhid_sequence in
  /// the hospital-scoped settings table. Format: "{prefix}-{6-digit padded sequence}".
  @override
  Future<String> generateUhid() async {
    final hospitalKey = _requireHospitalKey();
    return _db.transaction(() => _generateUhidForHospital(hospitalKey));
  }

  Future<String> _generateUhidForHospital(String hospitalKey) async {
    _ensureHospitalStillActive(hospitalKey);
    final prefixRow = await _db.settingsDao.getSetting(
      'uhid_prefix',
      hospitalKey: hospitalKey,
    );
    final seqRow = await _db.settingsDao.getSetting(
      'uhid_sequence',
      hospitalKey: hospitalKey,
    );

    final prefix = prefixRow?.value ?? 'UHID';
    final currentSeq = int.tryParse(seqRow?.value ?? '0') ?? 0;
    final nextSeq = currentSeq + 1;

    _ensureHospitalStillActive(hospitalKey);
    await _db.settingsDao.upsertSetting(
      'uhid_sequence',
      nextSeq.toString(),
      hospitalKey: hospitalKey,
    );

    return '$prefix-${nextSeq.toString().padLeft(6, '0')}';
  }

  // ── Allergies ─────────────────────────────────────────────────────────────

  @override
  Future<List<PatientAllergy>> getAllergies(int patientId) async {
    final hospitalKey = _requireHospitalKey();
    final rows = await _db.patientsDao.getAllergiesForPatient(
      patientId,
      hospitalKey: hospitalKey,
    );
    _ensureHospitalStillActive(hospitalKey);
    return rows.map(_mapAllergyRow).toList();
  }

  @override
  Future<void> addAllergy(PatientAllergy allergy) async {
    final hospitalKey = _requireHospitalKey();
    final companion = PatientAllergiesCompanion(
      hospitalKey: Value(hospitalKey),
      patientId: Value(allergy.patientId),
      allergen: Value(allergy.allergen),
      reaction: Value(allergy.reaction),
      severity: Value(allergy.severity.name),
      createdAt: Value(allergy.createdAt.toIso8601String()),
    );
    await _db.patientsDao.insertAllergy(
      companion,
      hospitalKey: hospitalKey,
    );
  }

  @override
  Future<void> deleteAllergy(int allergyId) {
    final hospitalKey = _requireHospitalKey();
    return _db.patientsDao.deleteAllergy(
      allergyId,
      hospitalKey: hospitalKey,
    );
  }

  // ── Mapping helpers ───────────────────────────────────────────────────────

  Future<Patient> _mapRow(PatientRow row, String hospitalKey) async {
    return Patient(
      id: row.id,
      uuid: row.uuid,
      uhid: row.uhid,
      serverUhid: await _db.patientSyncDao.canonicalUhid(
        row.uuid,
        hospitalKey: hospitalKey,
      ),
      syncState: await _db.patientSyncDao.syncState(
        row.uuid,
        hospitalKey: hospitalKey,
      ),
      name: row.name,
      gender: row.gender,
      dob: row.dob != null ? DateTime.tryParse(row.dob!) : null,
      ageYears: row.ageYears,
      phone: row.phone,
      altPhone: row.altPhone,
      email: row.email,
      address: row.address,
      city: row.city,
      state: row.state,
      pincode: row.pincode,
      bloodGroup: row.bloodGroup,
      emergencyContactName: row.emergencyContactName,
      emergencyContactPhone: row.emergencyContactPhone,
      idType: row.idType,
      idNumber: row.idNumber,
      photoPath: row.photoPath,
      isVip: row.isVip,
      notes: row.notes,
      createdAt: DateTime.parse(row.createdAt),
      isDeleted: row.isDeleted,
    );
  }

  PatientAllergy _mapAllergyRow(PatientAllergyRow row) {
    return PatientAllergy(
      id: row.id,
      patientId: row.patientId,
      allergen: row.allergen,
      reaction: row.reaction,
      severity: AllergySeverity.fromString(row.severity),
      createdAt: DateTime.parse(row.createdAt),
    );
  }
}
