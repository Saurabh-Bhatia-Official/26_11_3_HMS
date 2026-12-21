import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/patient_api_client.dart';
import 'package:hospital_management/data/repositories/patient_repository_impl.dart';
import 'package:hospital_management/data/sync/patient_sync_coordinator.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:hospital_management/features/appointments/presentation/screens/appointment_form_screen.dart';
import 'package:hospital_management/features/patients/patients_provider.dart';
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

Future<OnlineHospitalSessionNotifier> _signedOutOnlineNotifier() async {
  final notifier = OnlineHospitalSessionNotifier(
    HospitalApiClient(
      baseUri: Uri.parse('https://api.test'),
      client: MockClient((_) async => http.Response('{}', 404)),
    ),
    _MemoryOnlineTokenStore(),
    autoRestore: false,
  );
  await notifier.restore();
  return notifier;
}

Future<SessionNotifier> _signInStandardHms(
  AppDatabase db,
  BackendApiClient api, {
  String hospitalId = '100000000001',
  String hospitalUuid = _hospAUuid,
  String username = 'hosp_admin',
  String role = 'HOSPITAL_ADMIN',
}) async {
  final notifier = SessionNotifier(db, api);

  final err = await notifier.loginWithHospitalId(
    hospitalId: hospitalId,
    username: username,
    password: 'StrongPassword12!',
    loginType: 'USER',
  );

  expect(err, isNull, reason: 'Remote hospital login should succeed.');

  final user = notifier.state.user;

  expect(user, isNotNull);
  expect(
    user!.isRemote,
    isTrue,
    reason: 'This test requires a backend-authenticated session.',
  );
  expect(
    user.isHospitalScopedRemote,
    isTrue,
    reason: 'This test requires a hospital-scoped remote session.',
  );
  expect(
    user.hospitalId,
    isNotNull,
    reason: 'Remote session must contain a hospital ID.',
  );

  await Future<void>.delayed(const Duration(milliseconds: 50));

  return notifier;
}

Map<String, dynamic> _authLoginResponse({
  String hospitalId = '100000000001',
  String hospitalUuid = _hospAUuid,
  String username = 'hosp_admin',
  String role = 'HOSPITAL_ADMIN',
}) =>
    {
      'accessToken': 'jwt-$hospitalId',
      'refreshToken': 'ref-$hospitalId',
      'tokenType': 'Bearer',
      'expiresIn': 900,
      'user': {
        'id': 41,
        'username': username,
        'fullName': 'Hospital Admin',
        'role': role,
        'hospitalId': int.tryParse(hospitalId) ?? 100000000001,
        'publicHospitalId': hospitalId,
        'hospitalUuid': hospitalUuid,
        'hospitalName': 'CareSync Hospital A',
      },
    };

Patient _samplePatient(String name, {String uhid = 'UHID-000001'}) => Patient(
      id: 0,
      uuid: '',
      uhid: uhid,
      name: name,
      gender: 'Male',
      ageYears: 31,
      phone: '9876543210',
      emergencyContactName: 'Guardian',
      emergencyContactPhone: '9876543211',
      createdAt: DateTime(2026, 12, 18),
    );

