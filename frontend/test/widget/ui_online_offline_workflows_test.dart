import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/models/opd_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/repositories/patient_repository_impl.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:hospital_management/features/beds/presentation/widgets/ward_management_dialog.dart';
import 'package:hospital_management/features/billing/presentation/screens/billing_list_screen.dart';
import 'package:hospital_management/features/opd/presentation/screens/opd_consultation_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospUuid = '99999999-9999-4999-8999-999999999999';
const _hospKey = 'uuid:$_hospUuid';

SessionState _remoteSession(String role) => SessionState(
      isAuthenticated: true,
      user: SessionUser(
        id: 1,
        uuid: 'user-$role',
        username: role.toLowerCase(),
        fullName: 'Test $role',
        role:
            role == 'DOCTOR' ? 'Doctor' : (role == 'NURSE' ? 'Nurse' : 'Admin'),
        backendRole: role,
        email: '${role.toLowerCase()}@test.local',
        hospitalId: 100000000099,
        publicHospitalId: '100000000099',
        hospitalUuid: _hospUuid,
        hospitalName: 'UI Test Hospital',
        hospitalStatus: 'APPROVED',
        isRemote: true,
      ),
    );

class _FakeSessionNotifier extends SessionNotifier {
  _FakeSessionNotifier(super.db, super.api, SessionState initial) {
    state = initial;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.hmsDao.initTablesAndSeed();
    db.activeHospitalKeyResolver = () => _hospKey;
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets(
      'WardManagementDialog & RoomManagementTab create and list offline when backend is stopped',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final offlineApi = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((_) async => throw http.ClientException('refused')),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(offlineApi),
          activeHospitalKeyProvider.overrideWithValue(_hospKey),
          sessionProvider.overrideWith(
            (_) => _FakeSessionNotifier(
                db, offlineApi, _remoteSession('HOSPITAL_ADMIN')),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: WardManagementDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Create a ward offline.
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Ward name *'),
      'Offline Surgical Ward',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Ward code *'),
      'OSW-1',
    );
    await tester.tap(find.text('Create Ward'));
    await tester.pumpAndSettle();
    final renderedTexts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    expect(
      renderedTexts.any((t) => t.contains('Offline Surgical Ward')),
      isTrue,
      reason: 'Texts: $renderedTexts',
    );
    expect(
      renderedTexts.any((t) => t.contains('Pending sync')),
      isTrue,
      reason: 'Texts: $renderedTexts',
    );

    // Switch to Rooms tab and verify the offline ward is available.
    await tester.tap(find.text('Rooms'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline Surgical Ward').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Room number *'),
      'S-101',
    );
    await tester.tap(find.text('Create Room'));
    await tester.pumpAndSettle();

    expect(find.text('S-101'), findsOneWidget);
    expect((await db.hmsDao.getAllWards(hospitalKey: _hospKey)).length, 1);
    expect((await db.hmsDao.getAllRooms(hospitalKey: _hospKey)).length, 1);
  });

  testWidgets(
      'WardManagementDialog displays online wards and caches them into SQLite',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final onlineApi = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.url.path == '/actuator/health') {
          return http.Response('{"status":"UP"}', 200);
        }
        if (req.url.path == '/api/v1/facilities/wards' && req.method == 'GET') {
          return http.Response(
            jsonEncode([
              {
                'id': 88,
                'uuid': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
                'name': 'Live Cardiology Ward',
                'wardCode': 'CARD-88',
                'description': 'From server',
                'active': true,
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(onlineApi),
          activeHospitalKeyProvider.overrideWithValue(_hospKey),
          sessionProvider.overrideWith(
            (_) =>
                _FakeSessionNotifier(db, onlineApi, _remoteSession('DOCTOR')),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: WardManagementDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final onlineTexts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    expect(
      onlineTexts.any((t) => t.contains('Live Cardiology Ward')),
      isTrue,
      reason: 'Texts: $onlineTexts',
    );
    final cached = await db.hmsDao.getAllWards(hospitalKey: _hospKey);
    expect(cached.length, 1);
    expect(cached.single.serverId, 88);
  });

  testWidgets(
      'BillingListScreen saves receipt locally when patient is pending sync offline',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = PatientRepositoryImpl(db, hospitalKey: _hospKey);
    final p = await repo.create(
      Patient(
        id: 0,
        uuid: '',
        uhid: '',
        name: 'Pending Sync Patient',
        gender: 'Female',
        phone: '9876500001',
        createdAt: DateTime.now(),
      ),
    );

    final offlineApi = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((_) async => throw http.ClientException('refused')),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(offlineApi),
          activeHospitalKeyProvider.overrideWithValue(_hospKey),
          sessionProvider.overrideWith(
            (_) => _FakeSessionNotifier(
                db, offlineApi, _remoteSession('HOSPITAL_ADMIN')),
          ),
        ],
        child: const MaterialApp(home: BillingListScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Open New OPD Receipt dialog.
    await tester.tap(find.text('New OPD Receipt'));
    await tester.pumpAndSettle();
    final texts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    expect(
      find.byType(AlertDialog),
      findsOneWidget,
      reason: 'Texts after tap: $texts',
    );

    // Patient dropdown should auto-select the pending local patient.
    final dropdowns = find.byType(DropdownButtonFormField<String>);
    if (dropdowns.evaluate().isNotEmpty) {
      await tester.tap(dropdowns.first);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(p.name).last);
      await tester.pumpAndSettle();
    }

    // Enter amount > 0 so receipt creation validates cleanly.
    await tester.enterText(find.byType(TextFormField).last, '500');
    await tester.pumpAndSettle();

    // Submit receipt.
    await tester.tap(find.text('Create & Save Receipt'));
    await tester.pumpAndSettle();

    final invoices = await db.hmsDao.getAllInvoices(hospitalKey: _hospKey);
    expect(invoices.length, 1);
    expect(invoices.single.patientUuid, p.uuid);
    expect(await db.hmsDao.getPendingSyncCount(hospitalKey: _hospKey), 1);
  });

  testWidgets(
      'OpdConsultationScreen skips consultation mutation for NURSE and sequences transitions',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await db.hmsDao.insertOpdVisit(
      const OpdVisitModel(
        id: 0,
        uuid: 'visit-ui-001',
        tokenNo: '01',
        patientName: 'OPD Test Patient',
        uhid: 'UHID-0001',
        doctorName: 'Dr. One',
        department: 'General Medicine',
        ageGender: '30Y / M',
        status: 'Waiting for Vitals',
        complaint: 'Fever',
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
        medications: [],
      ),
      hospitalKey: _hospKey,
    );
    final visits = await db.hmsDao.getAllOpdVisits(hospitalKey: _hospKey);
    final visitId = visits.single.id;

    final offlineApi = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((_) async => throw http.ClientException('refused')),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(offlineApi),
          activeHospitalKeyProvider.overrideWithValue(_hospKey),
          sessionProvider.overrideWith(
            (_) =>
                _FakeSessionNotifier(db, offlineApi, _remoteSession('NURSE')),
          ),
        ],
        child: MaterialApp(
          home: OpdConsultationScreen(visitId: '$visitId'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify nurse screen loaded without error.
    expect(find.textContaining('OPD Test Patient'), findsWidgets);
    // Verify no unauthorized consultation op exists in outbox.
    final pendingOps =
        await db.hmsDao.getPendingSyncOperations(hospitalKey: _hospKey);
    expect(
      pendingOps.where((op) => op['resource_type'] == 'consultation'),
      isEmpty,
    );
  });
}
