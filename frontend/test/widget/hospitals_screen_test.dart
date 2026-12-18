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
      'HospitalsScreen builds cleanly and Add/Edit hospital dialog handles Multispeciality Hospital without Dropdown assertion',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();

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

    // Verify HospitalsScreen renders
    expect(tester.takeException(), isNull);
    expect(find.text('Hospitals & Multi-Branch Network'), findsOneWidget);

    // Tap Register New Hospital button
    final addButton = find.text('Register New Hospital');
    expect(addButton, findsOneWidget);
    await tester.tap(addButton);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Register New Hospital / Branch'), findsOneWidget);
    expect(find.text('Multispeciality Hospital'), findsWidgets);

    // Close dialog
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await db.close();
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
