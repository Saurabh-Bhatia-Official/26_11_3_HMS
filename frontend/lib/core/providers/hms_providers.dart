import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/cache/tenant_cache.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/opd_remote_api_client.dart';

export 'package:hospital_management/features/patients/patients_provider.dart';

// ── Staff Providers ─────────────────────────────────────────────────────────

final staffListProvider = FutureProvider<List<StaffModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <StaffModel>[],
    remote: (hospitalKey, repo) async {
      final remoteStaff = await repo.staff();
      await db.hmsDao.syncRemoteStaffCache(
        remoteStaff,
        hospitalKey: hospitalKey,
      );
      return remoteStaff;
    },
    local: (hospitalKey) => db.hmsDao.getAllStaff(hospitalKey: hospitalKey),
  );
});

final staffDepartmentsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) {
  return _withScopedHospital(
    ref,
    emptyValue: const <Map<String, dynamic>>[],
    load: (ctx) async {
      if (!ctx.remoteEnabled) return const <Map<String, dynamic>>[];
      final merged = <String, Map<String, dynamic>>{};
      try {
        final staffDepts = await ctx.remoteRepo.staffDepartments();
        for (final row in staffDepts) {
          final name = row['name']?.toString().trim() ?? '';
          if (name.isEmpty || row['active'] == false) continue;
          merged[name.toLowerCase()] = {
            'name': name,
            'staffDepartmentId': (row['id'] as num?)?.toInt(),
          };
        }
      } on BackendConnectionException {
        return const <Map<String, dynamic>>[];
      } on BackendApiException {
        // Non-admin roles may not access /api/staff/departments.
      }
      try {
        final hospDepts = await ctx.remoteRepo.hospitalDepartments();
        for (final row in hospDepts) {
          final name = row['name']?.toString().trim() ?? '';
          if (name.isEmpty || row['active'] == false) continue;
          merged.putIfAbsent(
            name.toLowerCase(),
            () => {
              'name': name,
              'departmentUuid': row['id']?.toString(),
            },
          );
        }
      } on BackendConnectionException {
        // Keep whatever was already collected.
      } on BackendApiException {
        // Keep whatever was already collected.
      }
      final list = merged.values.toList()
        ..sort((a, b) => (a['name'] as String)
            .toLowerCase()
            .compareTo((b['name'] as String).toLowerCase()));
      return list;
    },
  );
});

/// Canonical online IPD assignment choices. The membership UUID, rather than a
/// staff display label, is sent to the admission API.
final ipdDoctorMembershipsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) {
  return _withScopedHospital(
    ref,
    emptyValue: const <Map<String, dynamic>>[],
    load: (ctx) async {
      if (!ctx.remoteEnabled) return const [];
      final response = await ref.read(backendApiClientProvider).get(
        '/api/v1/doctors',
        query: const {'active': 'true', 'page': '0', 'size': '100'},
      );
      ctx.guard.assertStillActive();
      if (response is! Map || response['items'] is! List) return const [];
      final rootMap = Map<String, dynamic>.from(response);
      if (!TenantScope.snapshotMatchesHospitalKey(rootMap, ctx.hospitalKey)) {
        throw const TenantContextException(
          'Rejected remote doctors response belonging to a different hospital.',
        );
      }
      final result = <Map<String, dynamic>>[];
      for (final item in (response['items'] as List).whereType<Map>()) {
        final map = Map<String, dynamic>.from(item);
        if (!TenantScope.snapshotMatchesHospitalKey(map, ctx.hospitalKey)) {
          throw const TenantContextException(
            'Rejected doctor membership belonging to a different hospital.',
          );
        }
        if (map['active'] == true && map['membershipId'] is String) {
          result.add(map);
        }
      }
      return result;
    },
  );
});

// ── Beds Providers ──────────────────────────────────────────────────────────

