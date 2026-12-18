import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/models/appointment_models.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/models/billing_models.dart';
import 'package:hospital_management/data/models/lab_models.dart';
import 'package:hospital_management/data/models/pharmacy_models.dart';
import 'package:hospital_management/data/models/report_models.dart';
import 'package:hospital_management/data/models/staff_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

class HmsRemoteRepository {
  const HmsRemoteRepository(
    this._api, {
    this.expectedHospitalKey,
    this.activeHospitalKeyReader,
  });

  final BackendApiClient _api;
  final String? expectedHospitalKey;
  final String? Function()? activeHospitalKeyReader;

  String? _captureScopedKey() {
    final activeReader = activeHospitalKeyReader;
    final key = expectedHospitalKey ?? activeReader?.call();
    if (key == null && activeReader == null) {
      return null;
    }
    final scoped = TenantScope.requireScopedHospitalKey(key);
    if (activeReader != null && activeReader() != scoped) {
      throw const TenantContextException(
        'Active hospital changed before remote request started.',
      );
    }
    return scoped;
  }

  void _verifyStillActive(String? capturedKey) {
    if (capturedKey == null) return;
    final activeReader = activeHospitalKeyReader;
    if (activeReader != null && activeReader() != capturedKey) {
      throw const TenantContextException(
        'Discarded stale remote response after hospital switch.',
      );
    }
  }

  void _validateMapPayload(Map<String, dynamic> map, String? capturedKey) {
    _verifyStillActive(capturedKey);
    if (capturedKey == null) return;
    if (!TenantScope.snapshotMatchesHospitalKey(map, capturedKey)) {
      throw const TenantContextException(
        'Rejected remote payload belonging to a different hospital.',
      );
    }
  }

  void _validateListPayload(
    List<Map<String, dynamic>> rows,
    String? capturedKey,
  ) {
    _verifyStillActive(capturedKey);
    if (capturedKey == null) return;
    for (final row in rows) {
      if (!TenantScope.snapshotMatchesHospitalKey(row, capturedKey)) {
        throw const TenantContextException(
          'Rejected remote payload belonging to a different hospital.',
        );
      }
    }
  }

  Future<List<StaffModel>> staff() async {
    final capturedKey = _captureScopedKey();
    try {
      final rows = _asList(await _api.get('/api/staff'));
      _validateListPayload(rows, capturedKey);
      return rows.map(_mapStaffResponse).toList();
    } on BackendApiException catch (error) {
      // Non-admin clinical roles (e.g., Receptionist, Nurse, Doctor) cannot
      // read /api/staff, but can read active doctor profiles for scheduling.
      if (error.statusCode != 403) rethrow;
      return doctors();
    }
  }

