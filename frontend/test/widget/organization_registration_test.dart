import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hospital_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/auth/presentation/screens/login_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

  testWidgets(
      'Step 1 makes zero persistence calls and advances to Hospital Super Admin form in memory',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final postPaths = <String>[];
    const existingOrgId = '11111111-1111-4111-8111-111111111111';
    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.method == 'POST') {
          postPaths.add(req.url.path);
        }
        if (req.url.path == '/actuator/health') {
          return http.Response('{"status":"UP"}', 200);
        }
        if (req.url.path == '/api/v1/organizations' && req.method == 'GET') {
          return http.Response(
            jsonEncode([
              {
                'organizationId': existingOrgId,
                'organizationName': 'CarePlus Healthcare Group',
                'createdAt': '2026-01-01T00:00:00Z',
                'updatedAt': '2026-01-01T00:00:00Z',
              }
            ]),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
        ],
        child: const MaterialApp(
          home: LoginScreen(initialTab: AuthTab.createHospital),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Option 2: Existing Organization
    await tester.tap(find.text('Existing Organization'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('organization_dropdown')), findsOneWidget);
    expect(find.byKey(const Key('organization_name_field')), findsNothing);

    // Validation rejects missing organization selection & missing fields
    final nextBtn = find.text('Continue to Admin & Role Accounts');
    await tester.ensureVisible(nextBtn);
    await tester.tap(nextBtn);
    await tester.pumpAndSettle();
    expect(find.text('Select an organization'), findsOneWidget);
    expect(find.text('Hospital name is required'), findsOneWidget);
    expect(find.text('Code is required'), findsOneWidget);
    expect(postPaths, isEmpty);

    // Select the loaded backend organization & fill hospital details
    await tester.ensureVisible(find.byKey(const Key('organization_dropdown')));
    await tester.tap(find.byKey(const Key('organization_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CarePlus Healthcare Group').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Hospital / Facility Name *'),
      'CarePlus City Branch',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Branch Code *'),
      'city',
    );
    await tester.ensureVisible(nextBtn);
    await tester.tap(nextBtn);
    await tester.pumpAndSettle();

    // BUG-009: NO POST persistence occurred during Step 1!
    expect(postPaths, isEmpty);
    expect(find.text('Create Hospital Super Admin Account'), findsOneWidget);
    expect(
      find.text('Hospital ID will be assigned after registration completes'),
      findsOneWidget,
    );
    expect(
      find.text('Hospital Super Admin Full Name *'),
      findsOneWidget,
    );
    expect(
      find.text('Hospital Super Admin Username *'),
      findsOneWidget,
    );
    expect(
      find.text('Hospital Super Admin Password *'),
      findsOneWidget,
    );
    expect(
      find.text('Confirm Hospital Super Admin Password *'),
      findsOneWidget,
    );
  });

  test(
      'Offline hospital creation assigns HOSPITAL_SUPER_ADMIN instead of platform SUPER_ADMIN',
      () async {
    const hospital = HospitalModel(
      uuid: 'offline-bug008-hosp',
      name: 'Bug008 Test Hospital',
      code: 'B008',
      type: 'General Hospital',
      status: 'PENDING_SYNC',
    );
    final hospitalId = await db.hmsDao.createHospitalWithDefaultStaff(
      hospital: hospital,
      superAdminUsername: 'bug008_hsa',
      superAdminFullName: 'Dr. Bug008 Admin',
      superAdminEmail: 'hsa@bug008.test',
      superAdminPassword: 'StrongPassword12!',
      adminUsername: 'bug008_admin',
      adminPassword: 'AdminPassword12!',
      doctorUsername: 'bug008_doc',
      doctorPassword: 'DoctorPassword12!',
      nurseUsername: 'bug008_nurse',
      nursePassword: 'NursePassword12!',
      staffUsername: 'bug008_staff',
      staffPassword: 'StaffPassword12!',
    );
    final rows = await db.customSelect(
      'SELECT role, hospital_id FROM app_users WHERE username = ?',
      variables: [Variable.withString('bug008_hsa')],
    ).get();
    expect(rows, hasLength(1));
    expect(rows.single.read<String>('role'), 'HOSPITAL_SUPER_ADMIN');
    expect(rows.single.read<int>('hospital_id'), hospitalId);
  });

  testWidgets(
      'Step 3 clearly separates Hospital Super Admin (Normal Login) from Platform Super Admin',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async => http.Response('[]', 200)),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
        ],
        child: const MaterialApp(
          home: LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Step 3 (Choose Login Type)
    await tester.tap(find.text('Enter 12-Digit\nCode'));
    await tester.pumpAndSettle();

    expect(find.text('Hospital Super Admin\n& Staff Login'), findsOneWidget);
    expect(
        find.text('Normal Login · Access hospital services'), findsOneWidget);
    expect(find.text('Platform Super Admin\nLogin'), findsOneWidget);
    expect(find.text('Developer verification required'), findsOneWidget);

    // Tapping Platform Super Admin opens Stage 1 Developer Access Verification
    await tester.tap(find.text('Platform Super Admin\nLogin'));
    await tester.pumpAndSettle();
    expect(find.text('Developer Access Verification'), findsOneWidget);

    // Return to Step 3 and tap Hospital Super Admin & Staff Login -> Normal Login
    await tester.ensureVisible(find.text('Back to Login Type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to Login Type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital Super Admin\n& Staff Login'));
    await tester.pumpAndSettle();
    expect(find.text('6. Normal Login'), findsOneWidget);
  });
}
