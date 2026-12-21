import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/features/staff/presentation/screens/staff_form_screen.dart';
import 'package:hospital_management/features/staff/presentation/screens/staff_list_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospUuid = '11111111-1111-4111-8111-111111111111';
const _hospKey = 'uuid:$_hospUuid';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HmsRemoteRepository staff/doctor normalization & fallback', () {
    test('normalizes roles, falls back empty department to specialisation, and falls back to /api/v1/doctors on 403',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      const String activeKey = _hospKey;

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/staff') {
            return http.Response(
              jsonEncode([
                {
                  'id': 10,
                  'uuid': 'doc-uuid-1',
                  'name': 'Dr. Rao',
                  'role': 'doctor',
                  'department': '',
                  'specialisation': 'Neurology',
                  'regNo': 'MCI-101',
                  'status': 'Active',
                  'hospitalUuid': _hospUuid,
                },
                {
                  'id': 11,
                  'uuid': 'rec-uuid-1',
                  'name': 'Anita Verma',
                  'role': 'reception',
                  'department': 'Front Desk',
                  'status': 'Active',
                  'hospitalUuid': _hospUuid,
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final repo = HmsRemoteRepository(
        api,
        expectedHospitalKey: _hospKey,
        activeHospitalKeyReader: () => activeKey,
      );
      final staff = await repo.staff();
      expect(staff, hasLength(2));
      expect(staff[0].role, 'Doctor');
      expect(staff[0].department, 'Neurology');
      expect(staff[0].effectiveServerId, 10);
      expect(staff[1].role, 'Receptionist');
      expect(staff[1].department, 'Front Desk');

      // 403 from /api/staff falls back cleanly to /api/v1/doctors
      final doctorFallbackApi = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/staff') {
            return http.Response('{"error":"Forbidden"}', 403);
          }
          if (request.url.path == '/api/v1/doctors') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'staffId': 22,
                    'uuid': 'doc-uuid-22',
                    'fullName': 'Dr. Meera',
                    'specialization': 'Cardiology',
                    'departmentName': '',
                    'registrationNo': 'MCI-222',
                    'active': true,
                    'hospitalUuid': _hospUuid,
                  }
                ]
              }),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );
      final fallbackRepo = HmsRemoteRepository(
        doctorFallbackApi,
        expectedHospitalKey: _hospKey,
        activeHospitalKeyReader: () => activeKey,
      );
      final docs = await fallbackRepo.staff();
      expect(docs, hasLength(1));
      expect(docs.single.role, 'Doctor');
      expect(docs.single.department, 'Cardiology');
      expect(docs.single.effectiveServerId, 22);
    });
  });

  group('Offline persistence across restart and dependency-ordered replay', () {
    test(
        'preserves queued appointment, lab order, and invoice across DB reopen and drains idempotently when online',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final tempDir = Directory.systemTemp.createTempSync('caresync_sync_test_');
      final dbFile = File('${tempDir.path}/hms_restart.sqlite');
      AppDatabase? db2;
      addTearDown(() async {
        await db2?.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final db1 = AppDatabase.forTesting(NativeDatabase(dbFile));
      db1.activeHospitalKeyResolver = () => _hospKey;
      await db1.open();

      await db1.hmsDao.insertStaff(const StaffModel(
        id: 0,
        serverId: 77,
        uuid: 'doc-uuid-77',
        name: 'Dr. Patel',
        role: 'Doctor',
        regNo: 'MCI-77',
        department: 'Cardiology',
        phone: '+919999900077',
        email: 'patel@hosp.local',
        feePaise: 50000,
        status: 'Active',
        qualification: 'MD',
      ));

      await db1.hmsDao.insertAppointment(const AppointmentModel(
        id: 0,
        uuid: 'apt-offline-001',
        tokenNo: '1',
        patientName: 'Rohan Das',
        uhid: 'UHID-5001',
        patientId: 301,
        patientUuid: 'pat-uuid-301',
        doctorName: 'Dr. Patel',
        doctorUuid: 'doc-uuid-77',
        department: 'Cardiology',
        date: '20/11/2026',
        timeSlot: '10:30 AM',
        startsAt: '2026-11-20T10:30:00Z',
        status: 'Scheduled',
        visitType: 'Scheduled',
        notes: 'Follow-up',
      ));

      await db1.hmsDao.insertLabOrder(const LabOrderModel(
        id: 0,
        uuid: 'lab-offline-001',
        orderNo: 'L-OFF-1',
        patientId: 301,
        patientUuid: 'pat-uuid-301',
        patientName: 'Rohan Das',
        uhid: 'UHID-5001',
        testName: 'Complete Blood Count (CBC)',
        doctorName: 'Dr. Patel',
        sampleType: 'Blood',
        priority: 'Routine',
        status: 'Pending Collection',
        orderedAt: 'Today',
        parameters: [],
      ));

      await db1.hmsDao.insertInvoice(const InvoiceModel(
        id: 0,
        uuid: 'inv-offline-001',
        invoiceNo: 'INV-OFF-1',
        patientId: 301,
        patientUuid: 'pat-uuid-301',
        patientName: 'Rohan Das',
        uhid: 'UHID-5001',
        billType: 'OPD Consultation',
        subtotalPaise: 50000,
        taxPaise: 0,
        totalPaise: 50000,
        paidPaise: 50000,
        duePaise: 0,
        paymentMode: 'UPI',
        status: 'Paid',
        dateTime: 'Today',
        items: [
          {'desc': 'Consultation Fee', 'qty': '1', 'rate': '₹500.00'}
        ],
      ));

      // Exclude staff sync row if queued so we check all 4 outbox entries survive restart
      final queuedBeforeRestart =
          await db1.hmsDao.getPendingSyncOperations(hospitalKey: _hospKey);
      expect(queuedBeforeRestart.length, greaterThanOrEqualTo(3));
      await db1.close();

      // Simulate cold app restart by opening a fresh AppDatabase on the same SQLite file
      db2 = AppDatabase.forTesting(NativeDatabase(dbFile));
      db2.activeHospitalKeyResolver = () => _hospKey;
      await db2.open();

      final queuedAfterRestart =
          await db2.hmsDao.getPendingSyncOperations(hospitalKey: _hospKey);
      expect(queuedAfterRestart.length, queuedBeforeRestart.length);

      final calls = <String>[];
      var patientHookCalled = false;
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          if (request.url.path == '/api/staff' && request.method == 'POST') {
            return http.Response(
              jsonEncode({'id': 77, 'uuid': 'doc-uuid-77', 'hospitalUuid': _hospUuid}),
              201,
            );
          }
          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['patientUuid'], 'pat-uuid-301');
            expect(body['doctorUuid'], 'doc-uuid-77');
            return http.Response(
              jsonEncode({
                'id': 901,
                'uuid': 'srv-apt-901',
                'tokenNo': 1,
                'status': 'SCHEDULED',
                'hospitalUuid': _hospUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/lab/tests') {
            return http.Response(
              jsonEncode([
                {
                  'id': 41,
                  'name': 'Complete Blood Count (CBC)',
                  'sampleType': 'Blood',
                  'pricePaise': 30000,
                  'hospitalUuid': _hospUuid,
                }
              ]),
              200,
            );
          }
          if (request.url.path == '/api/lab/orders' && request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['uuid'], 'lab-offline-001');
            expect(body['testId'], 41);
            return http.Response(
              jsonEncode({
                'id': 801,
                'uuid': 'lab-offline-001',
                'orderNo': 'LAB-801',
                'status': 'pending',
                'hospitalUuid': _hospUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/billing/invoices' &&
              request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['uuid'], 'inv-offline-001');
            final items = body['items'] as List;
            expect(items.first['qty'], 1);
            expect(items.first['unitPricePaise'], 50000);
            return http.Response(
              jsonEncode({
                'id': 701,
                'uuid': 'inv-offline-001',
                'invoiceNo': 'INV-701',
                'status': 'unpaid',
                'paidPaise': 0,
                'duePaise': 50000,
                'hospitalUuid': _hospUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/billing/invoices/701/payments' &&
              request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['amountPaise'], 50000);
            expect(body['idempotencyKey'], isNotEmpty);
            return http.Response(
              jsonEncode({
                'id': 701,
                'status': 'paid',
                'paidPaise': 50000,
                'duePaise': 0,
                'hospitalUuid': _hospUuid,
              }),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final syncService = HmsSyncService(
        db2,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: _hospKey,
        activeHospitalKeyResolver: () => _hospKey,
        beforeSyncPending: () async {
          patientHookCalled = true;
          calls.add('HOOK patients');
        },
      );

      final errors = await syncService.syncAll();
      expect(errors, isEmpty);
      expect(patientHookCalled, isTrue);
      expect(calls.first, 'HOOK patients');
      expect(calls, contains('POST /api/billing/invoices/701/payments'));
      expect(await db2.hmsDao.getPendingSyncCount(hospitalKey: _hospKey), 0);

      // Server IDs were mapped locally onto SQLite records
      final invRow = await db2.customSelect(
        'SELECT server_id, uuid FROM invoices WHERE hospital_key = ?',
        variables: [const Variable<String>(_hospKey)],
      ).getSingle();
      expect(invRow.read<int>('server_id'), 701);

      // Re-running syncAll must not duplicate already-completed POST requests
      calls.clear();
      await syncService.syncAll();
      expect(calls.where((c) => c.startsWith('POST ')), isEmpty);
    });
  });

  group('Doctor vs Staff role preservation in StaffFormScreen', () {
    testWidgets(
        'excludes Doctor from /staff/new dropdown and preserves Doctor role when editing a doctor',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(2000, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => 'local_id:1';
      await db.open();
      addTearDown(() async => db.close());

      final ctx = TenantHospitalContext.local(1, hospitalName: 'Test Hospital');
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((req) async => http.Response('[]', 200)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            backendApiClientProvider.overrideWithValue(api),
            activeTenantContextProvider.overrideWithValue(ctx),
            staffDepartmentsProvider.overrideWith(
              (ref) async => const [
                {'id': '1', 'name': 'Cardiology'},
              ],
            ),
          ],
          child: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(0.75)),
            child: MaterialApp(
              home: StaffFormScreen(key: ValueKey('new-staff'), doctorOnly: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Role dropdown on /staff/new: Doctor must NOT be selectable
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('Doctor'), findsNothing);
      expect(find.text('Nurse').hitTestable(), findsWidgets);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      // Editing an existing Doctor even when doctorOnly is false preserves Doctor role
      const existingDoctor = StaffModel(
        id: 5,
        serverId: 50,
        uuid: 'doc-edit-50',
        name: 'Dr. Kavita Iyer',
        role: 'Doctor',
        regNo: 'MCI-5050',
        department: 'Cardiology',
        phone: '9876543210',
        email: 'kavita@hosp.local',
        feePaise: 60000,
        status: 'Active',
        qualification: 'MBBS, MD',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            backendApiClientProvider.overrideWithValue(api),
            activeTenantContextProvider.overrideWithValue(ctx),
            staffDepartmentsProvider.overrideWith(
              (ref) async => const [
                {'id': '1', 'name': 'Cardiology'},
              ],
            ),
          ],
          child: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(0.75)),
            child: MaterialApp(
              home: StaffFormScreen(
                key: ValueKey('edit-doctor'),
                staffId: 5,
                existingStaff: existingDoctor,
                doctorOnly: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Doctor'), findsOneWidget);
      expect(find.text('Dr. Kavita Iyer'), findsOneWidget);
    });
  });

  group('SessionNotifier post-login & restore background sync isolation', () {
    test(
        'remote login persists hospital_name under uuid key and drains pending outbox without mixing hospitals',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.open();
      addTearDown(() async => db.close());

      const hospBUuid = '22222222-2222-4222-8222-222222222222';
      const hospBKey = 'uuid:$hospBUuid';

      // Seed one offline op in Hospital A and one in Hospital B before login
      await db.hmsDao.enqueueSyncOperation(
        operationId: 'sess-op-a',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'patientName': 'Visit Alpha'}),
        hospitalKey: _hospKey,
      );
      await db.hmsDao.enqueueSyncOperation(
        operationId: 'sess-op-b',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'patientName': 'Visit Beta'}),
        hospitalKey: hospBKey,
      );

      final syncedPatients = <String>[];
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(
              jsonEncode({
                'accessToken': 'tok-a',
                'refreshToken': 'ref-a',
                'tokenType': 'Bearer',
                'expiresIn': 900,
                'user': {
                  'id': 31,
                  'username': 'admin_alpha',
                  'fullName': 'Admin Alpha',
                  'role': 'HOSPITAL_ADMIN',
                  'hospitalId': 100000000001,
                  'hospitalUuid': _hospUuid,
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospUuid,
                'name': 'Hospital Alpha Live',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/opd/visits' &&
              request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            syncedPatients.add(body['patientName'].toString());
            return http.Response(
              jsonEncode({
                'id': 500,
                'uuid': 'srv-visit-500',
                'hospitalUuid': _hospUuid,
              }),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final notifier = SessionNotifier(db, api);
      final err = await notifier.loginWithHospitalId(
        hospitalId: '100000000001',
        username: 'admin_alpha',
        password: 'StrongPassword12!',
        loginType: 'USER',
      );
      expect(err, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      // hospital_name persisted under Hospital A's uuid key, not Hospital B
      final settingA = await db.settingsDao
          .getHospitalSetting('hospital_name', hospitalKey: _hospKey);
      expect(settingA?.value, 'Hospital Alpha Live');
      final settingB = await db.settingsDao
          .getHospitalSetting('hospital_name', hospitalKey: hospBKey);
      expect(settingB, isNull);

      // Background sync pushed ONLY Hospital A's op and left Hospital B untouched
      expect(syncedPatients, ['Visit Alpha']);
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: _hospKey), 0);
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: hospBKey), 1);
    });
  });

  group('Staff Directory remote loading, error propagation, and sync independence', () {
    testWidgets(
        'StaffListScreen loads remote /api/staff 200 records with Doctor vs Staff categorization and surfaces HTTP 500 without fake fallback',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospKey;
      await tester.runAsync(() => db.open());
      addTearDown(() async => tester.runAsync(() => db.close()));

      var returnServerError = false;
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(
              jsonEncode({
                'accessToken': 'tok-staff-ui',
                'refreshToken': 'ref-staff-ui',
                'tokenType': 'Bearer',
                'expiresIn': 900,
                'user': {
                  'id': 41,
                  'username': 'admin_ui',
                  'fullName': 'Admin UI',
                  'role': 'HOSPITAL_ADMIN',
                  'hospitalId': 100000000001,
                  'hospitalUuid': _hospUuid,
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000001',
                'hospitalUuid': _hospUuid,
                'name': 'Hospital Staff UI',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/staff') {
            if (returnServerError) {
              return http.Response(
                jsonEncode({'error': 'Request could not be completed'}),
                500,
              );
            }
            return http.Response(
              jsonEncode([
                {
                  'id': 1,
                  'uuid': 'st-doc-1',
                  'name': 'Dr. Stark',
                  'role': 'doctor',
                  'department': '',
                  'specialisation': 'Cardiology',
                  'regNo': 'MCI-1',
                  'phone': '9876543210',
                  'email': 'stark@hosp.org',
                  'consultationFeePaise': 50000,
                  'active': true,
                  'hospitalUuid': _hospUuid,
                },
                {
                  'id': 2,
                  'uuid': 'st-nurse-2',
                  'name': 'Sister Asha',
                  'role': 'nurse',
                  'department': 'ICU',
                  'regNo': 'INC-2',
                  'phone': '9876543211',
                  'email': 'asha@hosp.org',
                  'consultationFeePaise': 0,
                  'active': true,
                  'hospitalUuid': _hospUuid,
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000001',
        hospitalUuid: _hospUuid,
        hospitalName: 'Hospital Staff UI',
      )!;
      final sessionNotifier = SessionNotifier(db, api);
      final loginErr = await tester.runAsync(() async {
        final err = await sessionNotifier.loginWithHospitalId(
          hospitalId: '100000000001',
          username: 'admin_ui',
          password: 'StrongPassword12!',
          loginType: 'USER',
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return err;
      });
      expect(loginErr, isNull);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => sessionNotifier),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      // 1) HTTP 200: Doctor & Staff rendered and categorized cleanly
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(0.75)),
            child: MaterialApp(home: StaffListScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dr. Stark'), findsOneWidget);
      expect(find.text('Doctor'), findsOneWidget);
      expect(find.text('Sister Asha'), findsOneWidget);
      expect(find.text('Nurse'), findsOneWidget);
      expect(find.text('Total Staff: 2'), findsOneWidget);

      // 2) HTTP 500: Staff Directory exposes backend error instead of fake fallback list
      returnServerError = true;
      container.invalidate(staffListProvider);
      await tester.pumpAndSettle();

      expect(
        find.text('Error loading staff: Request could not be completed'),
        findsOneWidget,
      );
    });

    test(
        'hospital-scoped sync preserves pending local mutations when staff pull returns 500, and pulls staff cleanly on 200',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospKey;
      await db.open();
      addTearDown(() async => db.close());

      // Seed an offline mutation whose server endpoint fails temporarily (503) AND another pending op that succeeds
      await db.hmsDao.enqueueSyncOperation(
        operationId: 'keep-pending-op',
        resourceType: 'visit',
        method: 'POST',
        path: '/api/opd/visits',
        payloadJson: jsonEncode({'patientName': 'Offline Pending Visit'}),
        hospitalKey: _hospKey,
      );

      var failVisitPush = true;
      var failStaffPull = true;
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/opd/visits' &&
              request.method == 'POST') {
            if (failVisitPush) {
              return http.Response('{"error":"Temporary outage"}', 503);
            }
            return http.Response(
              jsonEncode({
                'id': 900,
                'uuid': 'srv-900',
                'hospitalUuid': _hospUuid,
              }),
              200,
            );
          }
          if (request.url.path == '/api/staff') {
            if (failStaffPull) {
              return http.Response(
                jsonEncode({'error': 'Request could not be completed'}),
                500,
              );
            }
            return http.Response(
              jsonEncode([
                {
                  'id': 1,
                  'uuid': 'pg-staff-1',
                  'name': 'stark',
                  'role': 'doctor',
                  'department': '',
                  'specialisation': 'General Medicine',
                  'regNo': 'MCI-100',
                  'phone': '9876543210',
                  'active': true,
                  'hospitalUuid': _hospUuid,
                },
              ]),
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
        hospitalKey: _hospKey,
        activeHospitalKeyResolver: () => _hospKey,
      );

      // Push fails (503) & staff pull fails (500): pending outbox mutation must NOT be deleted or marked complete
      final firstErrors = await syncService.syncAll();
      expect(firstErrors, isNotEmpty);
      expect(await db.hmsDao.getFailedSyncCount(hospitalKey: _hospKey), 1);
      expect(await db.hmsDao.getAllStaff(hospitalKey: _hospKey), isEmpty);

      // Push succeeds independently even while staff pull still returns 500
      failVisitPush = false;
      await syncService.retryFailedOperations();
      final secondErrors = await syncService.syncAll();
      expect(secondErrors, isEmpty);
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: _hospKey), 0);
      expect(await db.hmsDao.getFailedSyncCount(hospitalKey: _hospKey), 0);

      // When staff endpoint recovers (200), pull populates local SQLite staff cache scoped to hospital
      failStaffPull = false;
      await syncService.syncAll();
      final syncedStaff = await db.hmsDao.getAllStaff(hospitalKey: _hospKey);
      expect(syncedStaff, hasLength(1));
      expect(syncedStaff.single.name, 'stark');
      expect(syncedStaff.single.role, 'Doctor');
    });
  });
}