final bedsListProvider = FutureProvider<List<BedModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <BedModel>[],
    remote: (hospitalKey, repo) async {
      final remoteBeds = await repo.beds();
      await db.hmsDao.upsertRemoteBedsCache(
        remoteBeds,
        hospitalKey: hospitalKey,
      );
      return db.hmsDao.getAllBeds(hospitalKey: hospitalKey);
    },
    local: (hospitalKey) => db.hmsDao.getAllBeds(hospitalKey: hospitalKey),
  );
});

// ── Appointments Providers ──────────────────────────────────────────────────

final appointmentsListProvider = FutureProvider<List<AppointmentModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <AppointmentModel>[],
    remote: (hospitalKey, repo) async {
      try {
        final remoteApts = await repo.appointments();
        await db.hmsDao.upsertRemoteAppointmentsCache(
          remoteApts,
          hospitalKey: hospitalKey,
        );
      } on BackendConnectionException {
        // Keep the local appointment list available while offline.
      } on BackendApiException catch (e) {
        if (e.statusCode != 403) rethrow;
      }
      return db.hmsDao.getAllAppointments(hospitalKey: hospitalKey);
    },
    local: (hospitalKey) =>
        db.hmsDao.getAllAppointments(hospitalKey: hospitalKey),
  );
});

// ── OPD Visits Providers ────────────────────────────────────────────────────

final opdQueueProvider = FutureProvider<List<OpdVisitModel>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !remoteRoleCanAccessModule(user!.role, Modules.opd)) {
    return const [];
  }
  final db = ref.watch(appDatabaseProvider);
  return _withScopedHospital(
    ref,
    emptyValue: const <OpdVisitModel>[],
    load: (ctx) async {
      final local =
          await db.hmsDao.getAllOpdVisits(hospitalKey: ctx.hospitalKey);
      ctx.guard.assertStillActive();
      if (!ctx.remoteEnabled) return local;
      try {
        final remote = await ctx.opdClient.queue();
        ctx.guard.assertStillActive();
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
    },
  );
});

final opdVisitDetailProvider =
    FutureProvider.family<OpdVisitModel?, int>((ref, id) {
  final db = ref.watch(appDatabaseProvider);
  return _withScopedHospital(
    ref,
    emptyValue: null,
    load: (ctx) async {
      final local =
          await db.hmsDao.getOpdVisitById(id, hospitalKey: ctx.hospitalKey);
      ctx.guard.assertStillActive();
      if (local == null || !ctx.remoteEnabled) return local;
      try {
        final api = ctx.opdClient;
        final results = await Future.wait([
          api.consultationByUuid(local.uuid),
          api.vitalsByUuid(local.uuid),
        ]);
        ctx.guard.assertStillActive();
        final c = results[0] is Map ? results[0] as Map : const {};
        final v = results[1] is Map ? results[1] as Map : const {};
        final tempC = (v['temperatureC'] as num?)?.toDouble();
        final tempF = tempC == null
            ? local.temp
            : ((tempC * 9 / 5) + 32).toStringAsFixed(1);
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
    },
  );
});

// ── IPD Admissions Providers ────────────────────────────────────────────────

final ipdAdmissionsListProvider =
    FutureProvider<List<IpdAdmissionModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final nurse = _isNurse(ref);
  return _withScopedHospital(
    ref,
    emptyValue: const <IpdAdmissionModel>[],
    load: (ctx) async {
      if (ctx.remoteEnabled) {
        try {
          final remote = await ref
              .read(backendApiClientProvider)
              .get('/api/ipd/admissions');
          ctx.guard.assertStillActive();

          if (remote is List) {
            for (final item in remote.whereType<Map>()) {
              ctx.guard.assertStillActive();
              final map = Map<String, dynamic>.from(item);
              if (!TenantScope.snapshotMatchesHospitalKey(
                  map, ctx.hospitalKey)) {
                throw const TenantContextException(
                  'Rejected remote IPD admission belonging to a different hospital.',
                );
              }
              await db.hmsDao.insertRemoteIpdAdmission(
                map,
                nurse: nurse,
                hospitalKey: ctx.hospitalKey,
              );
            }
          }
        } on BackendConnectionException {
          // Keep showing local-first admissions while disconnected.
        }
      }

      ctx.guard.assertStillActive();
      final admissions =
          await db.hmsDao.getAllIpdAdmissions(hospitalKey: ctx.hospitalKey);
      return nurse ? admissions.map(_nurseSafeAdmission).toList() : admissions;
    },
  );
});

