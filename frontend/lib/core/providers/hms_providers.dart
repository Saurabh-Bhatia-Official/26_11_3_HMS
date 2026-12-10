import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/opd_remote_api_client.dart';

export 'package:hospital_management/features/patients/patients_provider.dart';
// ── Staff Providers ─────────────────────────────────────────────────────────

final staffListProvider = FutureProvider<List<StaffModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .staff();
    } on BackendConnectionException {
      return db.hmsDao.getAllStaff();
    }
  }
  return db.hmsDao.getAllStaff();
});

/// Canonical online IPD assignment choices. The membership UUID, rather than a
/// staff display label, is sent to the admission API.
final ipdDoctorMembershipsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  if (!_remoteEnabled(ref)) return const [];
  final response = await ref.read(backendApiClientProvider).get(
    '/api/v1/doctors',
    query: const {'active': 'true', 'page': '0', 'size': '100'},
  );
  if (response is! Map || response['items'] is! List) return const [];
  return (response['items'] as List)
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .where((item) => item['active'] == true && item['membershipId'] is String)
      .toList();
});

// ── Beds Providers ──────────────────────────────────────────────────────────

final bedsListProvider = FutureProvider<List<BedModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return db.hmsDao.getAllBeds();
});

// ── Appointments Providers ──────────────────────────────────────────────────

final appointmentsListProvider =
    FutureProvider<List<AppointmentModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return db.hmsDao.getAllAppointments();
});

// ── OPD Visits Providers ────────────────────────────────────────────────────

final opdQueueProvider = FutureProvider<List<OpdVisitModel>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !remoteRoleCanAccessModule(user!.role, Modules.opd)) {
    return const [];
  }
  final db = ref.watch(appDatabaseProvider);
  final local = await db.hmsDao.getAllOpdVisits();
  if (!_remoteEnabled(ref)) return local;
  try {
    final remote =
        await OpdRemoteApiClient(ref.read(backendApiClientProvider)).queue();
    if (remote is! List) return local;
    final remoteByUuid = <String, Map>{
      for (final item in remote.whereType<Map>())
        if (item['uuid'] is String) item['uuid'] as String: item,
    };
    return local.map((visit) {
      final server = remoteByUuid[visit.uuid];
      if (server == null) return visit;
      return OpdVisitModel(
        id: visit.id,
        uuid: visit.uuid,
        tokenNo: '${server['tokenNo'] ?? visit.tokenNo}',
        patientName: visit.patientName,
        uhid: visit.uhid,
        doctorName: visit.doctorName,
        department: visit.department,
        ageGender: visit.ageGender,
        status: server['status']?.toString() ?? visit.status,
        complaint: visit.complaint,
        history: visit.history,
        examination: visit.examination,
        diagnosis: visit.diagnosis,
        advice: visit.advice,
        bpSys: visit.bpSys,
        bpDia: visit.bpDia,
        pulse: visit.pulse,
        temp: visit.temp,
        spo2: visit.spo2,
        weight: visit.weight,
        height: visit.height,
        medications: visit.medications,
        patientId: visit.patientId,
        doctorId: visit.doctorId,
        visitDate: server['visitDate']?.toString() ?? visit.visitDate,
        icdCode: visit.icdCode,
        followUpDate: visit.followUpDate,
        createdAt: visit.createdAt,
        updatedAt: visit.updatedAt,
      );
    }).toList();
  } on BackendConnectionException {
    return local;
  }
});