  Future<List<StaffModel>> doctors() async {
    final capturedKey = _captureScopedKey();
    final page = _asObject(await _api.get(
      '/api/v1/doctors',
      query: {'active': 'true', 'page': '0', 'size': '100'},
    ));
    _validateMapPayload(page, capturedKey);
    final items = (page['items'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
    _validateListPayload(items, capturedKey);
    return items.map((row) {
      final deptName = (row['departmentName'] as String?)?.trim() ?? '';
      final spec = (row['specialization'] as String?)?.trim() ?? '';
      final staffId = (row['staffId'] as num?)?.toInt() ?? 0;
      return StaffModel.fromMap({
        'id': staffId,
        'server_id': staffId > 0 ? staffId : null,
        'uuid': row['id']?.toString() ?? '',
        'name': row['displayName']?.toString() ?? '',
        'role': 'Doctor',
        'reg_no': row['registrationReference'] ?? '',
        'department': deptName.isNotEmpty ? deptName : spec,
        'phone': '',
        'email': '',
        'consultation_fee': 0,
        'status': row['active'] == true ? 'Active' : 'Inactive',
        'qualification': row['qualification'] ?? '',
        'created_at': row['createdAt']?.toString() ?? '',
      });
    }).toList();
  }

  Future<List<Map<String, dynamic>>> staffDepartments() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/staff/departments'));
    _validateListPayload(rows, capturedKey);
    return rows;
  }

  Future<List<Map<String, dynamic>>> hospitalDepartments() async {
    final capturedKey = _captureScopedKey();
    final page = _asObject(await _api.get(
      '/api/v1/departments',
      query: {'active': 'true', 'page': '0', 'size': '100'},
    ));
    _validateMapPayload(page, capturedKey);
    final items = (page['items'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
    _validateListPayload(items, capturedKey);
    return items;
  }

  Future<StaffModel> provisionDoctor(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final response =
        _asObject(await _api.post('/api/v1/doctors/provision', body: body));
    _validateMapPayload(response, capturedKey);
    final deptName = (response['departmentName'] as String?)?.trim() ?? '';
    final spec = (response['specialization'] as String?)?.trim() ??
        (body['specialization'] as String?)?.trim() ??
        '';
    final staffId = (response['staffId'] as num?)?.toInt() ?? 0;
    return StaffModel.fromMap({
      'id': staffId,
      'server_id': staffId > 0 ? staffId : null,
      'uuid': body['uuid'] ?? response['id']?.toString() ?? '',
      'name': response['displayName']?.toString() ??
          body['fullName']?.toString() ??
          '',
      'role': 'Doctor',
      'reg_no': response['registrationReference'] ??
          body['registrationReference'] ??
          '',
      'department': deptName.isNotEmpty ? deptName : spec,
      'phone': body['phone'] ?? '',
      'email': body['email'] ?? '',
      'consultation_fee': body['consultationFeePaise'] ?? 0,
      'status': response['active'] == false ? 'Inactive' : 'Active',
      'qualification':
          response['qualification'] ?? body['qualification'] ?? '',
      'created_at': response['createdAt']?.toString() ?? '',
    });
  }

  Future<StaffModel> createStaff(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/staff', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapStaffResponse(row);
  }

  Future<StaffModel> updateStaff(int id, Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.put('/api/staff/$id', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapStaffResponse(row);
  }

  Future<void> deleteStaff(int id) async {
    final capturedKey = _captureScopedKey();
    await _api.delete('/api/staff/$id');
    _verifyStillActive(capturedKey);
  }

  StaffModel _mapStaffResponse(Map<String, dynamic> row) {
    final dept = (row['department'] as String?)?.trim() ?? '';
    final spec = (row['specialisation'] as String?)?.trim() ?? '';
    final serverId = (row['id'] as num?)?.toInt() ?? 0;
    return StaffModel.fromMap({
      'id': serverId,
      'server_id': serverId > 0 ? serverId : null,
      'department_id': (row['departmentId'] as num?)?.toInt(),
      'uuid': row['uuid'],
      'name': row['name'],
      'role': _staffRoleDisplay(row['role'] as String? ?? ''),
      'reg_no': row['regNo'],
      'department': dept.isNotEmpty ? dept : spec,
      'phone': row['phone'],
      'email': row['email'],
      'consultation_fee': row['consultationFeePaise'],
      'status': row['active'] == true ? 'Active' : 'Inactive',
      'gender': row['gender'],
      'dob': row['dob'],
      'address': row['address'],
      'qualification': row['qualification'],
      'photo_path': row['photoPath'],
      'created_at': row['createdAt'],
      'updated_at': row['updatedAt'],
    });
  }

  static String _staffRoleDisplay(String value) =>
      switch (value.trim().toLowerCase()) {
        'doctor' => 'Doctor',
        'nurse' => 'Nurse',
        'lab' => 'Lab Technician',
        'pharmacy' => 'Pharmacist',
        'reception' => 'Receptionist',
        'admin' => 'Administrator',
        'accounts' => 'Accounts',
        'staff' => 'Staff',
        _ => _title(value),
      };

  Future<List<BedModel>> beds() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/v1/facilities/beds'));
    _validateListPayload(rows, capturedKey);
    return rows.map(_mapBedResponse).toList();
  }

  Future<BedModel> createBed(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/v1/facilities/beds', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapBedResponse(row);
  }

  Future<BedModel> updateBed(int bedId, Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row =
        _asObject(await _api.put('/api/v1/facilities/beds/$bedId', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapBedResponse(row);
  }

  Future<BedModel> updateBedStatus(int bedId, String status) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.patch(
      '/api/v1/facilities/beds/$bedId/status',
      body: {'status': status.trim().toUpperCase()},
    ));
    _validateMapPayload(row, capturedKey);
    return _mapBedResponse(row);
  }

  BedModel _mapBedResponse(Map<String, dynamic> row) {
    final statusRaw = (row['status']?.toString() ?? 'AVAILABLE').toUpperCase();
    final normalizedStatus = switch (statusRaw) {
      'OCCUPIED' => 'Occupied',
      'CLEANING' => 'Cleaning',
      'MAINTENANCE' => 'Maintenance',
      _ => 'Available',
    };
    final serverId = (row['id'] as num?)?.toInt() ?? 0;
    return BedModel.fromMap({
      'id': serverId,
      'server_id': serverId > 0 ? serverId : null,
      'bed_no': row['bedNo'] ?? row['bedNumber'] ?? '',
      'ward': row['wardName'] ?? '',
      'ward_id': row['wardId'] ?? 0,
      'room_id': row['roomId'] ?? 0,
      'room_no': row['roomNumber'] ?? '',
      'bed_type': row['bedType'] ?? 'general',
      'tariff_paise': row['dailyTariffPaise'] ?? 0,
      'status': normalizedStatus,
      'patient_name': row['patientName'],
      'uhid': row['uhid'],
    });
  }

  Future<List<AppointmentModel>> appointments({
    String? doctorUuid,
    String? patientUuid,
  }) async {
    final capturedKey = _captureScopedKey();
    final page = _asObject(await _api.get(
      '/api/v1/appointments',
      query: {
        'page': '0',
        'size': '100',
        if (doctorUuid != null && doctorUuid.isNotEmpty) 'doctorUuid': doctorUuid,
        if (patientUuid != null && patientUuid.isNotEmpty)
          'patientUuid': patientUuid,
      },
    ));
    _validateMapPayload(page, capturedKey);
    final items = (page['items'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
    _validateListPayload(items, capturedKey);
    return items.asMap().entries.map((entry) {
      return _mapAppointmentResponse(entry.value, tokenFallback: entry.key + 1);
    }).toList();
  }

  Future<AppointmentModel> createAppointment(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/v1/appointments', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapAppointmentResponse(row);
  }

  Future<AppointmentModel> rescheduleAppointment(
    String appointmentUuid,
    String startsAtIso,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post(
      '/api/v1/appointments/$appointmentUuid/reschedule',
      body: {'startsAt': startsAtIso},
    ));
    _validateMapPayload(row, capturedKey);
    return _mapAppointmentResponse(row);
  }

  static String _formatIsoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<List<Map<String, dynamic>>> doctorAvailability(
    String doctorUuid,
    DateTime date,
  ) async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get(
      '/api/v1/doctors/$doctorUuid/availability',
      query: {'date': _formatIsoDate(date)},
    ));
    _validateListPayload(rows, capturedKey);
    return rows;
  }

  Future<List<Map<String, dynamic>>> doctorSchedules(String doctorUuid) async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(
      await _api.get('/api/v1/doctors/$doctorUuid/schedules'),
    );
    _validateListPayload(rows, capturedKey);
    return rows;
  }

  Future<Map<String, dynamic>> createDoctorSchedule(
    String doctorUuid,
    Map<String, dynamic> body,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(
      await _api.post('/api/v1/doctors/$doctorUuid/schedules', body: body),
    );
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<Map<String, dynamic>> updateDoctorSchedule(
    String doctorUuid,
    String scheduleId,
    Map<String, dynamic> body,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(
      await _api.patch(
        '/api/v1/doctors/$doctorUuid/schedules/$scheduleId',
        body: body,
      ),
    );
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<List<Map<String, dynamic>>> doctorScheduleExceptions(
    String doctorUuid,
  ) async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(
      await _api.get('/api/v1/doctors/$doctorUuid/schedule-exceptions'),
    );
    _validateListPayload(rows, capturedKey);
    return rows;
  }

  Future<Map<String, dynamic>> createDoctorScheduleException(
    String doctorUuid,
    Map<String, dynamic> body,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(
      await _api.post(
        '/api/v1/doctors/$doctorUuid/schedule-exceptions',
        body: body,
      ),
    );
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<Map<String, dynamic>> updateDoctorScheduleException(
    String doctorUuid,
    String exceptionId,
    Map<String, dynamic> body,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(
      await _api.patch(
        '/api/v1/doctors/$doctorUuid/schedule-exceptions/$exceptionId',
        body: body,
      ),
    );
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<AppointmentModel> updateAppointmentStatus(
    String appointmentUuid,
    String backendStatus,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.patch(
      '/api/v1/appointments/$appointmentUuid/status',
      body: {'status': backendStatus},
    ));
    _validateMapPayload(row, capturedKey);
    return _mapAppointmentResponse(row);
  }

  AppointmentModel _mapAppointmentResponse(
    Map<String, dynamic> row, {
    int tokenFallback = 1,
  }) {
    final startsAtStr = row['startsAt']?.toString() ?? '';
    final parsed = DateTime.tryParse(startsAtStr)?.toLocal();
    final dateStr = parsed == null
        ? ''
        : '${parsed.day}/${parsed.month}/${parsed.year}';
    String timeSlot = '';
    if (parsed != null) {
      final h24 = parsed.hour;
      final period = h24 >= 12 ? 'PM' : 'AM';
      final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
      timeSlot =
          '${h12.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')} $period';
    }
    final rawStatus = (row['status']?.toString() ?? 'SCHEDULED').toUpperCase();
    final statusLabel = switch (rawStatus) {
      'CONFIRMED' => 'Confirmed',
      'CHECKED_IN' => 'Checked-In',
      'IN_PROGRESS' => 'In Progress',
      'COMPLETED' => 'Completed',
      'CANCELLED' => 'Cancelled',
      'NO_SHOW' => 'No Show',
      _ => 'Scheduled',
    };
    final uuid = row['appointmentUuid']?.toString() ?? '';
    return AppointmentModel.fromMap({
      'id': 0,
      'uuid': uuid,
      'patient_uuid': row['patientUuid']?.toString() ?? '',
      'doctor_uuid': row['doctorUuid']?.toString() ?? '',
      'starts_at': startsAtStr,
      'token_no': tokenFallback.toString().padLeft(2, '0'),
      'patient_name': row['patientName']?.toString() ?? '',
      'uhid': row['patientUhid']?.toString() ?? '',
      'doctor_name': row['doctorName']?.toString() ?? '',
      'department': '',
      'date': dateStr,
      'time_slot': timeSlot,
      'status': statusLabel,
      'visit_type': row['appointmentType']?.toString() ?? 'Scheduled Consultation',
      'notes': row['notes']?.toString() ?? '',
      'created_at': row['createdAt']?.toString() ?? '',
      'updated_at': row['updatedAt']?.toString() ?? '',
    });
  }

  Future<List<LabOrderModel>> labOrders() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/lab/orders'));
    _validateListPayload(rows, capturedKey);
    return rows.map(_mapLabOrderResponse).toList();
  }