final ipdAdmissionDetailProvider =
    FutureProvider.family<IpdAdmissionModel?, int>((ref, id) {
  final db = ref.watch(appDatabaseProvider);
  final nurse = _isNurse(ref);
  return _withScopedHospital(
    ref,
    emptyValue: null,
    load: (ctx) async {
      final initialAdmission = await db.hmsDao.getIpdAdmissionById(
        id,
        hospitalKey: ctx.hospitalKey,
      );
      ctx.guard.assertStillActive();
      if (initialAdmission == null) return null;

      var admission = initialAdmission;
      if (ctx.remoteEnabled && admission.uuid.isNotEmpty) {
        try {
          final remote = await ref
              .read(backendApiClientProvider)
              .get('/api/ipd/admissions/${admission.uuid}');
          ctx.guard.assertStillActive();

          if (remote is Map) {
            final map = Map<String, dynamic>.from(remote);
            if (!TenantScope.snapshotMatchesHospitalKey(map, ctx.hospitalKey)) {
              throw const TenantContextException(
                'Rejected remote IPD detail belonging to a different hospital.',
              );
            }
            if (map['uuid']?.toString() == admission.uuid) {
              final discharge = map['discharge'];
              if (discharge is Map) {
                await db.hmsDao.mergeRemoteIpdDischarge(
                  admission.uuid,
                  Map<String, dynamic>.from(discharge),
                  treatments: map['treatments'] is List
                      ? (map['treatments'] as List)
                          .whereType<Map>()
                          .map((row) => Map<String, dynamic>.from(row))
                          .toList()
                      : const [],
                  nurse: nurse,
                  hospitalKey: ctx.hospitalKey,
                );
                ctx.guard.assertStillActive();
                admission = await db.hmsDao.getIpdAdmissionById(
                      id,
                      hospitalKey: ctx.hospitalKey,
                    ) ??
                    admission;
              }
            }
          }
        } on BackendConnectionException {
          // Keep the complete local record available during offline use.
        } on BackendApiException catch (error) {
          if (error.statusCode != 404) rethrow;
        }
      }

      return nurse ? _nurseSafeAdmission(admission) : admission;
    },
  );
});

// ── Lab Orders Providers ────────────────────────────────────────────────────

final labOrdersListProvider = FutureProvider<List<LabOrderModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <LabOrderModel>[],
    remote: (hospitalKey, repo) async {
      final remoteOrders = await repo.labOrders();
      await db.hmsDao.upsertRemoteLabOrdersCache(
        remoteOrders,
        hospitalKey: hospitalKey,
      );
      return db.hmsDao.getAllLabOrders(hospitalKey: hospitalKey);
    },
    local: (hospitalKey) => db.hmsDao.getAllLabOrders(hospitalKey: hospitalKey),
  );
});

final labOrderDetailProvider =
    FutureProvider.family<LabOrderModel?, String>((ref, orderNo) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: null,
    remote: (hospitalKey, repo) async {
      final orders = await repo.labOrders();
      await db.hmsDao.upsertRemoteLabOrdersCache(
        orders,
        hospitalKey: hospitalKey,
      );
      for (final order in orders) {
        if (order.orderNo == orderNo) return order;
      }
      return db.hmsDao.getLabOrderById(orderNo, hospitalKey: hospitalKey);
    },
    local: (hospitalKey) =>
        db.hmsDao.getLabOrderById(orderNo, hospitalKey: hospitalKey),
  );
});

