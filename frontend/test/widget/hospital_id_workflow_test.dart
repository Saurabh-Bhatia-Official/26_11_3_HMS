import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/widgets/hospital_identity_card.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/auth/presentation/screens/login_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'HospitalIdentityCard displays Name, 12-digit Hospital ID, Status and copies ID',
      (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: HospitalIdentityCard(
            hospitalName: 'CareSync City Hospital',
            hospitalId: '100000000042',
            status: 'APPROVED',
            subtitle: 'Public 12-digit Hospital ID',
          ),
        ),
      ),
    );

    expect(find.text('CareSync City Hospital'), findsOneWidget);
    expect(find.text('100000000042'), findsOneWidget);
    expect(find.text('APPROVED'), findsOneWidget);
    expect(find.text('Copy ID'), findsOneWidget);

    await tester.tap(find.text('Copy ID'));
    await tester.pumpAndSettle();

    expect(copiedText, '100000000042');
    expect(find.text('Hospital ID copied to clipboard.'), findsOneWidget);
  });

  testWidgets(
      'LoginScreen shows initial options, registers hospital, displays & copies 12-digit ID, and creates Super Admin',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(() => db.close());

    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/v1/hospital-registrations/hospital') {
        final registrationBody = jsonDecode(request.body) as Map<String, dynamic>;
        expect(registrationBody['timeZone'], 'Asia/Kolkata');
        return http.Response(
          jsonEncode({
            'registrationId': '11111111-1111-4111-8111-111111111111',
            'status': 'APPROVED',
            'submittedAt': '2026-12-08T10:00:00Z',
            'hospitalId': '100000000088',
            'hospitalName': 'Sunrise Medical Center',
            'timeZone': 'Asia/Kolkata',
            'setupToken': 'one-time-setup-token-xyz',
          }),
          201,
        );
      }
      if (request.url.path ==
          '/api/v1/hospital-registrations/100000000088/super-admin') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['setupToken'], 'one-time-setup-token-xyz');
        expect(body['adminUsername'], 'sunrise_admin');
        final roles = (body['roleAccounts'] as List).cast<Map<String, dynamic>>();
        expect(roles.map((r) => r['role']).toSet(),
            {'HOSPITAL_ADMIN', 'DOCTOR', 'NURSE', 'STAFF'});
        return http.Response(
          jsonEncode({
            'registrationId': '11111111-1111-4111-8111-111111111111',
            'status': 'APPROVED',
            'hospitalId': '100000000088',
            'hospitalName': 'Sunrise Medical Center',
            'adminUsername': 'sunrise_admin',
          }),
          201,
        );
      }
      if (request.url.path == '/api/auth/hospital-id-login' ||
          request.url.path == '/api/auth/login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['username'], 'sunrise_admin');
        if (request.url.path == '/api/auth/hospital-id-login') {
          expect(body['hospitalId'], '100000000088');
          expect(body['loginType'], 'USER');
        }
        return http.Response(
          jsonEncode({
            'accessToken': 'access-hsa',
            'refreshToken': 'refresh-hsa',
            'tokenType': 'Bearer',
            'expiresIn': 900,
            'user': {
              'id': 2,
              'username': 'sunrise_admin',
              'fullName': 'Dr. Sunrise',
              'role': 'HOSPITAL_SUPER_ADMIN',
              'hospitalId': 100000000088,
            },
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/hospitals/me') {
        return http.Response(
          jsonEncode({
            'hospitalId': '100000000088',
            'hospitalUuid': '11111111-1111-4111-8111-111111111111',
            'name': 'Sunrise Medical Center',
            'code': 'SMC-01',
            'type': 'Multispeciality Hospital',
            'status': 'APPROVED',
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/hospitals/lookup/100000000001') {
        return http.Response(
          jsonEncode({
            'hospitalId': '100000000001',
            'name': 'Hospital Alpha',
            'hospitalName': 'Hospital Alpha',
            'status': 'APPROVED',
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final apiClient = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: mockClient,
    );
    final router = GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (context, state) => const LoginScreen(),
        ),
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => const Scaffold(
            body: Center(child: Text('Hospital dashboard reached')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(apiClient),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Get Started'), findsOneWidget);
    expect(find.text('Enter 12-Digit\nCode'), findsOneWidget);
    expect(find.text('Create\nAccount'), findsOneWidget);
    expect(find.text('Need Help?'), findsOneWidget);
    expect(find.text('Offline SQLite Mode'), findsNothing);
    expect(find.text('Online Server Connected'), findsNothing);
    expect(find.text('Connect Server'), findsNothing);
    expect(find.text('Configure Server'), findsNothing);

    await tester.tap(find.text('Create\nAccount'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Hospital / Facility Name *'),
        'Sunrise Medical Center');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Branch Code *'), 'SMC-01');

    final registerButton =
        find.widgetWithText(FilledButton, 'Register Hospital & Generate ID');
    await tester.ensureVisible(registerButton);
    await tester.tap(registerButton);
    await tester.pumpAndSettle();

    // Success screen displays actual backend-generated 12-digit ID
    expect(find.text('Hospital Account Created Successfully!'), findsOneWidget);
    expect(find.text('100000000088'), findsOneWidget);

    await tester.tap(find.text('Copy Hospital ID'));
    await tester.pumpAndSettle();
    expect(copiedText, '100000000088');

    final continueBtn = find.text('Set Up Hospital & Role Accounts');
    await tester.ensureVisible(continueBtn);
    await tester.tap(continueBtn);
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Super Admin Full Name *'),
        'Dr. Sunrise');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Super Admin Username *'),
        'sunrise_admin');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Password *'), 'StrongPassword12!');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirm Password *'),
        'StrongPassword12!');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Admin Username *'), 'admin_sunrise');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Admin Password *'),
        'AdminPassword12!');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Doctor Username *'), 'doc_sunrise');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Doctor Password *'),
        'DoctorPass1234!');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Nurse Username *'), 'nurse_sunrise');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Nurse Password *'),
        'NursePass12345!');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Staff / Receptionist Username *'),
        'staff_sunrise');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Staff / Receptionist Password *'),
        'StaffPass12345!');

    final createAdminBtn =
        find.widgetWithText(FilledButton, 'Create Hospital & Role Accounts');
    await tester.ensureVisible(createAdminBtn);
    await tester.tap(createAdminBtn);
    await tester.pumpAndSettle();

    // Lands on hospital user sign-in screen with prefilled Hospital ID and username
    expect(find.text('Sign In to Hospital'), findsOneWidget);
    expect(find.text('Hospital ID: 100000000088'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Password *'), 'StrongPassword12!');
    final signInBtn = find.widgetWithText(FilledButton, 'Sign In to Hospital');
    await tester.ensureVisible(signInBtn);
    await tester.tap(signInBtn);
    await tester.pumpAndSettle();

    expect(find.text('Hospital dashboard reached'), findsOneWidget);
  });

  testWidgets(
      'LoginScreen supports existing hospital lookup and Normal User Login flow',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(() => db.close());

    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/v1/hospitals/lookup/100000000001') {
        return http.Response(
          jsonEncode({
            'hospitalId': '100000000001',
            'name': 'Hospital Alpha',
            'hospitalName': 'Hospital Alpha',
            'status': 'APPROVED',
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final apiClient = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: mockClient,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(apiClient),
        ],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Enter 12-Digit\nCode'));
    await tester.pumpAndSettle();

    expect(find.text('Select Login Type'), findsOneWidget);
    expect(find.text('Platform Super Admin\nLogin'), findsOneWidget);
    expect(find.text('Normal\nLogin'), findsOneWidget);

    await tester.tap(find.text('Normal\nLogin'));
    await tester.pumpAndSettle();

    expect(find.text('Select Hospital / Project'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextFormField, '12-Digit Hospital ID *'),
        '100000000001');
    final continueLookupBtn = find.text('Continue');
    await tester.ensureVisible(continueLookupBtn);
    await tester.tap(continueLookupBtn);
    await tester.pumpAndSettle();

    expect(find.text('Sign In to Hospital'), findsOneWidget);
    expect(find.text('Hospital Alpha'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Username / Email *'),
        findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Password *'), findsOneWidget);
  });

  test('common login ignores public Hospital ID for server authentication',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(() => db.close());

    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/auth/login' ||
          request.url.path == '/api/auth/hospital-id-login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final validLogin = request.url.path == '/api/auth/login'
            ? body.keys.toSet().difference({'username', 'password'}).isEmpty
            : body['loginType'] == 'USER' &&
                body['hospitalId'] == '100000000001';
        if (validLogin &&
            body['username'] == 'nurse_a' &&
            body['password'] == 'StrongPassword12!') {
          return http.Response(
            jsonEncode({
              'accessToken': 'access-nurse',
              'refreshToken': 'refresh-nurse',
              'tokenType': 'Bearer',
              'expiresIn': 900,
              'user': {
                'id': 11,
                'username': 'nurse_a',
                'fullName': 'Nurse A',
                'role': 'NURSE',
                'hospitalId': 100000000001,
                'hospitalUuid': '11111111-1111-4111-8111-111111111111',
              },
            }),
            200,
          );
        }
        return http.Response(
          '{"error":"Invalid hospital ID, username, or password"}',
          401,
        );
      }
      if (request.url.path == '/api/v1/hospitals/me') {
        return http.Response(
          jsonEncode({
            'hospitalId': '100000000001',
            'hospitalUuid': '11111111-1111-4111-8111-111111111111',
            'name': 'Hospital Alpha',
            'code': 'ALP',
            'type': 'Clinic',
            'status': 'APPROVED',
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final api = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: mockClient,
    );
    final notifier = SessionNotifier(db, api);

    final okErr = await notifier.loginWithHospitalId(
      hospitalId: '100000000001',
      username: 'nurse_a',
      password: 'StrongPassword12!',
      loginType: 'USER',
    );
    expect(okErr, isNull);
    expect(notifier.state.isAuthenticated, isTrue);
    expect(notifier.state.user?.publicHospitalId, '100000000001');
    expect(notifier.state.user?.hospitalStatus, 'APPROVED');

    final mismatchErr = await notifier.loginWithHospitalId(
      hospitalId: '100000000002',
      username: 'nurse_a',
      password: 'StrongPassword12!',
      loginType: 'USER',
    );
    expect(mismatchErr, 'Invalid hospital ID, username, or password');

    notifier.logout();
    final commonErr = await notifier.login('nurse_a', 'StrongPassword12!');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(commonErr, isNull);
    expect(notifier.state.user?.hospitalUuid,
        '11111111-1111-4111-8111-111111111111');
  });

  test('remote STAFF login does not request hospital operations APIs',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(() => db.close());

    final paths = <String>[];
    final api = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/auth/hospital-id-login') {
          return http.Response(
            jsonEncode({
              'accessToken': 'staff-access',
              'refreshToken': 'staff-refresh',
              'tokenType': 'Bearer',
              'expiresIn': 900,
              'user': {
                'id': 17,
                'username': 'staff.one',
                'fullName': 'Staff One',
                'role': 'STAFF',
                'hospitalId': 100000000001,
                'hospitalUuid': '11111111-1111-4111-8111-111111111111',
              },
            }),
            200,
          );
        }
        return http.Response('{"error":"Forbidden"}', 403);
      }),
    );
    final notifier = SessionNotifier(db, api);

    final error = await notifier.loginWithHospitalId(
      username: 'staff.one',
      password: 'StrongPassword12!',
      loginType: 'USER',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(error, isNull);
    expect(notifier.state.isAuthenticated, isTrue);
    expect(paths, ['/api/auth/hospital-id-login']);
  });
}