final opdVisitDetailProvider =
    FutureProvider.family<OpdVisitModel?, int>((ref, id) async {
  final db = ref.watch(appDatabaseProvider);
  final local = await db.hmsDao.getOpdVisitById(id);
  if (local == null || !_remoteEnabled(ref)) return local;
  try {
    final api = OpdRemoteApiClient(ref.read(backendApiClientProvider));
    final results = await Future.wait(
        [api.consultationByUuid(local.uuid), api.vitalsByUuid(local.uuid)]);
    final c = results[0] is Map ? results[0] as Map : const {};
    final v = results[1] is Map ? results[1] as Map : const {};
    final tempC = (v['temperatureC'] as num?)?.toDouble();
    final tempF =
        tempC == null ? local.temp : ((tempC * 9 / 5) + 32).toStringAsFixed(1);
    return OpdVisitModel(
      id: local.id,
      uuid: local.uuid,
      tokenNo: local.tokenNo,
      patientName: local.patientName,
      uhid: local.uhid,
      doctorName: local.doctorName,
      department: local.department,
      ageGender: local.ageGender,
      status: local.status,
      complaint: c['complaint']?.toString() ?? local.complaint,
      history: c['history']?.toString() ?? local.history,
      examination: c['examination']?.toString() ?? local.examination,
      diagnosis: c['diagnosis']?.toString() ?? local.diagnosis,
      advice: c['advice']?.toString() ?? local.advice,
      medications: (c['medications'] as List?)
              ?.whereType<Map>()
              .map((m) => Map<String, String>.from(m))
              .toList() ??
          local.medications,
      bpSys: v['bpSystolic']?.toString() ?? local.bpSys,
      bpDia: v['bpDiastolic']?.toString() ?? local.bpDia,
      pulse: v['pulse']?.toString() ?? local.pulse,
      temp: tempF,
      spo2: v['spo2']?.toString() ?? local.spo2,
      weight: v['weightKg']?.toString() ?? local.weight,
      height: v['heightCm']?.toString() ?? local.height,
      patientId: local.patientId,
      doctorId: local.doctorId,
      visitDate: local.visitDate,
      icdCode: local.icdCode,
      followUpDate: c['followUpDate']?.toString() ?? local.followUpDate,
      createdAt: local.createdAt,
      updatedAt: local.updatedAt,
    );
  } on BackendConnectionException {
    return local;
  } on BackendApiException catch (error) {
    if (error.statusCode == 404) return local;
    rethrow;
  }
});

// ── IPD Admissions Providers ────────────────────────────────────────────────

final ipdAdmissionsListProvider =
    FutureProvider<List<IpdAdmissionModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);

  if (_remoteEnabled(ref)) {
    try {
      final remote =
          await ref.read(backendApiClientProvider).get('/api/ipd/admissions');

      if (remote is List) {
        for (final item in remote.whereType<Map>()) {
          await db.hmsDao.insertRemoteIpdAdmission(
            Map<String, dynamic>.from(item),
            nurse: _isNurse(ref),
          );
        }
      }
    } on BackendConnectionException {
      // Keep showing local-first admissions while disconnected.
    }
  }

  final admissions = await db.hmsDao.getAllIpdAdmissions();

  return _isNurse(ref)
      ? admissions.map(_nurseSafeAdmission).toList()
      : admissions;
});

final ipdAdmissionDetailProvider =
    FutureProvider.family<IpdAdmissionModel?, int>((ref, id) async {
  final db = ref.watch(appDatabaseProvider);

  final initialAdmission = await db.hmsDao.getIpdAdmissionById(id);
  if (initialAdmission == null) return null;

  var admission = initialAdmission;
  final nurse = _isNurse(ref);

  if (_remoteEnabled(ref) && admission.uuid.isNotEmpty) {
    try {
      final remote = await ref
          .read(backendApiClientProvider)
          .get('/api/ipd/admissions/${admission.uuid}');

      if (remote is Map && remote['uuid']?.toString() == admission.uuid) {
        final discharge = remote['discharge'];

        if (discharge is Map) {
          await db.hmsDao.mergeRemoteIpdDischarge(
            admission.uuid,
            Map<String, dynamic>.from(discharge),
            treatments: remote['treatments'] is List
                ? (remote['treatments'] as List)
                    .whereType<Map>()
                    .map((row) => Map<String, dynamic>.from(row))
                    .toList()
                : const [],
            nurse: nurse,
          );

          admission = await db.hmsDao.getIpdAdmissionById(id) ?? admission;
        }
      }
    } on BackendConnectionException {
      // Keep the complete local record available during offline use.
    } on BackendApiException catch (error) {
      if (error.statusCode != 404) rethrow;
    }
  }

  return nurse ? _nurseSafeAdmission(admission) : admission;
});

// ── Lab Orders Providers ────────────────────────────────────────────────────

