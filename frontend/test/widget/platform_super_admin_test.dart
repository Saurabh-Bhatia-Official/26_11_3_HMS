import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/auth/presentation/screens/login_screen.dart';
import 'package:hospital_management/features/platform_admin/presentation/screens/platform_super_admin_dashboard_screen.dart';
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
      'Platform Super Admin requires Stage 1 Developer Access Verification before login',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.url.path == '/api/v1/platform-access/verify') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['username'] == 'dev.gate' && body['pin'] == '123456') {
            return http.Response(jsonEncode({'verified': true}), 200);
          }
          return http.Response(
            jsonEncode({'error': 'Invalid developer credentials.'}),
            401,
          );
        }
        return http.Response('[]', 200);
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
        ],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Enter 12-Digit\nCode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Platform Super Admin\nLogin'));
    await tester.pumpAndSettle();

    // Stage 1 is shown
    expect(find.text('Developer Access Verification'), findsOneWidget);

    // Invalid PIN stays on Stage 1 and shows generic error
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Developer Username *'),
      'dev.gate',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Developer PIN *'),
      '000000',
    );
    await tester.tap(find.text('Verify Access'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid developer credentials.'), findsOneWidget);
    expect(find.text('Developer Access Verification'), findsOneWidget);

    // Valid PIN advances to Stage 2 Platform Super Admin Login (no Hospital ID or Forgot Password)
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Developer PIN *'),
      '123456',
    );
    await tester.tap(find.text('Verify Access'));
    await tester.pumpAndSettle();
    expect(find.text('Platform Super Admin Login'), findsOneWidget);
    expect(find.text('12-Digit Hospital ID (optional)'), findsNothing);
    expect(find.text('Forgot Password?'), findsNothing);
  });

  testWidgets(
      'PlatformSuperAdminDashboardScreen loads live data cleanly at 1440x900 and 800x600',
      (tester) async {
    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.url.path == '/api/v1/platform/dashboard') {
          return http.Response(
            jsonEncode({
              'totalHospitals': 3,
              'activeHospitals': 2,
              'approvedHospitals': 2,
              'pendingRegistrations': 1,
              'underReviewHospitals': 0,
              'suspendedHospitals': 0,
              'rejectedRegistrations': 0,
              'deactivatedHospitals': 0,
              'maintenanceMode': false,
              'recentHospitals': [
                {
                  'hospitalUuid': '11111111-1111-4111-8111-111111111111',
                  'hospitalId': '100000000001',
                  'name': 'CareSync Main',
                  'code': 'MAIN',
                  'type': 'General Hospital',
                  'status': 'APPROVED',
                }
              ],
              'recentActivities': [
                {
                  'action': 'HOSPITAL_STATUS_CHANGED',
                  'targetEntity': 'HOSPITAL',
                  'actorUsername': 'platform.root',
                  'result': 'SUCCESS',
                  'occurredAt': '2026-12-24T00:00:00Z',
                }
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/api/v1/platform/monitoring') {
          return http.Response(
            jsonEncode({
              'status': 'UP',
              'databaseStatus': 'UP',
              'apiStatus': 'UP',
              'applicationVersion': '1.0.0',
              'maintenanceMode': false,
              'serverTime': '2026-12-24T00:00:00Z',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );

    for (final size in const [
      Size(1440, 900),
      Size(800, 600),
      Size(390, 844),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            backendApiClientProvider.overrideWithValue(api),
          ],
          child: const MaterialApp(home: PlatformSuperAdminDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Total Hospitals'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('CareSync Main'), findsOneWidget);

      // Verify content starts near the top immediately below the AppBar (not vertically centered).
      final appBarBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
      final firstCardTop = tester.getTopLeft(find.byType(Card).first).dy;
      expect(
        firstCardTop - appBarBottom,
        lessThanOrEqualTo(40),
        reason: 'Dashboard content should be top-aligned at $size',
      );
      expect(tester.takeException(), isNull);
    }

    // Verify shorter modules (e.g. Subscriptions, System Monitoring) also align to the top.
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
        ],
        child: const MaterialApp(home: PlatformSuperAdminDashboardScreen()),
      ),
    );
    await tester.pumpAndSettle();
    for (final sectionLabel in const ['Subscriptions', 'System Monitoring']) {
      await tester.tap(find.text(sectionLabel));
      await tester.pumpAndSettle();
      final appBarBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
      final firstCardTop = tester.getTopLeft(find.byType(Card).first).dy;
      expect(
        firstCardTop - appBarBottom,
        lessThanOrEqualTo(40),
        reason: '$sectionLabel content should be top-aligned at 1440x900',
      );
      expect(tester.takeException(), isNull);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets(
      'Registration Requests UI displays details and enforces mandatory rejection reason with confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? rejectedReason;
    bool approvedCalled = false;

    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.url.path == '/api/v1/platform/dashboard') {
          return http.Response(
            jsonEncode({
              'totalHospitals': 1,
              'activeHospitals': 0,
              'approvedHospitals': 0,
              'pendingRegistrations': 1,
              'underReviewHospitals': 0,
              'suspendedHospitals': 0,
              'rejectedRegistrations': 0,
              'deactivatedHospitals': 0,
              'maintenanceMode': false,
              'recentHospitals': [],
              'recentActivities': [],
            }),
            200,
          );
        }
        if (req.url.path == '/api/v1/platform/hospital-registrations') {
          return http.Response(
            jsonEncode([
              {
                'registrationId': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
                'status': 'PENDING',
                'hospitalId': '100000000099',
                'name': 'Pending Care Hospital',
                'code': 'PCH01',
                'type': 'General Hospital',
                'organizationName': 'Pending Org',
                'firstAdminFullName': 'Dr. Pending Owner',
                'firstAdminUsername': 'pending.owner',
                'email': 'owner@pendingcare.test',
                'phone': '9876543210',
                'city': 'Pune',
                'state': 'Maharashtra',
                'submittedAt': '2026-12-24T07:00:00Z',
              }
            ]),
            200,
          );
        }
        if (req.url.path.endsWith('/approve')) {
          approvedCalled = true;
          return http.Response(jsonEncode({'status': 'APPROVED'}), 200);
        }
        if (req.url.path.endsWith('/reject')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          rejectedReason = body['reason']?.toString();
          return http.Response('', 204);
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
        child: const MaterialApp(home: PlatformSuperAdminDashboardScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Registration Requests'));
    await tester.pumpAndSettle();

    expect(find.text('Pending Care Hospital (PCH01)'), findsOneWidget);
    expect(find.textContaining('100000000099'), findsOneWidget);
    expect(find.textContaining('Pending Org'), findsOneWidget);
    expect(find.textContaining('Pune, Maharashtra'), findsOneWidget);

    // Reject requires a confirmation dialog AND a mandatory rejection reason.
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Rejection'), findsOneWidget);

    // Submitting without reason stays open and shows validation error.
    await tester.tap(find.widgetWithText(FilledButton, 'Reject'));
    await tester.pumpAndSettle();
    expect(find.text('A rejection reason is required.'), findsOneWidget);
    expect(rejectedReason, isNull);

    // Submitting with reason calls the backend with the reason.
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Rejection Reason *'),
      'Incomplete license details',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Reject'));
    await tester.pumpAndSettle();
    expect(rejectedReason, equals('Incomplete license details'));

    // Approve requires confirmation dialog.
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Approval'), findsOneWidget);
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('Approve'),
    ));
    await tester.pumpAndSettle();
    expect(approvedCalled, isTrue);
  });

  testWidgets(
      'Change Status dialog handles PENDING, all supported statuses, and unknown/lowercase values without Dropdown crash',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final statusUpdates = <Map<String, dynamic>>[];
    List<Map<String, dynamic>> hospitals = [
      {
        'hospitalUuid': 'uuid-pending',
        'hospitalId': '100000000010',
        'name': 'Pending Hospital',
        'code': 'PH01',
        'type': 'General Hospital',
        'status': 'PENDING',
      },
      {
        'hospitalUuid': 'uuid-review',
        'hospitalId': '100000000011',
        'name': 'Review Hospital',
        'code': 'RH01',
        'type': 'General Hospital',
        'status': ' under_review ',
      },
      {
        'hospitalUuid': 'uuid-approved',
        'hospitalId': '100000000012',
        'name': 'Approved Hospital',
        'code': 'AH01',
        'type': 'General Hospital',
        'status': 'APPROVED',
      },
      {
        'hospitalUuid': 'uuid-active',
        'hospitalId': '100000000013',
        'name': 'Active Hospital',
        'code': 'AC01',
        'type': 'General Hospital',
        'status': 'ACTIVE',
      },
      {
        'hospitalUuid': 'uuid-suspended',
        'hospitalId': '100000000014',
        'name': 'Suspended Hospital',
        'code': 'SH01',
        'type': 'General Hospital',
        'status': 'SUSPENDED',
      },
      {
        'hospitalUuid': 'uuid-rejected',
        'hospitalId': '100000000015',
        'name': 'Rejected Hospital',
        'code': 'RJ01',
        'type': 'General Hospital',
        'status': 'REJECTED',
      },
      {
        'hospitalUuid': 'uuid-deactivated',
        'hospitalId': '100000000016',
        'name': 'Deactivated Hospital',
        'code': 'DH01',
        'type': 'General Hospital',
        'status': 'DEACTIVATED',
      },
      {
        'hospitalUuid': 'uuid-legacy',
        'hospitalId': '100000000017',
        'name': 'Legacy Status Hospital',
        'code': 'LG01',
        'type': 'General Hospital',
        'status': 'legacy_unknown',
      },
    ];

    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.url.path == '/api/v1/platform/dashboard') {
          return http.Response(
            jsonEncode({
              'totalHospitals': hospitals.length,
              'activeHospitals': 1,
              'approvedHospitals': 1,
              'pendingRegistrations': 1,
              'underReviewHospitals': 1,
              'suspendedHospitals': 1,
              'rejectedRegistrations': 1,
              'deactivatedHospitals': 1,
              'maintenanceMode': false,
              'recentHospitals': [],
              'recentActivities': [],
            }),
            200,
          );
        }
        if (req.url.path == '/api/v1/platform/hospitals/search') {
          return http.Response(
            jsonEncode({
              'items': hospitals,
              'totalElements': hospitals.length,
              'page': 0,
              'size': 20,
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/status')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final uuid = req.url.pathSegments[req.url.pathSegments.length - 2];
          statusUpdates.add({'uuid': uuid, ...body});
          hospitals = [
            for (final item in hospitals)
              if (item['hospitalUuid'] == uuid)
                {...item, 'status': body['status']}
              else
                item,
          ];
          return http.Response(
            jsonEncode({'hospitalUuid': uuid, 'status': body['status']}),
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
        child: const MaterialApp(home: PlatformSuperAdminDashboardScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hospital Management'));
    await tester.pumpAndSettle();

    final changeButtons = find.text('Change Status');
    expect(changeButtons, findsNWidgets(hospitals.length));

    // Verify every single hospital opens Change Status without Dropdown crash.
    for (int i = 0; i < hospitals.length; i++) {
      await tester.ensureVisible(changeButtons.at(i));
      await tester.tap(changeButtons.at(i));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'Change Status crashed for status=${hospitals[i]['status']}');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }

    // Open PENDING hospital -> verify APPROVED/ACTIVE are NOT offered directly
    // and transition PENDING -> UNDER_REVIEW succeeds and updates list.
    await tester.ensureVisible(changeButtons.first);
    await tester.tap(changeButtons.first);
    await tester.pumpAndSettle();
    expect(
      find.text(
          'To approve and provision accounts for this hospital, use Registration Requests.'),
      findsOneWidget,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(DropdownMenuItem<String>),
        matching: find.text('APPROVED'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(DropdownMenuItem<String>),
        matching: find.text('ACTIVE'),
      ),
      findsNothing,
    );
    await tester.tap(find.text('UNDER_REVIEW').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();

    expect(statusUpdates, hasLength(1));
    expect(statusUpdates.first['uuid'], 'uuid-pending');
    expect(statusUpdates.first['status'], 'UNDER_REVIEW');
  });
}
