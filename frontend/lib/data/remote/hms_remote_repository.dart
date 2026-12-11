import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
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
    final rows = _asList(await _api.get('/api/staff'));
    _validateListPayload(rows, capturedKey);
    return rows
        .map((row) => StaffModel.fromMap({
              'id': row['id'],
              'uuid': row['uuid'],
              'name': row['name'],
              'role': _title(row['role'] as String? ?? ''),
              'reg_no': row['regNo'],
              'department': row['department'] ?? '',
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
            }))
        .toList();
  }

  Future<List<LabOrderModel>> labOrders() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/lab/orders'));
    _validateListPayload(rows, capturedKey);
    return rows.map((row) {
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
      return LabOrderModel.fromMap({
        'id': row['id'],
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
    }).toList();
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

  Future<List<InvoiceModel>> invoices() async {
    final capturedKey = _captureScopedKey();
    final rows = _asList(await _api.get('/api/billing/invoices'));
    _validateListPayload(rows, capturedKey);
    return rows.map((row) {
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
      return InvoiceModel.fromMap({
        'id': row['id'],
        'invoice_no': row['invoiceNo'],
        'patient_name': row['patientName'],
        'uhid': row['uhid'],
        'bill_type': row['invoiceType'],
        'subtotal_paise': row['subtotalPaise'],
        'tax_paise': row['taxPaise'],
        'total_paise': row['totalPaise'],
        'paid_paise': row['paidPaise'],
        'due_paise': row['duePaise'],
        'payment_mode':
            _latestPaymentMode(_asList(row['payments'] ?? const [])),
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
    }).toList();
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