final labOrdersListProvider = FutureProvider<List<LabOrderModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .labOrders();
    } on BackendConnectionException {
      return db.hmsDao.getAllLabOrders();
    }
  }
  return db.hmsDao.getAllLabOrders();
});

final labOrderDetailProvider =
    FutureProvider.family<LabOrderModel?, String>((ref, orderNo) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      final orders =
          await HmsRemoteRepository(ref.read(backendApiClientProvider))
              .labOrders();
      for (final order in orders) {
        if (order.orderNo == orderNo) return order;
      }
      return null;
    } on BackendConnectionException {
      return db.hmsDao.getLabOrderById(orderNo);
    }
  }
  return db.hmsDao.getLabOrderById(orderNo);
});

// ── Pharmacy Providers ──────────────────────────────────────────────────────

final medicinesListProvider = FutureProvider<List<MedicineModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .medicines();
    } on BackendConnectionException {
      return db.hmsDao.getAllMedicines();
    }
  }
  return db.hmsDao.getAllMedicines();
});

final lowStockMedicinesProvider =
    FutureProvider<List<MedicineModel>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !remoteRoleCanAccessModule(user!.role, Modules.pharmacy)) {
    return const [];
  }
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .lowStockMedicines();
    } on BackendConnectionException {
      return db.hmsDao.getLowStockMedicines();
    }
  }
  return db.hmsDao.getLowStockMedicines();
});

final nearExpiryBatchesProvider =
    FutureProvider<List<MedicineBatchModel>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !remoteRoleCanAccessModule(user!.role, Modules.pharmacy)) {
    return const [];
  }
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .nearExpiryBatches();
    } on BackendConnectionException {
      return db.hmsDao.getNearExpiryBatches();
    }
  }
  return db.hmsDao.getNearExpiryBatches();
});

final allBatchesProvider =
    FutureProvider<List<MedicineBatchModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .batches();
    } on BackendConnectionException {
      return db.hmsDao.getAllBatches();
    }
  }
  return db.hmsDao.getAllBatches();
});

final allSuppliersProvider = FutureProvider<List<SupplierModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .suppliers();
    } on BackendConnectionException {
      return db.hmsDao.getAllSuppliers();
    }
  }
  return db.hmsDao.getAllSuppliers();
});

final allPurchasesProvider =
    FutureProvider<List<PurchaseOrderModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return db.hmsDao.getAllPurchases();
});

final allStockAdjustmentsProvider =
    FutureProvider<List<StockAdjustmentModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .stockAdjustments();
    } on BackendConnectionException {
      return db.hmsDao.getAllStockAdjustments();
    }
  }
  return db.hmsDao.getAllStockAdjustments();
});

// ── Billing Providers ───────────────────────────────────────────────────────

final invoicesListProvider = FutureProvider<List<InvoiceModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      return await HmsRemoteRepository(ref.read(backendApiClientProvider))
          .invoices();
    } on BackendConnectionException {
      return db.hmsDao.getAllInvoices();
    }
  }
  return db.hmsDao.getAllInvoices();
});

final invoiceDetailProvider =
    FutureProvider.family<InvoiceModel?, String>((ref, invoiceNo) async {
  final db = ref.watch(appDatabaseProvider);
  if (_remoteEnabled(ref)) {
    try {
      final invoices =
          await HmsRemoteRepository(ref.read(backendApiClientProvider))
              .invoices();
      for (final invoice in invoices) {
        if (invoice.invoiceNo == invoiceNo ||
            invoice.id.toString() == invoiceNo) {
          return invoice;
        }
      }
      return null;
    } on BackendConnectionException {
      return db.hmsDao.getInvoiceById(invoiceNo);
    }
  }
  return db.hmsDao.getInvoiceById(invoiceNo);
});

// ── Audit Logs Provider ─────────────────────────────────────────────────────

final auditLogsProvider = FutureProvider<List<AuditLogModel>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return db.hmsDao.getAllAuditLogs();
});

// ── Dashboard Aggregates Provider ───────────────────────────────────────────