// ── Pharmacy Providers ──────────────────────────────────────────────────────

final medicinesListProvider = FutureProvider<List<MedicineModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <MedicineModel>[],
    remote: (hospitalKey, repo) async {
      final meds = await repo.medicines();
      await db.hmsDao.upsertRemoteMedicinesCache(
        meds,
        hospitalKey: hospitalKey,
      );
      return meds;
    },
    local: (hospitalKey) => db.hmsDao.getAllMedicines(hospitalKey: hospitalKey),
  );
});

final lowStockMedicinesProvider =
    FutureProvider<List<MedicineModel>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !remoteRoleCanAccessModule(user!.role, Modules.pharmacy)) {
    return const [];
  }
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <MedicineModel>[],
    remote: (_, repo) => repo.lowStockMedicines(),
    local: (hospitalKey) =>
        db.hmsDao.getLowStockMedicines(hospitalKey: hospitalKey),
  );
});

final nearExpiryBatchesProvider =
    FutureProvider<List<MedicineBatchModel>>((ref) async {
  final user = ref.watch(sessionProvider).user;
  if (user?.isRemote == true &&
      !remoteRoleCanAccessModule(user!.role, Modules.pharmacy)) {
    return const [];
  }
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <MedicineBatchModel>[],
    remote: (_, repo) => repo.nearExpiryBatches(),
    local: (hospitalKey) =>
        db.hmsDao.getNearExpiryBatches(hospitalKey: hospitalKey),
  );
});

final allBatchesProvider = FutureProvider<List<MedicineBatchModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <MedicineBatchModel>[],
    remote: (hospitalKey, repo) async {
      final rows = await repo.batches();
      await db.hmsDao.upsertRemoteBatchesCache(rows, hospitalKey: hospitalKey);
      return rows;
    },
    local: (hospitalKey) => db.hmsDao.getAllBatches(hospitalKey: hospitalKey),
  );
});

final allSuppliersProvider = FutureProvider<List<SupplierModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <SupplierModel>[],
    remote: (hospitalKey, repo) async {
      final rows = await repo.suppliers();
      await db.hmsDao.upsertRemoteSuppliersCache(
        rows,
        hospitalKey: hospitalKey,
      );
      return rows;
    },
    local: (hospitalKey) => db.hmsDao.getAllSuppliers(hospitalKey: hospitalKey),
  );
});

final allPurchasesProvider = FutureProvider<List<PurchaseOrderModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _withScopedHospital(
    ref,
    emptyValue: const <PurchaseOrderModel>[],
    load: (ctx) => db.hmsDao.getAllPurchases(hospitalKey: ctx.hospitalKey),
  );
});

final allStockAdjustmentsProvider =
    FutureProvider<List<StockAdjustmentModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <StockAdjustmentModel>[],
    remote: (_, repo) => repo.stockAdjustments(),
    local: (hospitalKey) =>
        db.hmsDao.getAllStockAdjustments(hospitalKey: hospitalKey),
  );
});

// ── Billing Providers ───────────────────────────────────────────────────────

final invoicesListProvider = FutureProvider<List<InvoiceModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: const <InvoiceModel>[],
    remote: (hospitalKey, repo) async {
      final remoteInvoices = await repo.invoices();
      await db.hmsDao.upsertRemoteInvoicesCache(
        remoteInvoices,
        hospitalKey: hospitalKey,
      );
      return db.hmsDao.getAllInvoices(hospitalKey: hospitalKey);
    },
    local: (hospitalKey) => db.hmsDao.getAllInvoices(hospitalKey: hospitalKey),
  );
});

