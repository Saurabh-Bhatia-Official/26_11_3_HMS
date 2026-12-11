import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/cache/tenant_cache.dart';
import 'package:hospital_management/core/providers/hms_providers.dart' as hms;
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/online_clinical_api.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:hospital_management/domain/entities/patient_allergy.dart';
import 'package:hospital_management/features/auth/presentation/screens/online_hospital_dashboard.dart';
import 'package:hospital_management/features/reports/presentation/screens/dashboard_screen.dart'
    as screen_dash;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospAUuid = '11111111-1111-4111-8111-111111111111';
const _hospBUuid = '22222222-2222-4222-8222-222222222222';
const _hospAKey = 'uuid:$_hospAUuid';
const _hospBKey = 'uuid:$_hospBUuid';

class _MemoryOnlineTokenStore implements OnlineTokenStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

Future<void> _seedHospitalOperationalData(
  AppDatabase db, {
  required String hospitalKey,
  required String staffName,
  required String bedNo,
  required String patientName,
  required String uhid,
  required String orderNo,
  required String medicineName,
  required String invoiceNo,
  required int revenuePaise,
}) async {
  final today = DateTime.now().toIso8601String().substring(0, 10);
  await db.hmsDao.insertStaff(
    StaffModel(
      id: 0,
      uuid: 'st-$uhid',
      name: staffName,
      role: 'Doctor',
      regNo: 'REG-$uhid',
      department: 'General Medicine',
      phone: '9990001111',
      email: '$uhid@test.local',
      feePaise: 50000,
      status: 'Active',
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertBed(
    BedModel(
      id: 0,
      bedNo: bedNo,
      ward: 'General',
      type: 'General',
      tariffPaise: 150000,
      status: 'Available',
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertAppointment(
    AppointmentModel(
      id: 0,
      tokenNo: 'T-01',
      patientName: patientName,
      uhid: uhid,
      doctorName: staffName,
      department: 'General Medicine',
      date: today,
      timeSlot: '10:00 AM',
      status: 'Scheduled',
      visitType: 'New',
      notes: '',
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertOpdVisit(
    OpdVisitModel(
      id: 0,
      tokenNo: 'T-01',
      patientName: patientName,
      uhid: uhid,
      doctorName: staffName,
      department: 'General Medicine',
      ageGender: '30Y / M',
      status: 'Waiting',
      complaint: 'Checkup',
      history: '',
      examination: '',
      diagnosis: '',
      advice: '',
      bpSys: '120',
      bpDia: '80',
      pulse: '72',
      temp: '98.6',
      spo2: '99',
      weight: '70',
      height: '170',
      medications: const [],
      visitDate: today,
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertIpdAdmission(
    IpdAdmissionModel(
      id: 0,
      patientName: patientName,
      uhid: uhid,
      ward: 'General',
      bedNo: bedNo,
      doctorName: staffName,
      admitDate: today,
      days: 1,
      diagnosis: 'Observation',
      status: 'Admitted',
      depositPaise: 0,
      notes: const [],
      medications: const [],
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertLabOrder(
    LabOrderModel(
      id: 0,
      orderNo: orderNo,
      patientName: patientName,
      uhid: uhid,
      testName: 'CBC',
      doctorName: staffName,
      sampleType: 'Blood',
      priority: 'Routine',
      status: 'Pending',
      orderedAt: today,
      parameters: const [],
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertMedicine(
    MedicineModel(
      id: 0,
      name: medicineName,
      genericName: medicineName,
      category: 'Tablet',
      stockQty: 5,
      reorderLevel: 20,
      unit: 'Tab',
      supplier: 'Supplier $uhid',
      mrpPaise: 5000,
    ),
    hospitalKey: hospitalKey,
  );
  await db.hmsDao.insertInvoice(
    InvoiceModel(
      id: 0,
      invoiceNo: invoiceNo,
      patientName: patientName,
      uhid: uhid,
      billType: 'OPD',
      subtotalPaise: revenuePaise,
      taxPaise: 0,
      totalPaise: revenuePaise,
      paidPaise: revenuePaise,
      duePaise: 0,
      paymentMode: 'Cash',
      status: 'Paid',
      dateTime: today,
      items: const [],
    ),
    hospitalKey: hospitalKey,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues(const {});

  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
  });

  tearDown(() async {
    await db.close();
  });

  group('Step 5 HMS & Dashboard Provider Isolation', () {
    test(
        'local HMS providers, dashboard aggregates, and reports stay isolated across hospitals and clear when unauthenticated',
        () async {
      await _seedHospitalOperationalData(
        db,
        hospitalKey: 'local_id:1',
        staffName: 'Dr. Alpha',
        bedNo: 'B-101',
        patientName: 'Patient Alpha',
        uhid: 'U-100',
        orderNo: 'LAB-100',
        medicineName: 'AlphaMed',
        invoiceNo: 'INV-100',
        revenuePaise: 120000,
      );
      await _seedHospitalOperationalData(
        db,
        hospitalKey: 'local_id:2',
        staffName: 'Dr. Beta',
        bedNo: 'B-201',
        patientName: 'Patient Beta',
        uhid: 'U-200',
        orderNo: 'LAB-200',
        medicineName: 'BetaMed',
        invoiceNo: 'INV-200',
        revenuePaise: 450000,
      );

      final activeCtx = StateProvider<TenantHospitalContext?>((ref) => null);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeTenantContextProvider.overrideWith((ref) => ref.watch(activeCtx)),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      // 1. Unauthenticated state returns safe empty defaults and never leaks DB data
      expect(await container.read(hms.staffListProvider.future), isEmpty);
      expect(await container.read(hms.bedsListProvider.future), isEmpty);
      expect(await container.read(hms.appointmentsListProvider.future), isEmpty);
      expect(await container.read(hms.opdQueueProvider.future), isEmpty);
      expect(await container.read(hms.ipdAdmissionsListProvider.future), isEmpty);
      expect(await container.read(hms.labOrdersListProvider.future), isEmpty);
      expect(await container.read(hms.medicinesListProvider.future), isEmpty);
      expect(await container.read(hms.invoicesListProvider.future), isEmpty);
      expect(await container.read(hms.auditLogsProvider.future), isEmpty);

      final unauthScreenDash =
          await container.read(screen_dash.dashboardStatsProvider.future);
      expect(unauthScreenDash.todayRevenuePaise, 0);
      expect(unauthScreenDash.totalBeds, 0);

      // 2. Switch to Hospital A (local_id:1)
      container.read(activeCtx.notifier).state =
          TenantHospitalContext.local(1, hospitalName: 'Hospital Alpha');

      final staffA = await container.read(hms.staffListProvider.future);
      expect(staffA.map((s) => s.name), ['Dr. Alpha']);
      final bedsA = await container.read(hms.bedsListProvider.future);
      expect(bedsA.map((b) => b.bedNo), ['B-101']);
      final medsA = await container.read(hms.medicinesListProvider.future);
      expect(medsA.map((m) => m.name), ['AlphaMed']);
      final invA = await container.read(hms.invoicesListProvider.future);
      expect(invA.map((i) => i.invoiceNo), ['INV-100']);

      final dashMapA = await container.read(hms.dashboardStatsProvider.future);
      expect(dashMapA['todayRevenuePaise'], 120000);
      expect(dashMapA['totalBeds'], 1);

      final dashScreenA =
          await container.read(screen_dash.dashboardStatsProvider.future);
      expect(dashScreenA.todayRevenuePaise, 120000);
      expect(dashScreenA.todayAppointments, 1);

      final reportsA = await container.read(hms.reportsDataProvider.future);
      expect(reportsA['totalRevenuePaise'], 120000);

      // 3. Switch to Hospital B (local_id:2) -> providers rebuild automatically
      container.read(activeCtx.notifier).state =
          TenantHospitalContext.local(2, hospitalName: 'Hospital Beta');

      final staffB = await container.read(hms.staffListProvider.future);
      expect(staffB.map((s) => s.name), ['Dr. Beta']);
      final bedsB = await container.read(hms.bedsListProvider.future);
      expect(bedsB.map((b) => b.bedNo), ['B-201']);
      final medsB = await container.read(hms.medicinesListProvider.future);
      expect(medsB.map((m) => m.name), ['BetaMed']);
      final invB = await container.read(hms.invoicesListProvider.future);
      expect(invB.map((i) => i.invoiceNo), ['INV-200']);

      final dashMapB = await container.read(hms.dashboardStatsProvider.future);
      expect(dashMapB['todayRevenuePaise'], 450000);
      final dashScreenB =
          await container.read(screen_dash.dashboardStatsProvider.future);
      expect(dashScreenB.todayRevenuePaise, 450000);

      final reportsB = await container.read(hms.reportsDataProvider.future);
      expect(reportsB['totalRevenuePaise'], 450000);

      // 4. Logout / unauthenticated clears active provider state again
      container.read(activeCtx.notifier).state = null;
      expect(await container.read(hms.staffListProvider.future), isEmpty);
      expect(
        (await container.read(hms.reportsDataProvider.future))['totalRevenuePaise'],
        0,
      );
    });

    test(
        'stale async remote response after hospital switch cannot overwrite active hospital provider state',
        () async {
      final hospitalAStarted = Completer<void>();
      final hospitalARelease = Completer<void>();

      final mockClient = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/staff') {
            if (!hospitalAStarted.isCompleted) {
              hospitalAStarted.complete();
              await hospitalARelease.future;
              return http.Response(
                jsonEncode([
                  {
                    'id': 1,
                    'uuid': 'st-a',
                    'name': 'Remote Dr. A',
                    'role': 'DOCTOR',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  }
                ]),
                200,
              );
            }
            return http.Response(
              jsonEncode([
                {
                  'id': 2,
                  'uuid': 'st-b',
                  'name': 'Remote Dr. B',
                  'role': 'DOCTOR',
                  'active': true,
                  'hospitalUuid': _hospBUuid,
                }
              ]),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );

      final activeCtx = StateProvider<TenantHospitalContext?>(
        (ref) => const TenantHospitalContext(
          hospitalKey: _hospAKey,
          onlineHospitalId: '1001',
          hospitalUuid: _hospAUuid,
          hospitalName: 'Remote A',
          isOnline: true,
        ),
      );
      const sessionState = SessionState(
        isAuthenticated: true,
        user: SessionUser(
          id: 1,
          uuid: 'u1',
          username: 'admin',
          fullName: 'Admin',
          role: 'HOSPITAL_SUPER_ADMIN',
          email: 'a@test.local',
          isRemote: true,
          hospitalId: 1001,
          hospitalUuid: _hospAUuid,
        ),
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(mockClient),
          sessionProvider.overrideWith(
            (ref) => SessionNotifier(db, mockClient)..state = sessionState,
          ),
          activeTenantContextProvider
              .overrideWith((ref) => ref.watch(activeCtx)),
        ],
      );
      addTearDown(container.dispose);

      // Kick off slow Hospital A request via direct guarded repository AND via provider
      final guardedRepoFutureA = container
          .read(hmsRemoteRepositoryProvider)
          .staff();
      final sub = container.listen(hms.staffListProvider, (_, __) {});
      addTearDown(sub.close);
      await hospitalAStarted.future;

      // Switch active hospital to B before Hospital A's network call returns
      container.read(activeCtx.notifier).state = const TenantHospitalContext(
        hospitalKey: _hospBKey,
        onlineHospitalId: '2002',
        hospitalUuid: _hospBUuid,
        hospitalName: 'Remote B',
        isOnline: true,
      );

      final staffB = await container.read(hms.staffListProvider.future);
      expect(staffB.map((s) => s.name), ['Remote Dr. B']);

      // Now release delayed Hospital A response
      hospitalARelease.complete();
      await expectLater(
        guardedRepoFutureA,
        throwsA(isA<TenantContextException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Hospital B provider state stays uncorrupted
      expect(
        container.read(hms.staffListProvider).value?.map((s) => s.name),
        ['Remote Dr. B'],
      );
    });
  });

  group('Step 5 Patient Search, List & Mutation Isolation', () {
    test(
        'patientListProvider, selectedPatientProvider, and patientAllergiesProvider stay isolated and reset search/page on switch',
        () async {
      final activeCtx = StateProvider<TenantHospitalContext?>(
        (ref) => TenantHospitalContext.local(1, hospitalName: 'Hosp 1'),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeTenantContextProvider
              .overrideWith((ref) => ref.watch(activeCtx)),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      // Create Patient 1 in Hospital 1 with Allergy 1
      final created1 =
          await container.read(hms.patientMutationProvider.notifier).createPatient(
                Patient(
                  id: 0,
                  uuid: '11111111-1111-4111-8111-000000000001',
                  uhid: '',
                  name: 'Alice PatientOne',
                  createdAt: DateTime(2026, 1, 1),
                ),
              );
      await container
          .read(hms.allergyMutationProvider.notifier)
          .addAllergy(PatientAllergy(
            id: 0,
            patientId: created1.id,
            allergen: 'Penicillin',
            reaction: 'Rash',
            severity: AllergySeverity.moderate,
            createdAt: DateTime(2026, 1, 1),
          ));

      // Search query & pagination set in Hospital 1
      container.read(hms.patientSearchQueryProvider.notifier).state = 'Alice';
      container.read(hms.patientListPageProvider.notifier).state = 0;

      final list1 = await container.read(hms.patientListProvider.future);
      expect(list1.map((p) => p.name), ['Alice PatientOne']);
      expect(
        (await container.read(hms.selectedPatientProvider(created1.id).future))
            ?.name,
        'Alice PatientOne',
      );
      expect(
        (await container
                .read(hms.patientAllergiesProvider(created1.id).future))
            .map((a) => a.allergen),
        ['Penicillin'],
      );

      // Switch to Hospital 2 -> search query resets cleanly, Hospital 1 records hidden
      container.read(activeCtx.notifier).state =
          TenantHospitalContext.local(2, hospitalName: 'Hosp 2');
      await Future<void>.delayed(Duration.zero);

      expect(container.read(hms.patientSearchQueryProvider), '');
      expect(container.read(hms.patientListPageProvider), 0);
      expect(await container.read(hms.patientListProvider.future), isEmpty);
      expect(
        await container.read(hms.selectedPatientProvider(created1.id).future),
        isNull,
      );
      expect(
        await container
            .read(hms.patientAllergiesProvider(created1.id).future),
        isEmpty,
      );

      // Create Patient 2 in Hospital 2 and verify isolation
      final created2 =
          await container.read(hms.patientMutationProvider.notifier).createPatient(
                Patient(
                  id: 0,
                  uuid: '22222222-2222-4222-8222-000000000002',
                  uhid: '',
                  name: 'Bob PatientTwo',
                  createdAt: DateTime(2026, 1, 1),
                ),
              );
      final list2 = await container.read(hms.patientListProvider.future);
      expect(list2.map((p) => p.name), ['Bob PatientTwo']);
      expect(created2.id, isPositive);

      // Sign out -> patient list returns empty cleanly
      container.read(activeCtx.notifier).state = null;
      expect(await container.read(hms.patientListProvider.future), isEmpty);
    });
  });

  group('Step 5 User Accounts Isolation (allUsersProvider)', () {
    test(
        'allUsersProvider scopes local users per hospital, blocks online/unauth leakage, and preserves Super Admin branch management',
        () async {
      await db.hmsDao.insertHospital(
        const HospitalModel(
          uuid: _hospAUuid,
          name: 'Branch One',
          code: 'BR1',
          type: 'Hospital',
        ),
      );
      final br2Id = await db.hmsDao.insertHospital(
        const HospitalModel(
          uuid: _hospBUuid,
          name: 'Branch Two',
          code: 'BR2',
          type: 'Hospital',
        ),
      );

      await db.createRegularUser(
        username: 'nurse_one',
        passwordHash: 'h1',
        fullName: 'Nurse One',
        role: 'Nurse',
        email: 'n1@test.local',
        hospitalId: 1,
        hospitalName: 'Branch One',
      );
      await db.createRegularUser(
        username: 'nurse_two',
        passwordHash: 'h2',
        fullName: 'Nurse Two',
        role: 'Nurse',
        email: 'n2@test.local',
        hospitalId: br2Id,
        hospitalName: 'Branch Two',
      );

      final activeCtx = StateProvider<TenantHospitalContext?>((ref) => null);
      final sessionOverride = StateProvider<SessionState>(
        (ref) => SessionState.initial,
      );
      final backendClient = BackendApiClient(baseUrl: '');

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeTenantContextProvider
              .overrideWith((ref) => ref.watch(activeCtx)),
          sessionProvider.overrideWith((ref) {
            final notifier = SessionNotifier(db, backendClient);
            notifier.state = ref.watch(sessionOverride);
            return notifier;
          }),
        ],
      );
      addTearDown(container.dispose);

      // 1. Unauthenticated -> empty
      expect(await container.read(allUsersProvider.future), isEmpty);

      // 2. Local Hospital 2 Admin -> sees ONLY Hospital 2 users (not Hospital 1 or global superadmin)
      container.read(sessionOverride.notifier).state = SessionState(
        isAuthenticated: true,
        user: SessionUser(
          id: 50,
          uuid: 'adm2',
          username: 'admin2',
          fullName: 'Admin Two',
          role: 'Admin',
          email: 'a2@test.local',
          hospitalId: br2Id,
        ),
      );
      container.read(activeCtx.notifier).state =
          TenantHospitalContext.local(br2Id, hospitalName: 'Branch Two');
      final admin2Users = await container.read(allUsersProvider.future);
      expect(admin2Users.map((u) => u.username), contains('nurse_two'));
      expect(admin2Users.map((u) => u.username), isNot(contains('nurse_one')));
      expect(admin2Users.map((u) => u.username), isNot(contains('superadmin')));

      // 3. Super Admin switched to Hospital 1 -> sees Hospital 1 users + global superadmin (not Hospital 2)
      container.read(sessionOverride.notifier).state = const SessionState(
        isAuthenticated: true,
        user: SessionUser(
          id: 0,
          uuid: 'sa',
          username: 'superadmin',
          fullName: 'Super Admin',
          role: 'Super Admin',
          email: 'sa@test.local',
          hospitalId: null,
        ),
      );
      container.read(activeCtx.notifier).state =
          TenantHospitalContext.local(1, hospitalName: 'Branch One');
      final superUsers1 = await container.read(allUsersProvider.future);
      expect(
        superUsers1.map((u) => u.username),
        containsAll(['superadmin', 'nurse_one']),
      );
      expect(superUsers1.map((u) => u.username), isNot(contains('nurse_two')));

      // 4. Online tenant -> never exposes local SQLite branch users
      container.read(activeCtx.notifier).state = const TenantHospitalContext(
        hospitalKey: _hospAKey,
        onlineHospitalId: '1001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Online A',
        isOnline: true,
      );
      expect(await container.read(allUsersProvider.future), isEmpty);
    });
  });

  group('Step 5 Online Clinical & Dashboard Providers Isolation', () {
    test(
        'online appointments, departments, doctors, and dashboard isolate per hospital, reject cross-hospital/stale payloads, and clear on logout',
        () async {
      final tokenStore = _MemoryOnlineTokenStore();
      var activeTokenHospital = '1001';
      final hospitals = {
        '1001': (uuid: _hospAUuid, name: 'Online Hosp A'),
        '2002': (uuid: _hospBUuid, name: 'Online Hosp B'),
      };

      final authApi = HospitalApiClient(
        baseUri: Uri.parse('https://auth.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-login') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final hid = body['hospitalId'] as String;
            activeTokenHospital = hid;
            final spec = hospitals[hid]!;
            return http.Response(
              jsonEncode({
                'accessToken': 'token-$hid',
                'refreshToken': 'refresh-$hid',
                'tokenType': 'Bearer',
                'expiresIn': 900,
                'user': {
                  'id': 1,
                  'username': 'admin',
                  'fullName': spec.name,
                  'role': 'HOSPITAL_SUPER_ADMIN',
                  'hospitalId': hid,
                  'hospitalUuid': spec.uuid,
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/auth/me') {
            final spec = hospitals[activeTokenHospital]!;
            return http.Response(
              jsonEncode({
                'id': 1,
                'username': 'admin',
                'fullName': spec.name,
                'role': 'HOSPITAL_SUPER_ADMIN',
                'hospitalId': activeTokenHospital,
                'hospitalUuid': spec.uuid,
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            final spec = hospitals[activeTokenHospital]!;
            return http.Response(
              jsonEncode({
                'hospitalId': activeTokenHospital,
                'hospitalUuid': spec.uuid,
                'name': spec.name,
                'code': activeTokenHospital,
                'type': 'General',
              }),
              200,
            );
          }
          if (request.url.path == '/api/auth/logout') {
            return http.Response('', 204);
          }
          return http.Response('{}', 404);
        }),
      );

      final onlineSession = OnlineHospitalSessionNotifier(
        authApi,
        tokenStore,
        autoRestore: false,
      );
      await onlineSession.restore();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          onlineHospitalSessionProvider.overrideWith((_) => onlineSession),
          onlineClinicalApiProvider.overrideWith((ref) {
            final key = ref.watch(activeHospitalKeyProvider);
            return OnlineClinicalApi(
              baseUri: Uri.parse('https://clinical.test'),
              accessToken: () => onlineSession.accessTokenForApi(),
              refreshAccessToken: () => onlineSession.refreshAccessTokenForApi(),
              expectedHospitalKey: key,
              activeHospitalKeyReader: () => ref.read(activeHospitalKeyProvider),
              client: MockClient((request) async {
                final token = request.headers['Authorization'] ?? '';
                final isA = token.contains('token-1001');
                final uuid = isA ? _hospAUuid : _hospBUuid;
                final label = isA ? 'HospA' : 'HospB';
                if (request.url.path == '/api/reports/dashboard/stats') {
                  return http.Response(
                    jsonEncode({
                      'hospitalUuid': uuid,
                      'todayAppointments': isA ? 7 : 19,
                    }),
                    200,
                  );
                }
                if (request.url.path == '/api/v1/appointments') {
                  return http.Response(
                    jsonEncode([
                      {
                        'id': isA ? 'a1' : 'b1',
                        'patientName': '$label Patient',
                        'hospitalUuid': uuid,
                      }
                    ]),
                    200,
                  );
                }
                if (request.url.path == '/api/v1/departments') {
                  return http.Response(
                    jsonEncode([
                      {
                        'id': isA ? 'da' : 'db',
                        'name': '$label Cardiology',
                        'hospitalUuid': uuid,
                      }
                    ]),
                    200,
                  );
                }
                if (request.url.path == '/api/v1/doctors') {
                  return http.Response(
                    jsonEncode([
                      {
                        'id': isA ? 'doca' : 'docb',
                        'displayName': 'Dr. $label',
                        'hospitalUuid': uuid,
                      }
                    ]),
                    200,
                  );
                }
                return http.Response('[]', 200);
              }),
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      // 1. Unauthenticated returns empty lists and 401 for stats
      expect(await container.read(onlineAppointmentsProvider.future), isEmpty);
      expect(await container.read(onlineDepartmentsProvider.future), isEmpty);
      expect(await container.read(onlineDoctorsProvider.future), isEmpty);
      await expectLater(
        container.read(onlineHospitalDashboardStatsProvider.future),
        throwsA(isA<OnlineApiException>()),
      );

      // 2. Sign into Online Hospital A
      expect(
        await onlineSession.login(
          hospitalId: '1001',
          username: 'admin',
          password: 'PasswordA9!',
        ),
        isNull,
      );
      final dashA =
          await container.read(onlineHospitalDashboardStatsProvider.future);
      expect(dashA['todayAppointments'], 7);
      final apptsA = await container.read(onlineAppointmentsProvider.future);
      expect(apptsA.single['patientName'], 'HospA Patient');
      final deptsA = await container.read(onlineDepartmentsProvider.future);
      expect(deptsA.single['name'], 'HospA Cardiology');
      final docsA = await container.read(onlineDoctorsProvider.future);
      expect(docsA.single['displayName'], 'Dr. HospA');

      // 3. Switch to Online Hospital B -> fresh hospital B clinical data only
      await onlineSession.logout();
      expect(
        await onlineSession.login(
          hospitalId: '2002',
          username: 'admin',
          password: 'PasswordB9!',
        ),
        isNull,
      );
      final dashB =
          await container.read(onlineHospitalDashboardStatsProvider.future);
      expect(dashB['todayAppointments'], 19);
      final apptsB = await container.read(onlineAppointmentsProvider.future);
      expect(apptsB.single['patientName'], 'HospB Patient');
      final deptsB = await container.read(onlineDepartmentsProvider.future);
      expect(deptsB.single['name'], 'HospB Cardiology');
      final docsB = await container.read(onlineDoctorsProvider.future);
      expect(docsB.single['displayName'], 'Dr. HospB');

      // 4. Sign out clears clinical provider states
      await onlineSession.logout();
      expect(await container.read(onlineAppointmentsProvider.future), isEmpty);
      expect(await container.read(onlineDepartmentsProvider.future), isEmpty);
      expect(await container.read(onlineDoctorsProvider.future), isEmpty);
    });
  });
}