final dashboardStatsProvider =
    FutureProvider<Map<String, dynamic>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !const {'ADMIN', 'HOSPITAL_ADMIN', 'HOSPITAL_SUPER_ADMIN'}
          .contains(user!.role.trim().toUpperCase().replaceAll(' ', '_'))) {
    return const {};
  }
  final db = ref.watch(appDatabaseProvider);
  final today = DateTime.now().toIso8601String().substring(0, 10);
  final local = await db.hmsDao.getDashboardStats(targetDate: today);
  if (!_remoteEnabled(ref)) return local;
  try {
    final remote = await HmsRemoteRepository(ref.read(backendApiClientProvider))
        .dashboardStats(date: today);
    final bedOcc = (remote['bedOccupancy'] as Map<String, dynamic>?) ?? {};
    return {
      ...local,
      'todayOpdPatients':
          remote['todayOpdPatients'] ?? local['todayOpdPatients'],
      'todayRevenuePaise':
          remote['todayRevenuePaise'] ?? local['todayRevenuePaise'],
      'todayRevenue': remote['todayRevenue'] ?? local['todayRevenue'],
      'pendingLabOrders':
          remote['pendingLabTests'] ?? local['pendingLabOrders'],
      'todayOpdVisits': remote['todayOpdVisits'] ?? local['todayOpdVisits'],
      'todayAppointments':
          remote['todayAppointments'] ?? local['todayAppointments'],
      'currentAdmissions':
          remote['currentAdmissions'] ?? local['currentAdmissions'],
      'lowStockMedicines':
          remote['lowStockMedicines'] ?? local['lowStockMedicines'],
      'totalBeds': bedOcc['totalBeds'] ?? local['totalBeds'],
      'occupiedBeds': bedOcc['occupiedBeds'] ?? local['occupiedBeds'],
      'availableBeds': bedOcc['availableBeds'] ?? local['availableBeds'],
      'occupancyPercentage':
          bedOcc['occupancyPercentage'] ?? local['occupancyPercentage'],
    };
  } on BackendConnectionException {
    return local;
  }
});

// ── Reports Aggregates Provider ─────────────────────────────────────────────

final reportsDataProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !const {'ADMIN', 'HOSPITAL_ADMIN', 'HOSPITAL_SUPER_ADMIN', 'ACCOUNTS'}
          .contains(user!.role.trim().toUpperCase().replaceAll(' ', '_'))) {
    return const {};
  }
  final db = ref.watch(appDatabaseProvider);
  final now = DateTime.now();
  final firstOfMonth = DateTime(now.year, now.month, 1);
  final from = _dateOnly(firstOfMonth);
  final to = _dateOnly(now);
  final local = await db.hmsDao.getReportsData();
  final generatedAt = now.toIso8601String();
  final deptListWithDate =
      (local['departments'] as List<Map<String, dynamic>>).map((dept) {
    return {
      ...dept,
      'reportFrom': from,
      'reportTo': to,
      'generatedAt': generatedAt,
    };
  }).toList();

  if (!_remoteEnabled(ref)) {
    return {
      ...local,
      'departments': deptListWithDate,
      'reportFrom': from,
      'reportTo': to,
      'generatedAt': generatedAt,
    };
  }
  try {
    final remote = await HmsRemoteRepository(ref.read(backendApiClientProvider))
        .reportSummary(from: from, to: to);
    return {
      ...local,
      'departments': deptListWithDate,
      'totalRevenuePaise': remote['revenuePaise'],
      'totalDuePaise':
          remote['currentOutstandingPaise'] ?? local['totalDuePaise'],
      'reportFrom': from,
      'reportTo': to,
      'generatedAt': generatedAt,
    };
  } on BackendConnectionException {
    return {
      ...local,
      'departments': deptListWithDate,
      'reportFrom': from,
      'reportTo': to,
      'generatedAt': generatedAt,
    };
  }
});

bool _remoteEnabled(Ref ref) =>
    ref.watch(backendApiClientProvider).isConfigured &&
    (ref.watch(sessionProvider).user?.isHospitalScopedRemote ?? false);

bool _isNurse(Ref ref) =>
    (ref.watch(sessionProvider).user?.role.toLowerCase() ?? '') == 'nurse';

IpdAdmissionModel _nurseSafeAdmission(IpdAdmissionModel admission) {
  return admission.nurseSafeView();
}

String _dateOnly(DateTime value) => '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
