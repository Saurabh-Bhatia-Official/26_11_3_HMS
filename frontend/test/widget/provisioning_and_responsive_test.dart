import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hospital_models.dart';
import 'package:hospital_management/data/models/opd_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/billing/presentation/screens/billing_list_screen.dart';
import 'package:hospital_management/features/hospitals/presentation/widgets/complete_online_provisioning_dialog.dart';
import 'package:hospital_management/features/opd/presentation/screens/opd_consultation_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _canonicalUuid = '77777777-7777-4777-8777-777777777777';
const _canonicalId = '100000000777';

class _StubSession extends SessionNotifier {
  _StubSession(super.db, super.api, SessionState initial) {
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
  });

  tearDown(() async {
    await db.close();
  });

  Future<HospitalModel> seedPendingHospital() async {
    final id = await db.hmsDao.insertHospital(
      const HospitalModel(
        uuid: 'offline-hosp-prov',
        name: 'Offline Provision Test Hospital',
        code: 'OPTH',
        type: 'General Hospital',
        address: '12 Main St',
        phone: '9876543210',
        email: 'opth@test.local',
        taxId: 'TAX-OPTH',
        status: 'PENDING_SYNC',
      ),
    );
    await db.hmsDao.insertWard(
      name: 'Offline Ward',
      wardCode: 'OW-1',
      hospitalKey: 'local_id:$id',
    );
    return (await db.hmsDao.getHospitalById(id))!;
  }

  testWidgets(
      'CompleteOnlineProvisioningDialog validates credentials, shows offline error, and reconciles cleanly online',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final hospital = await seedPendingHospital();
    var online = false;
    final calls = <String>[];

    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (!online) throw http.ClientException('refused');
        if (req.url.path == '/actuator/health') {
          return http.Response('{"status":"UP"}', 200);
        }
        if (req.url.path == '/api/v1/hospital-registrations/hospital') {
          return http.Response(
            jsonEncode({
              'hospitalId': _canonicalId,
              'hospitalName': hospital.name,
              'status': 'APPROVED',
              'setupToken': 'tok-123',
              'timeZone': 'Asia/Kolkata',
            }),
            201,
          );
        }
        if (req.url.path ==
            '/api/v1/hospital-registrations/$_canonicalId/super-admin') {
          return http.Response(
            jsonEncode({
              'registrationId': _canonicalUuid,
              'status': 'APPROVED',
              'hospitalId': _canonicalId,
              'hospitalName': hospital.name,
              'adminUsername': 'opth_superadmin',
            }),
            200,
          );
        }
        if (req.url.path == '/api/auth/hospital-id-login') {
          return http.Response(
            jsonEncode({
              'accessToken': 'tmp-tok',
              'refreshToken': 'tmp-ref',
              'user': {
                'hospitalId': _canonicalId,
                'hospitalUuid': _canonicalUuid,
                'role': 'HOSPITAL_SUPER_ADMIN',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CompleteOnlineProvisioningDialog(hospital: hospital),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Validation rejects short / empty passwords.
    await tester.tap(find.text('Provision Online'));
    await tester.pumpAndSettle();
    expect(
      find.text(
          'Password must be at least 6 characters and max 72 UTF-8 bytes'),
      findsWidgets,
    );

    // Fill valid 6+ char passwords.
    const adminPass = 'SuperAdminPass123!';
    const rolePass = 'RolePass123456!';
    await tester.enterText(
      find.widgetWithText(
          TextFormField, 'Hospital Super Admin Password (6+ chars) *'),
      adminPass,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirm Password *'),
      adminPass,
    );
    for (final label in [
      'Hospital Admin Password *',
      'Doctor Password *',
      'Nurse Password *',
      'Staff Password *',
    ]) {
      await tester.enterText(
        find.widgetWithText(TextFormField, label),
        rolePass,
      );
    }

    // 2. Offline backend returns clear failure without modifying local status.
    await tester.tap(find.text('Provision Online'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Backend is currently unavailable'),
        findsOneWidget);
    expect(
      (await db.hmsDao.getHospitalById(hospital.id))?.status,
      'PENDING_SYNC',
    );

    // 3. Online backend provisions, reconciles ID & local records, and never stores plaintext passwords.
    online = true;
    await tester.tap(find.text('Provision Online'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Canonical Hospital ID: $_canonicalId'),
        findsOneWidget);

    final reconciled = await db.hmsDao.getHospitalById(hospital.id);
    expect(reconciled?.status, 'APPROVED');
    expect(reconciled?.uuid, _canonicalUuid);

    final movedWards =
        await db.hmsDao.getAllWards(hospitalKey: 'uuid:$_canonicalUuid');
    expect(movedWards.length, 1);

    final allSettings =
        await db.customSelect('SELECT value FROM settings').get();
    for (final row in allSettings) {
      final v = row.data['value']?.toString() ?? '';
      expect(v, isNot(contains(adminPass)));
      expect(v, isNot(contains(rolePass)));
    }
  });

  for (final size in const [Size(800, 600), Size(1440, 1024)]) {
    testWidgets(
        'BillingListScreen and OpdConsultationScreen have zero overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const key = 'local_id:1';
      db.activeHospitalKeyResolver = () => key;
      await db.hmsDao.insertOpdVisit(
        const OpdVisitModel(
          id: 0,
          uuid: 'opd-resp-001',
          tokenNo: '07',
          patientName: 'Responsive Patient',
          uhid: 'UHID-0007',
          doctorName: 'Dr. Resp',
          department: 'General Medicine',
          ageGender: '42Y / F',
          status: 'In Consultation',
          complaint: 'Cough',
          history: '',
          examination: '',
          diagnosis: '',
          advice: '',
          bpSys: '120',
          bpDia: '80',
          pulse: '76',
          temp: '98.4',
          spo2: '98',
          weight: '62',
          height: '165',
          medications: [],
        ),
        hospitalKey: key,
      );
      final visitId =
          (await db.hmsDao.getAllOpdVisits(hospitalKey: key)).single.id;

      final api = BackendApiClient(
        baseUrl: 'http://127.0.0.1:12223',
        client: MockClient((_) async => throw http.ClientException('refused')),
      );
      const localSession = SessionState(
        isAuthenticated: true,
        user: SessionUser(
          id: 1,
          uuid: 'u1',
          username: 'admin',
          fullName: 'Local Admin',
          role: 'Admin',
          email: 'a@b.c',
          hospitalId: 1,
          hospitalName: 'CareSync Local',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            backendApiClientProvider.overrideWithValue(api),
            activeHospitalKeyProvider.overrideWithValue(key),
            sessionProvider.overrideWith(
              (_) => _StubSession(db, api, localSession),
            ),
          ],
          child: const MaterialApp(home: BillingListScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            backendApiClientProvider.overrideWithValue(api),
            activeHospitalKeyProvider.overrideWithValue(key),
            sessionProvider.overrideWith(
              (_) => _StubSession(db, api, localSession),
            ),
          ],
          child: MaterialApp(home: OpdConsultationScreen(visitId: '$visitId')),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