final invoiceDetailProvider =
    FutureProvider.family<InvoiceModel?, String>((ref, invoiceNo) {
  final db = ref.watch(appDatabaseProvider);
  return _loadRemoteOrLocal(
    ref,
    emptyValue: null,
    remote: (hospitalKey, repo) async {
      final invoices = await repo.invoices();
      await db.hmsDao.upsertRemoteInvoicesCache(
        invoices,
        hospitalKey: hospitalKey,
      );
      for (final invoice in invoices) {
        if (invoice.invoiceNo == invoiceNo ||
            invoice.id.toString() == invoiceNo) {
          return invoice;
        }
      }
      return db.hmsDao.getInvoiceById(invoiceNo, hospitalKey: hospitalKey);
    },
    local: (hospitalKey) =>
        db.hmsDao.getInvoiceById(invoiceNo, hospitalKey: hospitalKey),
  );
});

// ── Audit Logs Provider ─────────────────────────────────────────────────────

final auditLogsProvider =
    FutureProvider.autoDispose<List<AuditLogModel>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return _withScopedHospital(
    ref,
    emptyValue: const <AuditLogModel>[],
    load: (ctx) => db.hmsDao.getAllAuditLogs(hospitalKey: ctx.hospitalKey),
  );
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
  return _withScopedHospital(
    ref,
    emptyValue: _emptyDashboardMap,
    load: (ctx) async {
      final local = await db.hmsDao.getDashboardStats(
        targetDate: today,
        hospitalKey: ctx.hospitalKey,
      );
      ctx.guard.assertStillActive();

      Map<String, dynamic> resolved = local;
      if (ctx.remoteEnabled) {
        try {
          final remote = await ctx.remoteRepo.dashboardStats(date: today);
          ctx.guard.assertStillActive();
          final bedOcc =
              (remote['bedOccupancy'] as Map<String, dynamic>?) ?? {};
          resolved = {
            ...local,
            'todayOpdPatients':
                remote['todayOpdPatients'] ?? local['todayOpdPatients'],
            'todayRevenuePaise':
                remote['todayRevenuePaise'] ?? local['todayRevenuePaise'],
            'todayRevenue': remote['todayRevenue'] ?? local['todayRevenue'],
            'pendingLabOrders':
                remote['pendingLabTests'] ?? local['pendingLabOrders'],
            'todayOpdVisits':
                remote['todayOpdVisits'] ?? local['todayOpdVisits'],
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
          resolved = local;
        }
      }

      ref.read(tenantCacheCoordinatorProvider).dataCache.putIfCurrent(
            expectedHospitalKey: ctx.hospitalKey,
            currentHospitalKey: ctx.guard.readLatestHospitalKey(),
            key: 'hms_dashboard_stats:$today',
            value: resolved,
          );
      return resolved;
    },
  );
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
  final generatedAt = now.toIso8601String();
  final emptyReports = _emptyReportsMap(from, to, generatedAt);

  return _withScopedHospital(
    ref,
    emptyValue: emptyReports,
    load: (ctx) async {
      final local =
          await db.hmsDao.getReportsData(hospitalKey: ctx.hospitalKey);
      ctx.guard.assertStillActive();

      final deptListWithDate =
          (local['departments'] as List<Map<String, dynamic>>).map((dept) {
        return {
          ...dept,
          'reportFrom': from,
          'reportTo': to,
          'generatedAt': generatedAt,
        };
      }).toList();

      Map<String, dynamic> resolved = {
        ...local,
        'departments': deptListWithDate,
        'reportFrom': from,
        'reportTo': to,
        'generatedAt': generatedAt,
      };

      if (ctx.remoteEnabled) {
        try {
          final remote = await ctx.remoteRepo.reportSummary(from: from, to: to);
          ctx.guard.assertStillActive();
          resolved = {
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
          // Retain local reports slice when offline.
        }
      }

      ref.read(tenantCacheCoordinatorProvider).dataCache.putIfCurrent(
            expectedHospitalKey: ctx.hospitalKey,
            currentHospitalKey: ctx.guard.readLatestHospitalKey(),
            key: 'hms_reports:$from:$to',
            value: resolved,
          );
      return resolved;
    },
  );
});