  Future<List<Map<String, dynamic>>> labTests() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/lab/tests'));
    _validateListPayload(rows, capturedKey);
    return rows;
  }

  Future<Map<String, dynamic>> createLabTest(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/lab/tests', body: body));
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<LabOrderModel> createLabOrder(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/lab/orders', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapLabOrderResponse(row);
  }

  Future<LabOrderModel> collectLabSample(int orderId) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/lab/orders/$orderId/collect'));
    _validateMapPayload(row, capturedKey);
    return _mapLabOrderResponse(row);
  }

  Future<LabOrderModel> startLabProcessing(int orderId) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/lab/orders/$orderId/start'));
    _validateMapPayload(row, capturedKey);
    return _mapLabOrderResponse(row);
  }

  Future<LabOrderModel> enterLabResults(
    int orderId,
    List<Map<String, dynamic>> results,
  ) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post(
      '/api/lab/orders/$orderId/results',
      body: {'results': results},
    ));
    _validateMapPayload(row, capturedKey);
    return _mapLabOrderResponse(row);
  }

  LabOrderModel _mapLabOrderResponse(Map<String, dynamic> row) {
    final results = _asList(row['results'] ?? const []);
    final parameters = results
        .map((result) => {
              'param': result['parameterName'],
              'val': result['value'],
              'unit': result['unit'],
              'ref': result['referenceRange'],
              'flag': result['abnormalFlag'],
            })
        .toList();
    final serverId = (row['id'] as num?)?.toInt() ?? 0;
    return LabOrderModel.fromMap({
      'id': serverId,
      'server_id': serverId > 0 ? serverId : null,
      'uuid': row['uuid']?.toString() ?? '',
      'order_no': row['orderNo'],
      'patient_name': row['patientName'],
      'uhid': row['uhid'],
      'test_name': row['testName'],
      'doctor_name': row['doctorName'],
      'sample_type': row['sampleType'],
      'priority': _title(row['priority'] as String? ?? 'routine'),
      'status': _labStatus(row['status'] as String? ?? 'pending'),
      'ordered_at': row['orderedAt'],
      'params_json': jsonEncode(parameters),
      'patient_id': row['patientId'],
      'test_id': row['testId'],
      'sample_collected_at': row['sampleCollectedAt'],
      'result_date': row['resultedAt'],
      'technician_notes': row['notes'],
      'created_at': row['createdAt'],
      'updated_at': row['updatedAt'],
    });
  }

  Future<List<MedicineModel>> medicines() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/pharmacy/medicines'));
    _validateListPayload(rows, capturedKey);
    return rows
        .map((row) => MedicineModel.fromMap({
              'id': row['id'],
              'uuid': row['uuid'],
              'name': row['name'],
              'generic_name': row['genericName'],
              'category': row['category'],
              'stock_qty': row['stockQty'],
              'reorder_level': row['reorderLevel'],
              'unit': row['unit'],
              'supplier': '',
              'form': row['form'],
              'strength': row['strength'],
              'manufacturer': row['manufacturer'],
              'tax_rate_pct': row['taxRatePct'],
              'hsn_code': row['hsnCode'],
              'mrp_paise': 0,
              'created_at': row['createdAt'],
              'updated_at': row['updatedAt'],
            }))
        .toList();
  }

  Future<List<MedicineBatchModel>> batches() async {
    final capturedKey = _captureScopedKey();
    final medicines = _asList(await _api.get('/api/pharmacy/medicines'));
    _validateListPayload(medicines, capturedKey);
    final batches = <MedicineBatchModel>[];
    for (final medicine in medicines) {
      final medicineId = medicine['id'];
      if (medicineId is! int) continue;
      _verifyStillActive(capturedKey);
      final rows = _asList(
          await _api.get('/api/pharmacy/medicines/$medicineId/batches'));
      _validateListPayload(rows, capturedKey);
      batches.addAll(rows.map((row) => MedicineBatchModel.fromMap({
            'id': row['id'],
            'medicine_id': row['medicineId'],
            'medicine_name': row['medicineName'],
            'batch_no': row['batchNo'],
            'expiry_date': row['expiryDate'],
            'stock_qty': row['quantityOnHand'],
            'mrp_paise': row['mrpPaise'],
            'cost_paise': row['purchasePricePaise'],
            'uuid': row['uuid'],
            'manufacture_date': row['manufactureDate'],
            'supplier_id': row['supplierId'],
            'created_at': row['createdAt'],
            'updated_at': row['updatedAt'],
          })));
    }
    return batches;
  }

  Future<List<SupplierModel>> suppliers() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/pharmacy/suppliers'));
    _validateListPayload(rows, capturedKey);
    return rows
        .map((row) => SupplierModel.fromMap({
              'id': row['id'],
              'uuid': row['uuid'],
              'name': row['name'],
              'contact_person': row['contactPerson'],
              'phone': row['phone'],
              'email': row['email'],
              'address': row['address'],
              'gst_no': row['gstNo'],
              'created_at': row['createdAt'],
              'updated_at': row['updatedAt'],
            }))
        .toList();
  }

  Future<SupplierModel> saveSupplier(SupplierModel supplier) async {
    final capturedKey = _captureScopedKey();
    final body = {
      'name': supplier.name,
      'contactPerson': supplier.contactPerson,
      'phone': supplier.phone,
      'email': supplier.email.trim().isEmpty ? null : supplier.email.trim(),
      'address': supplier.address,
      'gstNo': supplier.gstNo,
    };
    final response = supplier.id > 0
        ? await _api.put('/api/pharmacy/suppliers/${supplier.id}', body: body)
        : await _api.post('/api/pharmacy/suppliers', body: body);
    final row = _asObject(response);
    _validateMapPayload(row, capturedKey);
    return SupplierModel.fromMap({
      'id': row['id'],
      'uuid': row['uuid'],
      'name': row['name'],
      'contact_person': row['contactPerson'],
      'phone': row['phone'],
      'email': row['email'],
      'address': row['address'],
      'gst_no': row['gstNo'],
      'created_at': row['createdAt'],
      'updated_at': row['updatedAt'],
    });
  }

  Future<Map<String, dynamic>> receiveStock({
    required int medicineId,
    required String batchNo,
    required String expiryDate,
    required int quantity,
    required int purchasePricePaise,
    required int mrpPaise,
    int? supplierId,
  }) async {
    final capturedKey = _captureScopedKey();
    final value = await _api.post('/api/pharmacy/stock/receive', body: {
      'medicineId': medicineId,
      'batchNo': batchNo,
      'expiryDate': DateTime.parse(expiryDate).toIso8601String().substring(0, 10),
      'quantity': quantity,
      'purchasePricePaise': purchasePricePaise,
      'mrpPaise': mrpPaise,
      'supplierId': supplierId,
    });
    final row = _asObject(value);
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<Map<String, dynamic>> adjustStock({
    required int batchId,
    required int adjustmentQuantity,
    required String reason,
  }) async {
    final capturedKey = _captureScopedKey();
    final value = await _api.post('/api/pharmacy/stock/adjustments', body: {
      'batchId': batchId,
      'adjustmentQuantity': adjustmentQuantity,
      'reason': reason,
    });
    final row = _asObject(value);
    _validateMapPayload(row, capturedKey);
    return row;
  }

  Future<MedicineModel> createMedicine(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/pharmacy/medicines', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapMedicineResponse(row);
  }

  Future<MedicineModel> updateMedicine(int id, Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row =
        _asObject(await _api.put('/api/pharmacy/medicines/$id', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapMedicineResponse(row);
  }

  Future<Map<String, dynamic>> dispense(
    Map<String, dynamic> body, {
    String? idempotencyKey,
  }) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post(
      '/api/pharmacy/dispensings',
      body: body,
      idempotencyKey: idempotencyKey,
    ));
    _validateMapPayload(row, capturedKey);
    return row;
  }

  MedicineModel _mapMedicineResponse(Map<String, dynamic> row) {
    return MedicineModel.fromMap({
      'id': row['id'],
      'uuid': row['uuid'],
      'name': row['name'],
      'generic_name': row['genericName'],
      'category': row['category'],
      'stock_qty': row['stockQty'],
      'reorder_level': row['reorderLevel'],
      'unit': row['unit'],
      'supplier': '',
      'form': row['form'],
      'strength': row['strength'],
      'manufacturer': row['manufacturer'],
      'tax_rate_pct': row['taxRatePct'],
      'hsn_code': row['hsnCode'],
      'mrp_paise': 0,
      'created_at': row['createdAt'],
      'updated_at': row['updatedAt'],
    });
  }

  Future<List<InvoiceModel>> invoices() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/billing/invoices'));
    _validateListPayload(rows, capturedKey);
    return rows.map(_mapInvoiceResponse).toList();
  }

  Future<InvoiceModel> createInvoice(Map<String, dynamic> body) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post('/api/billing/invoices', body: body));
    _validateMapPayload(row, capturedKey);
    return _mapInvoiceResponse(row);
  }

  Future<InvoiceModel> addInvoicePayment(
    int invoiceId, {
    required String paymentMode,
    required int amountPaise,
    required String idempotencyKey,
    String? referenceNo,
  }) async {
    final capturedKey = _captureScopedKey();
    final row = _asObject(await _api.post(
      '/api/billing/invoices/$invoiceId/payments',
      idempotencyKey: idempotencyKey,
      body: {
        'paymentMode': paymentMode,
        'amountPaise': amountPaise,
        'referenceNo': referenceNo,
        'idempotencyKey': idempotencyKey,
      },
    ));
    _validateMapPayload(row, capturedKey);
    return _mapInvoiceResponse(row);
  }

  InvoiceModel _mapInvoiceResponse(Map<String, dynamic> row) {
    final items = _asList(row['items'] ?? const [])
        .map((item) => {
              'uuid': item['uuid'] ?? '',
              'invoice_id': row['id'],
              'item_type': item['itemType'],
              'item_id': item['itemId'],
              'description': item['description'],
              'qty': item['qty'],
              'unit_price_paise': item['unitPricePaise'],
              'discount_paise': item['discountPaise'],
              'tax_rate_pct': item['taxRatePct'],
              'total_paise': item['totalPaise'],
            })
        .toList();
    final serverId = (row['id'] as num?)?.toInt() ?? 0;
    return InvoiceModel.fromMap({
      'id': serverId,
      'server_id': serverId > 0 ? serverId : null,
      'uuid': row['uuid']?.toString() ?? '',
      'invoice_no': row['invoiceNo'],
      'patient_name': row['patientName'],
      'uhid': row['uhid'],
      'bill_type': row['invoiceType'],
      'subtotal_paise': row['subtotalPaise'],
      'tax_paise': row['taxPaise'],
      'total_paise': row['totalPaise'],
      'paid_paise': row['paidPaise'],
      'due_paise': row['duePaise'],
      'payment_mode': _latestPaymentMode(_asList(row['payments'] ?? const [])),
      'status': _title(row['status'] as String? ?? 'issued'),
      'date_time': row['createdAt'],
      'items_json': jsonEncode(items),
      'patient_id': row['patientId'],
      'visit_id': row['visitId'] ?? 0,
      'admission_id': row['admissionId'] ?? 0,
      'discount_paise': row['discountPaise'],
      'discount_reason': row['discountReason'],
      'notes': row['notes'],
      'created_at': row['createdAt'],
      'updated_at': row['updatedAt'],
    });
  }

  Future<Map<String, dynamic>> dashboardStats({String? date}) async {
    final capturedKey = _captureScopedKey();
    final value = await _api.get('/api/reports/dashboard/stats', query: {
      if (date != null) 'date': date,
    });
    final row = _asObject(value);
    _validateMapPayload(row, capturedKey);
    final data = _asObject(row['data'] ?? row);
    _validateMapPayload(data, capturedKey);
    final bedOcc = _asObject(data['bedOccupancy'] ?? const {});
    return {
      'todayOpdPatients': data['todayOpdPatients'] ?? 0,
      'todayRevenue': (data['todayRevenue'] as num?)?.toDouble() ?? 0.0,
      'todayRevenuePaise': data['todayRevenuePaise'] ?? 0,
      'bedOccupancy': {
        'totalBeds': bedOcc['totalBeds'] ?? 0,
        'occupiedBeds': bedOcc['occupiedBeds'] ?? 0,
        'availableBeds': bedOcc['availableBeds'] ?? 0,
        'occupancyPercentage':
            (bedOcc['occupancyPercentage'] as num?)?.toDouble() ?? 0.0,
      },
      'pendingLabTests': data['pendingLabTests'] ?? 0,
      'todayOpdVisits': data['todayOpdVisits'] ?? 0,
      'todayAppointments': data['todayAppointments'] ?? 0,
      'currentAdmissions': data['currentAdmissions'] ?? 0,
      'lowStockMedicines': data['lowStockMedicines'] ?? 0,
    };
  }

  Future<Map<String, dynamic>> reportSummary({String? from, String? to}) async {
    final capturedKey = _captureScopedKey();
    final value = await _api.get('/api/reports/summary', query: {
      if (from != null) 'from': from,
      if (to != null) 'to': to,
    });
    final row = _asObject(value);
    _validateMapPayload(row, capturedKey);
    return {
      'revenuePaise': row['revenuePaise'] ?? 0,
      'currentOutstandingPaise': row['currentOutstandingPaise'] ?? 0,
      'lowStockMedicines': row['lowStockMedicineCount'] ?? 0,
      'pendingLabOrders': row['pendingLabOrderCount'] ?? 0,
      'activeStaff': row['activeStaffCount'] ?? 0,
    };
  }

  Future<List<MedicineModel>> lowStockMedicines() async =>
      (await medicines()).where((medicine) => medicine.isLowStock).toList();

  Future<List<MedicineBatchModel>> nearExpiryBatches() async {
    return (await batches()).where((batch) => batch.isNearExpiry).toList();
  }

  Future<List<StockAdjustmentModel>> stockAdjustments() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/pharmacy/stock/adjustments'));
    _validateListPayload(rows, capturedKey);
    return rows
        .map((row) => StockAdjustmentModel.fromMap({
              'id': row['id'],
              'medicine_id': row['medicineId'],
              'medicine_name': row['medicineName'],
              'batch_no': row['batchNo'],
              'adjustment_qty': row['adjustmentQuantity'],
              'reason': row['reason'],
              'adjusted_by': row['adjustedBy'],
              'adjusted_at': row['createdAt'],
            }))
        .toList();
  }

  Future<List<DailyRevenueReportModel>> dailyRevenue(
      String from, String to) async {
    final capturedKey = _captureScopedKey();
    final value =
        await _api.get('/api/reports/revenue', query: {'from': from, 'to': to});
    final rows = _asList(value);
    _validateListPayload(rows, capturedKey);
    return rows
        .map((row) => DailyRevenueReportModel.fromMap({
              'date': row['date'],
              'total_revenue_paise':
                  math.max(0, row['revenuePaise'] as int? ?? 0),
            }))
        .toList();
  }

  static List<Map<String, dynamic>> _asList(dynamic value) {
    if (value is List && value.every((row) => row is Map<String, dynamic>)) {
      return value.cast<Map<String, dynamic>>();
    }
    throw const BackendApiException(
        'Backend returned an invalid list response.');
  }

  static Map<String, dynamic> _asObject(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    throw const BackendApiException('Backend returned an invalid response.');
  }

  static String _title(String value) => value
      .split('_')
      .map((part) =>
          part.isEmpty ? part : '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');

  static String _labStatus(String value) => switch (value) {
        'pending' => 'Pending Collection',
        'collected' => 'Collected',
        'processing' => 'Processing',
        'resulted' || 'verified' || 'delivered' => 'Completed',
        _ => _title(value),
      };

  static String _latestPaymentMode(List<Map<String, dynamic>> payments) =>
      payments.isEmpty
          ? 'Cash'
          : _title(payments.last['paymentMode'] as String? ?? 'cash');
}

/// Hospital-scoped [HmsRemoteRepository] provider bound to [activeHospitalKeyProvider].
final hmsRemoteRepositoryProvider = Provider<HmsRemoteRepository>((ref) {
  final hospitalKey = ref.watch(activeHospitalKeyProvider);
  return HmsRemoteRepository(
    ref.watch(backendApiClientProvider),
    expectedHospitalKey: hospitalKey,
    activeHospitalKeyReader: createActiveHospitalKeyReader(
      ref,
      initialHospitalKey: hospitalKey,
    ),
  );
});
