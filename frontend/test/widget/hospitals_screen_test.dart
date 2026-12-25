import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/permissions/permission_service.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/hospitals/presentation/screens/hospitals_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'HospitalsScreen builds cleanly, hides legacy local registration bypass, and Edit dialog handles Multispeciality Hospital',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    await db.hmsDao.insertHospital(const HospitalModel(
      uuid: 'local-edit-test',
      name: 'CareSync Edit Hospital',
      code: 'CS-EDIT',
      type: 'Multispeciality Hospital',
    ));

    await tester.binding.setSurfaceSize(const Size(1200, 900));

    const superAdminChecker = PermissionChecker({
      Modules.hospitals: {
        AppActions.view,
        AppActions.create,
        AppActions.edit,
        AppActions.delete,
      },
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          permissionCheckerProvider.overrideWithValue(superAdminChecker),
        ],
        child: const MaterialApp(
          home: HospitalsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify HospitalsScreen renders and legacy approval-bypass button is hidden
    expect(tester.takeException(), isNull);
    expect(find.text('Hospitals & Multi-Branch Network'), findsOneWidget);
    expect(find.text('Register New Hospital'), findsNothing);

    // Tap Edit Hospital Details icon button
    final editButton = find.byTooltip('Edit Hospital Details').first;
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Edit Hospital Entity'), findsOneWidget);
    expect(find.text('Multispeciality Hospital'), findsWidgets);

    // Close dialog
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await db.close();
  });

  testWidgets(
      'Platform Super Admin rejection dialog requires reason and sends it to backend',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'caresync_access_token': 'platform-access-token',
    });
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(db.close);
    await tester.binding.setSurfaceSize(const Size(1200, 900));

    String? capturedReason;
    bool rejected = false;
    final api = BackendApiClient(
      baseUrl: 'http://127.0.0.1:12223',
      client: MockClient((req) async {
        if (req.url.path == '/api/v1/platform/hospital-registrations') {
          if (rejected) return http.Response('[]', 200);
          return http.Response(
            jsonEncode([
              {
                'registrationId': 'reg-123',
                'name': 'Pending Test Hospital',
                'code': 'PTH',
                'type': 'General Hospital',
                'firstAdminUsername': 'pth_admin',
              }
            ]),
            200,
          );
        }
        if (req.url.path ==
            '/api/v1/platform/hospital-registrations/reg-123/reject') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          capturedReason = body['reason']?.toString();
          rejected = true;
          return http.Response('', 204);
        }
        return http.Response('[]', 200);
      }),
    );

    const platformUser = SessionUser(
      id: 1,
      uuid: 'platform-1',
      username: 'platform_super_admin',
      fullName: 'Platform Super Admin',
      role: 'Super Admin',
      email: 'platform@caresync.test',
      backendRole: 'SUPER_ADMIN',
      isRemote: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(api),
          currentUserProvider.overrideWithValue(platformUser),
        ],
        child: const MaterialApp(home: HospitalsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pending Test Hospital (PTH)'), findsOneWidget);
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm Rejection'), findsOneWidget);
    // Confirm Reject button is disabled when reason is empty
    final confirmBtnFinder =
        find.widgetWithText(FilledButton, 'Confirm Reject');
    expect(
      tester.widget<FilledButton>(confirmBtnFinder).onPressed,
      isNull,
    );

    // Entering a reason enables Confirm Reject
    await tester.enterText(
      find.widgetWithText(TextField, 'Rejection Reason *'),
      'Missing accreditation document',
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(confirmBtnFinder).onPressed,
      isNotNull,
    );

    await tester.tap(confirmBtnFinder);
    await tester.pumpAndSettle();

    expect(capturedReason, equals('Missing accreditation document'));
    expect(find.text('Pending Test Hospital (PTH)'), findsNothing);
    expect(
      find.text('Rejected registration for Pending Test Hospital.'),
      findsOneWidget,
    );
  });

  testWidgets('remote hospital admin sees the backend hospital, not local rows',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'caresync_access_token': 'hospital-admin-access',
    });
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(db.close);
    await db.hmsDao.insertHospital(const HospitalModel(
      uuid: 'local-central',
      name: 'CareSync Central Hospital',
      code: 'CS-CENTRAL',
      type: 'Multispeciality Hospital',
    ));

    const user = SessionUser(
      id: 1,
      uuid: 'backend-1',
      username: 'shruti_admin',
      fullName: 'Shruti',
      role: 'Super Admin',
      email: 'shruti@gmail.com',
      hospitalId: 100000000000,
      publicHospitalId: '100000000000',
      hospitalUuid: '11111111-1111-4111-8111-111111111111',
      hospitalName: 'shruti hospital',
      backendRole: 'HOSPITAL_SUPER_ADMIN',
      isRemote: true,
    );
    final apiClient = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/hospitals/me');
        expect(
            request.headers['Authorization'], 'Bearer hospital-admin-access');
        return http.Response(
          jsonEncode({
            'hospitalId': '100000000000',
            'hospitalUuid': '11111111-1111-4111-8111-111111111111',
            'name': 'shruti hospital',
            'code': '01',
            'type': 'Multispeciality Hospital',
            'address': 'shruti road',
            'phone': '1234567890',
            'email': 'shruti@gmail.com',
            'status': 'APPROVED',
          }),
          200,
        );
      }),
    );
    const superAdminChecker = PermissionChecker({
      Modules.hospitals: {
        AppActions.view,
        AppActions.create,
        AppActions.edit,
        AppActions.delete,
      },
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(apiClient),
          currentUserProvider.overrideWithValue(user),
          permissionCheckerProvider.overrideWithValue(superAdminChecker),
        ],
        child: const MaterialApp(home: HospitalsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('shruti hospital'), findsWidgets);
    expect(find.text('CareSync Central Hospital'), findsNothing);
    expect(find.text('Register New Hospital'), findsNothing);
  });
}