class _ScopedProviderCall {
  const _ScopedProviderCall({
    required this.hospitalKey,
    required this.guard,
    required this.remoteEnabled,
    required this.backendApi,
  });

  final String hospitalKey;
  final TenantLiveGuard guard;
  final bool remoteEnabled;
  final BackendApiClient backendApi;

  HmsRemoteRepository get remoteRepo => HmsRemoteRepository(
        backendApi,
        expectedHospitalKey: hospitalKey,
        activeHospitalKeyReader: guard.readLatestHospitalKey,
      );

  OpdRemoteApiClient get opdClient => OpdRemoteApiClient(
        backendApi,
        expectedHospitalKey: hospitalKey,
        activeHospitalKeyReader: guard.readLatestHospitalKey,
      );
}

String? _watchHospitalKey(Ref ref) {
  final key = ref.watch(activeHospitalKeyProvider);
  if (!TenantScope.isScopedHospitalKey(key)) return null;
  return key!.trim();
}

Future<T> _withScopedHospital<T>(
  Ref ref, {
  required T emptyValue,
  required Future<T> Function(_ScopedProviderCall ctx) load,
}) async {
  final hospitalKey = _watchHospitalKey(ref);
  final backendApi = ref.watch(backendApiClientProvider);
  final session = ref.watch(sessionProvider);
  if (hospitalKey == null) return emptyValue;

  final guard = TenantLiveGuard(ref, hospitalKey);
  final remoteEnabled = backendApi.isConfigured &&
      (session.user?.isHospitalScopedRemote ?? false) &&
      (hospitalKey.startsWith('uuid:') || hospitalKey.startsWith('online_id:'));

  final ctx = _ScopedProviderCall(
    hospitalKey: hospitalKey,
    guard: guard,
    remoteEnabled: remoteEnabled,
    backendApi: backendApi,
  );
  final result = await load(ctx);
  guard.assertStillActive();
  return result;
}

Future<T> _loadRemoteOrLocal<T>(
  Ref ref, {
  required T emptyValue,
  required Future<T> Function(String hospitalKey, HmsRemoteRepository repo)
      remote,
  required Future<T> Function(String hospitalKey) local,
}) =>
    _withScopedHospital(
      ref,
      emptyValue: emptyValue,
      load: (ctx) async {
        if (ctx.remoteEnabled) {
          try {
            final result = await remote(ctx.hospitalKey, ctx.remoteRepo);
            ctx.guard.assertStillActive();
            return result;
          } on BackendConnectionException {
            return local(ctx.hospitalKey);
          }
        }
        return local(ctx.hospitalKey);
      },
    );

bool _isNurse(Ref ref) =>
    (ref.watch(sessionProvider).user?.role.toLowerCase() ?? '') == 'nurse';

IpdAdmissionModel _nurseSafeAdmission(IpdAdmissionModel admission) {
  return admission.nurseSafeView();
}

const Map<String, dynamic> _emptyDashboardMap = {
  'todayOpdPatients': 0,
  'todayOpdVisits': 0,
  'todayAppointments': 0,
  'currentAdmissions': 0,
  'todayRevenuePaise': 0,
  'todayRevenue': 0.0,
  'totalBeds': 0,
  'occupiedBeds': 0,
  'availableBeds': 0,
  'occupancyPercentage': 0.0,
  'pendingLabOrders': 0,
  'lowStockMedicines': 0,
};

Map<String, dynamic> _emptyReportsMap(
  String from,
  String to,
  String generatedAt,
) =>
    {
      'totalRevenuePaise': 0,
      'totalDuePaise': 0,
      'totalOpdVisits': 0,
      'totalAdmissions': 0,
      'departments': const <Map<String, dynamic>>[],
      'reportFrom': from,
      'reportTo': to,
      'generatedAt': generatedAt,
    };

String _dateOnly(DateTime value) => '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