StaffModel _sampleDoctor() => const StaffModel(
      id: 1,
      uuid: 'doc-uuid-1',
      name: 'Dr. Asha Verma',
      role: 'Doctor',
      regNo: 'MCI-1001',
      department: 'Cardiology',
      phone: '9999999999',
      email: 'asha@hospital.org',
      feePaise: 50000,
      status: 'Active',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BUG-005 Patient synchronization & outbox acknowledgement', () {
    test(
        'standard HMS authenticated session syncs patient CREATE, maps server ID & canonical UHID, and drains outbox to 0',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      var createCalls = 0;
      var pulledPages = 0;
      String? capturedAuthHeader;

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authLoginResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
                'name': 'CareSync Hospital A',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'POST') {
            createCalls++;
            capturedAuthHeader = request.headers['Authorization'];
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'id': 501,
                'uuid': payload['uuid'],
                'uhid': 'UHID-PG-0501',
                'name': payload['name'],
                'status': 'ACTIVE',
                'version': 1,
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'GET') {
            pulledPages++;
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 501,
                    'uuid': (await db.patientsDao
                            .getAllPatients(hospitalKey: _hospAKey))
                        .single
                        .uuid,
                    'uhid': 'UHID-PG-0501',
                    'name': 'Rahul Sharma',
                    'status': 'ACTIVE',
                    'version': 1,
                    'hospitalUuid': _hospAUuid,
                  },
                ],
                'totalPages': 1,
              }),
              200,
            );
          }
          return http.Response('{"error":"Unexpected"}', 404);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'CareSync Hospital A',
      )!;
      final sessionNotifier = await _signInStandardHms(db, api);
      final onlineNotifier = await _signedOutOnlineNotifier();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => sessionNotifier),
          onlineHospitalSessionProvider.overrideWith((_) => onlineNotifier),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      final repo = PatientRepositoryImpl(db, hospitalKey: _hospAKey);
      final localCreated = await repo.create(_samplePatient('Rahul Sharma'));

      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        1,
      );
      expect(
        await db.patientSyncDao
            .serverPatientId(localCreated.uuid, hospitalKey: _hospAKey),
        isNull,
      );

      final syncService = container.read(hmsSyncServiceProvider);
      final statusBefore = await syncService.getStatus();
      expect(statusBefore.pendingCount, 1);
      expect(statusBefore.failedCount, 0);

      final errors = await syncService.syncPending();
      expect(errors, isEmpty);
      expect(createCalls, 1);
      expect(pulledPages, 1);
      expect(capturedAuthHeader, 'Bearer jwt-100000000001');

      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        0,
      );
      expect(
        await db.patientSyncDao.countFailedOutbox(hospitalKey: _hospAKey),
        0,
      );
      expect(
        await db.patientSyncDao
            .serverPatientId(localCreated.uuid, hospitalKey: _hospAKey),
        501,
      );
      expect(
        await db.patientSyncDao
            .canonicalUhid(localCreated.uuid, hospitalKey: _hospAKey),
        'UHID-PG-0501',
      );
      expect(
        await db.patientSyncDao
            .syncState(localCreated.uuid, hospitalKey: _hospAKey),
        'SYNCED',
      );

      final statusAfter = await syncService.getStatus();
      expect(statusAfter.pendingCount, 0);
      expect(statusAfter.failedCount, 0);
      expect(statusAfter.lastSyncedAt, isNotNull);
      expect(statusAfter.lastSyncedAt, isNotEmpty);
      expect(statusAfter.lastError, anyOf(isNull, isEmpty));
    });

    test(
        'preserves OnlineHospitalSessionNotifier compatibility via PatientApiClient',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      var onlinePathCalled = false;
      final onlineTokenStore = _MemoryOnlineTokenStore();
      final onlineAuthApi = HospitalApiClient(
        baseUri: Uri.parse('https://online.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-login') {
            return http.Response(
              jsonEncode({
                'accessToken': 'online-jwt-100000000001',
                'refreshToken': 'online-ref-100000000001',
                'tokenType': 'Bearer',
                'expiresIn': 900,
                'user': {
                  'id': 41,
                  'username': 'hosp_admin',
                  'fullName': 'Hospital Admin',
                  'role': 'HOSPITAL_ADMIN',
                  'hospitalId': '100000000001',
                  'hospitalUuid': _hospAUuid,
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/auth/me') {
            return http.Response(
              jsonEncode({
                'id': 41,
                'username': 'hosp_admin',
                'fullName': 'Hospital Admin',
                'role': 'HOSPITAL_ADMIN',
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
                'name': 'CareSync Hospital A',
                'code': '100000000001',
                'type': 'General',
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      final onlineSession = OnlineHospitalSessionNotifier(
        onlineAuthApi,
        onlineTokenStore,
        autoRestore: false,
      );
      await onlineSession.restore();
      addTearDown(onlineSession.dispose);
      expect(
        await onlineSession.login(
          hospitalId: '100000000001',
          username: 'hosp_admin',
          password: 'StrongPassword12!',
        ),
        isNull,
      );

      final patientApi = PatientApiClient(
        baseUri: Uri.parse('https://online.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'POST') {
            onlinePathCalled = true;
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'id': 610,
                'uuid': payload['uuid'],
                'uhid': 'UHID-ONL-610',
                'name': payload['name'],
                'status': 'ACTIVE',
                'version': 1,
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'GET') {
            return http.Response(
              jsonEncode({'items': const [], 'totalPages': 1}),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );

      final coordinator = PatientSyncCoordinator(
        db,
        patientApi,
        onlineSession,
      );
      final repo = PatientRepositoryImpl(db, hospitalKey: _hospAKey);
      final created = await repo.create(_samplePatient('Online Compat'));

      final result = await coordinator.synchronize();
      expect(onlinePathCalled, isTrue);
      expect(result.error, isNull);
      expect(result.acknowledged, 1);
      expect(
        await db.patientSyncDao
            .serverPatientId(created.uuid, hospitalKey: _hospAKey),
        610,
      );
    });

    test(
        'HmsSyncService propagates patient sync failures, retains pending mutations, and prevents false success',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      var failPatientPost = true;
      var offlineMode = false;

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authLoginResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
                'name': 'CareSync Hospital A',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (offlineMode) {
            throw http.ClientException('Offline simulation');
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'POST') {
            if (failPatientPost) {
              return http.Response('{"error":"Server error"}', 500);
            }
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'id': 777,
                'uuid': payload['uuid'],
                'uhid': 'UHID-RETRY-777',
                'name': payload['name'],
                'status': 'ACTIVE',
                'version': 1,
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'GET') {
            return http.Response(
              jsonEncode({'items': const [], 'totalPages': 1}),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'CareSync Hospital A',
      )!;
      final sessionNotifier = await _signInStandardHms(db, api);
      final onlineNotifier = await _signedOutOnlineNotifier();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => sessionNotifier),
          onlineHospitalSessionProvider.overrideWith((_) => onlineNotifier),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      final syncService = container.read(hmsSyncServiceProvider);
      await db.saveSetting('last_synced_at', '', hospitalKey: _hospAKey);

      final repo = PatientRepositoryImpl(db, hospitalKey: _hospAKey);
      final created =
          await repo.create(_samplePatient('Offline Retry Patient'));

      // 1) Offline failure keeps pending mutation and surfaces non-empty error
      offlineMode = true;
      final offlineErrors = await syncService.syncPending();
      expect(offlineErrors, isNotEmpty);
      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        1,
      );
      final statusOffline = await syncService.getStatus();
      expect(statusOffline.pendingCount, 1);
      expect(statusOffline.lastSyncedAt, anyOf(isNull, isEmpty));
      expect(statusOffline.lastError, isNotEmpty);

      // 2) HTTP 500 server rejection must also propagate error and not update last_synced_at
      offlineMode = false;
      failPatientPost = true;
      final serverErrors = await syncService.syncPending();
      expect(serverErrors, isNotEmpty);
      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        1,
      );
      expect(
        (await syncService.getStatus()).lastSyncedAt,
        anyOf(isNull, isEmpty),
      );

      // 3) Even without syncPatients attached, HmsSyncService must never report
      // success while pending patient_sync_outbox rows remain
      final unattachedService = HmsSyncService(
        db,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: _hospAKey,
        activeHospitalKeyResolver: () => _hospAKey,
      );
      final residualErrors = await unattachedService.syncPending();
      expect(residualErrors, isNotEmpty);
      expect(residualErrors.first, contains('Pending local mutations remain'));

      // 4) When backend recovers, retry acknowledges once and drains outbox to 0
      failPatientPost = false;
      final recoveredErrors = await syncService.syncPending();
      expect(recoveredErrors, isEmpty);
      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        0,
      );
      expect(
        await db.patientSyncDao
            .serverPatientId(created.uuid, hospitalKey: _hospAKey),
        777,
      );
      final finalStatus = await syncService.getStatus();
      expect(finalStatus.pendingCount, 0);
      expect(finalStatus.lastSyncedAt, isNotNull);
      expect(finalStatus.lastError, anyOf(isNull, isEmpty));
    });

    test(
        'enforces cross-hospital patient isolation under standard HMS authentication',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.open();
      addTearDown(db.close);

      var activeKey = _hospAKey;
      db.activeHospitalKeyResolver = () => activeKey;

      await PatientRepositoryImpl(db, hospitalKey: _hospAKey)
          .create(_samplePatient('Hospital A Patient', uhid: 'UHID-A-1'));
      activeKey = _hospBKey;
      await PatientRepositoryImpl(db, hospitalKey: _hospBKey)
          .create(_samplePatient('Hospital B Patient', uhid: 'UHID-B-1'));
      activeKey = _hospAKey;

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authLoginResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
                'name': 'CareSync Hospital A',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'POST') {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            // Deliberately return mismatched hospitalUuid to verify tenant check
            return http.Response(
              jsonEncode({
                'id': 888,
                'uuid': payload['uuid'],
                'uhid': 'UHID-WRONG-HOSP',
                'name': payload['name'],
                'status': 'ACTIVE',
                'version': 1,
                'hospitalUuid': _hospBUuid,
              }),
              201,
            );
          }
          return http.Response('{"items":[],"totalPages":1}', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'CareSync Hospital A',
      )!;
      final sessionNotifier = await _signInStandardHms(db, api);
      final onlineNotifier = await _signedOutOnlineNotifier();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => sessionNotifier),
          onlineHospitalSessionProvider.overrideWith((_) => onlineNotifier),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      final result =
          await container.read(patientSyncCoordinatorProvider).synchronize();
      expect(result.blocked, isTrue);
      expect(
        await db.patientSyncDao.countOutbox(hospitalKey: _hospAKey),
        1,
      );
      expect(
        await db.patientSyncDao.countFailedOutbox(hospitalKey: _hospAKey),
        1,
      );
      // Hospital B's outbox remained completely untouched
      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospBKey),
        1,
      );
    });
  });

  group('BUG-005 AppointmentFormScreen pre-sync validation', () {
    Future<void> _pumpAppointmentForm(
      WidgetTester tester, {
      required ProviderContainer container,
      required String expectedTargetRouteMarker,
    }) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const AppointmentFormScreen(),
          ),
          GoRoute(
            path: AppRoutes.appointments,
            builder: (_, __) => Scaffold(body: Text(expectedTargetRouteMarker)),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
        'syncs unsynced local patient BEFORE POST /api/v1/appointments and blocks online booking if patient sync fails',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      await db.hmsDao.insertStaff(
        _sampleDoctor(),
        hospitalKey: _hospAKey,
        enqueueSync: false,
      );

      final patient = await PatientRepositoryImpl(db, hospitalKey: _hospAKey)
          .create(_samplePatient('Rahul Sharma'));

      var failPatientCreate = true;
      var patientPostCalls = 0;
      var appointmentPostCount = 0;
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authLoginResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
                'name': 'CareSync Hospital A',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/staff') {
            return http.Response(
              jsonEncode([
                {
                  'id': 1,
                  'uuid': 'doc-uuid-1',
                  'name': 'Dr. Asha Verma',
                  'role': 'Doctor',
                  'department': 'Cardiology',
                  'specialisation': 'Cardiology',
                  'regNo': 'MCI-1001',
                  'phone': '9999999999',
                  'email': 'asha@hospital.org',
                  'consultationFeePaise': 50000,
                  'active': true,
                  'hospitalUuid': _hospAUuid,
                }
              ]),
              200,
            );
          }

          // HmsRemoteRepository.doctors() loads the server doctor profile
          // from /api/v1/doctors before requesting that doctor's availability.
          if (request.url.path == '/api/v1/doctors' &&
              request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'doc-uuid-1',
                    'staffId': 1,
                    'displayName': 'Dr. Asha Verma',
                    'departmentName': 'Cardiology',
                    'specialization': 'Cardiology',
                    'registrationReference': 'MCI-1001',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  },
                ],
                'totalPages': 1,
                'hospitalUuid': _hospAUuid,
              }),
              200,
            );
          }

          if (request.url.path == '/api/v1/doctors/doc-uuid-1/availability') {
            final date = request.url.queryParameters['date']!;

            return http.Response(
              jsonEncode([
                {
                  'startsAt': '${date}T10:00:00+05:30',
                  'localStartTime': '10:00',
                },
              ]),
              200,
            );
          }

          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'GET') {
            return http.Response('{"items":[]}', 200);
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'POST') {
            patientPostCalls++;
            if (failPatientCreate) {
              return http.Response('{"error":"Patient sync failed"}', 500);
            }
            return http.Response(
              jsonEncode({
                'id': 910,
                'uuid': patient.uuid,
                'uhid': 'UHID-PG-910',
                'name': 'Rahul Sharma',
                'status': 'ACTIVE',
                'version': 1,
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/v1/patients' &&
              request.method == 'GET') {
            return http.Response(
              jsonEncode({'items': const [], 'totalPages': 1}),
              200,
            );
          }
          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'POST') {
            appointmentPostCount++;
            final serverId = await db.patientSyncDao
                .serverPatientId(patient.uuid, hospitalKey: _hospAKey);
            expect(serverId, 910);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'id': 42,
                'uuid': 'apt-uuid-42',
                'patientUuid': body['patientUuid'],
                'patientName': 'Rahul Sharma',
                'patientUhid': 'UHID-PG-910',
                'doctorUuid': body['doctorUuid'],
                'doctorName': 'Dr. Asha Verma',
                'startsAt': body['startsAt'],
                'appointmentType': 'Consultation',
                'status': 'SCHEDULED',
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'CareSync Hospital A',
      )!;
      final sessionNotifier =
          await tester.runAsync(() => _signInStandardHms(db, api));
      expect(
        sessionNotifier!.state.user?.isHospitalScopedRemote,
        isTrue,
      );
      final onlineNotifier = await tester.runAsync(_signedOutOnlineNotifier);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => sessionNotifier!),
          onlineHospitalSessionProvider.overrideWith((_) => onlineNotifier!),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      await _pumpAppointmentForm(
        tester,
        container: container,
        expectedTargetRouteMarker: 'APPOINTMENTS_LIST_OK',
      );

      // Select a date next month so the chosen time slot is always in the future
      await tester.tap(find.textContaining('Date:'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);

      // Availability is fetched asynchronously after the selected date changes.
      for (var i = 0; i < 40; i++) {
        if (find.text('10:00 AM').evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        find.textContaining('Could not load doctor availability'),
        findsNothing,
      );
      expect(find.text('10:00 AM'), findsOneWidget);

      // Select the server-provided availability slot before attempting booking.
      final timeSlot = find.widgetWithText(ChoiceChip, '10:00 AM');
      expect(timeSlot, findsOneWidget);
      await tester.tap(timeSlot);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Patient Name & UHID *'),
        '${patient.name} (${patient.uhid})',
      );
      await tester.pumpAndSettle();

      final submitBtn = find.text('Confirm Booking & Issue Token Slip');
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();

      // 1) Patient sync returns 500 -> appointment endpoint MUST NOT be called!
      final beforeFailAttempts = patientPostCalls;
      await tester.tap(submitBtn);
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find
            .textContaining('Could not save appointment')
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      expect(patientPostCalls, greaterThan(beforeFailAttempts));
      expect(appointmentPostCount, 0);
      expect(find.textContaining('Could not save appointment'), findsOneWidget);

      // 2) Patient sync recovers -> pre-syncs patient first, then books appointment (201)
      failPatientCreate = false;
      await tester.tap(submitBtn);
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('APPOINTMENTS_LIST_OK').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(appointmentPostCount, 1);
      expect(find.text('APPOINTMENTS_LIST_OK'), findsOneWidget);
      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        0,
      );
    });

    testWidgets(
        'queues appointment locally without calling /api/v1/appointments when patient sync hits offline network error',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      await db.hmsDao.insertStaff(
        _sampleDoctor(),
        hospitalKey: _hospAKey,
        enqueueSync: false,
      );

      final patient = await PatientRepositoryImpl(db, hospitalKey: _hospAKey)
          .create(_samplePatient('Offline Rahul'));

      var offline = false;
      var appointmentPostCount = 0;
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authLoginResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospAUuid,
                'name': 'CareSync Hospital A',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/staff') {
            return http.Response(
              jsonEncode([
                {
                  'id': 1,
                  'uuid': 'doc-uuid-1',
                  'name': 'Dr. Asha Verma',
                  'role': 'Doctor',
                  'department': 'Cardiology',
                  'specialisation': 'Cardiology',
                  'regNo': 'MCI-1001',
                  'phone': '9999999999',
                  'email': 'asha@hospital.org',
                  'consultationFeePaise': 50000,
                  'active': true,
                  'hospitalUuid': _hospAUuid,
                }
              ]),
              200,
            );
          }

          // HmsRemoteRepository.doctors() loads the server doctor profile
          // from /api/v1/doctors before requesting that doctor's availability.
          if (request.url.path == '/api/v1/doctors' &&
              request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'doc-uuid-1',
                    'staffId': 1,
                    'displayName': 'Dr. Asha Verma',
                    'departmentName': 'Cardiology',
                    'specialization': 'Cardiology',
                    'registrationReference': 'MCI-1001',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  },
                ],
                'totalPages': 1,
                'hospitalUuid': _hospAUuid,
              }),
              200,
            );
          }

          if (request.url.path == '/api/v1/doctors/doc-uuid-1/availability') {
            final date = request.url.queryParameters['date']!;

            return http.Response(
              jsonEncode([
                {
                  'startsAt': '${date}T10:00:00+05:30',
                  'localStartTime': '10:00',
                },
              ]),
              200,
            );
          }

          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'GET') {
            return http.Response('{"items":[]}', 200);
          }
          if (offline && request.url.path == '/api/v1/patients') {
            throw http.ClientException('Network down');
          }
          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'POST') {
            appointmentPostCount++;
            return http.Response('{}', 201);
          }
          return http.Response('[]', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000001',
        hospitalUuid: _hospAUuid,
        hospitalName: 'CareSync Hospital A',
      )!;
      final sessionNotifier =
          await tester.runAsync(() => _signInStandardHms(db, api));
      final onlineNotifier = await tester.runAsync(_signedOutOnlineNotifier);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => sessionNotifier!),
          onlineHospitalSessionProvider.overrideWith((_) => onlineNotifier!),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      await _pumpAppointmentForm(
        tester,
        container: container,
        expectedTargetRouteMarker: 'APPOINTMENTS_OFFLINE_SAVED',
      );

      await tester.tap(find.textContaining('Date:'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);

      // Availability is fetched asynchronously after the selected date changes.
      for (var i = 0; i < 40; i++) {
        if (find.text('10:00 AM').evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        find.textContaining('Could not load doctor availability'),
        findsNothing,
      );
      expect(find.text('10:00 AM'), findsOneWidget);

      // Select the server-provided availability slot before attempting booking.
      final timeSlot = find.widgetWithText(ChoiceChip, '10:00 AM');
      expect(timeSlot, findsOneWidget);
      await tester.tap(timeSlot);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Patient Name & UHID *'),
        '${patient.name} (${patient.uhid})',
      );
      await tester.pumpAndSettle();

      // Simulate offline outage right before tapping Book
      offline = true;
      final submitBtn = find.text('Confirm Booking & Issue Token Slip');
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();
      await tester.tap(submitBtn);
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('APPOINTMENTS_OFFLINE_SAVED').evaluate().isNotEmpty) {
          break;
        }
      }

      expect(appointmentPostCount, 0);
      expect(find.text('APPOINTMENTS_OFFLINE_SAVED'), findsOneWidget);
      expect(
        await db.patientSyncDao.countPendingOutbox(hospitalKey: _hospAKey),
        1,
      );
      expect(
        await db.hmsDao.getPendingSyncCount(hospitalKey: _hospAKey),
        1,
      );
    });

    test(
        'upsertRemoteMedicinesCache, upsertRemoteSuppliersCache, and findPatientByUhid(canonicalUhid) work without double-quote SQL errors',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      await db.hmsDao.upsertRemoteSuppliersCache(
        [
          const SupplierModel(
            id: 1,
            uuid: 'sup-uuid-1',
            name: 'MedLine Pharma',
            contactPerson: 'Raj',
            phone: '9988776655',
            email: 'raj@medline.test',
            address: 'Pune',
            gstNo: '27ABCDE1234F1Z5',
          ),
        ],
        hospitalKey: _hospAKey,
      );
      await db.hmsDao.upsertRemoteMedicinesCache(
        [
          const MedicineModel(
            id: 10,
            uuid: 'med-uuid-10',
            name: 'Paracetamol',
            genericName: 'Acetaminophen',
            category: 'Analgesic',
            form: 'tablet',
            strength: '650mg',
            manufacturer: 'CareLab',
            unit: 'Strip',
            reorderLevel: 10,
            mrpPaise: 3000,
            stockQty: 15,
            taxRatePct: 5,
            supplier: 'MedLine Pharma',
          ),
        ],
        hospitalKey: _hospAKey,
      );
      final cachedMeds =
          await db.hmsDao.getAllMedicines(hospitalKey: _hospAKey);
      expect(cachedMeds, hasLength(1));
      expect(cachedMeds.single.name, 'Paracetamol');

      // Canonical UHID lookup works alongside local UHID lookup
      final created = await PatientRepositoryImpl(db, hospitalKey: _hospAKey)
          .create(_samplePatient('Canonical Lookup'));
      await db.patientSyncDao.acknowledge(
        operationId: (await db.patientSyncDao.pending(hospitalKey: _hospAKey))
            .single
            .operationId,
        patientUuid: created.uuid,
        serverPatientId: 333,
        canonicalUhid: 'UHID-CANONICAL-333',
        serverVersion: 1,
        serverStatus: 'ACTIVE',
        updatedAt: DateTime.now().toIso8601String(),
        hospitalKey: _hospAKey,
      );
      final foundCanonical = await db.patientsDao.findPatientByUhid(
        'UHID-CANONICAL-333',
        hospitalKey: _hospAKey,
      );
      expect(foundCanonical?.uuid, created.uuid);
    });

    test(
        'Pharmacy pull sync handles empty uuid/form/strength, clears stale error, and notifies SyncStatusNotifier when auto-sync finishes',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      // Simulate stale error persisted before fix
      await db.saveSetting(
        'last_sync_error',
        'Pull synchronization failed: SqliteException(1): no such column: ""',
        hospitalKey: _hospAKey,
      );

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/pharmacy/medicines') {
            return http.Response(
              jsonEncode([
                {
                  'id': 201,
                  'uuid': '',
                  'name': 'Amoxicillin Pull Test',
                  'genericName': 'Amoxicillin',
                  'category': 'Antibiotic',
                  'stockQty': 30,
                  'reorderLevel': 10,
                  'unit': 'Strip',
                  'form': '',
                  'strength': '',
                  'manufacturer': 'CareLab',
                  'taxRatePct': 5,
                  'hsnCode': '3004',
                  'hospitalId': 100000000001,
                  'hospitalUuid': _hospAUuid,
                },
              ]),
              200,
            );
          }
          if (request.url.path == '/api/v1/patients') {
            return http.Response(
              jsonEncode({'items': const [], 'totalPages': 1}),
              200,
            );
          }
          if (request.url.path == '/api/sync/status') {
            return http.Response(
              jsonEncode(
                  {'primaryDatabase': 'PostgreSQL', 'peerConnected': false}),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final syncService = HmsSyncService(
        db,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: _hospAKey,
        activeHospitalKeyResolver: () => _hospAKey,
      );
      final notifier = SyncStatusNotifier(syncService);
      addTearDown(notifier.dispose);

      // Wait for initial startAutoSync() -> syncAll() -> onSyncFinished -> refresh()
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final info = notifier.debugState.value;
        if (info != null && !info.isSyncing && (info.lastError ?? '').isEmpty) {
          break;
        }
      }

      final afterAuto = notifier.debugState.value;
      expect(afterAuto, isNotNull);
      expect(afterAuto!.isSyncing, isFalse);
      expect(afterAuto.isClean, isTrue);
      expect(afterAuto.lastError, anyOf(isNull, isEmpty));

      // Trigger manual Sync Now and verify idempotent medicine pull cache (no duplicate rows)
      final syncErrors = await notifier.triggerSync();
      expect(syncErrors, isEmpty);
      final meds = await db.hmsDao.getAllMedicines(hospitalKey: _hospAKey);
      expect(meds, hasLength(1));
      expect(meds.single.name, 'Amoxicillin Pull Test');
    });
  });
}
