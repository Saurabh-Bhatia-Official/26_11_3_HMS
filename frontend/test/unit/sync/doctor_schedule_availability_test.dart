import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/online_clinical_api.dart';
import 'package:hospital_management/features/appointments/presentation/screens/appointment_form_screen.dart';
import 'package:hospital_management/features/appointments/presentation/screens/online_clinical_workspace.dart';
import 'package:hospital_management/features/staff/presentation/screens/staff_list_screen.dart';
import 'package:hospital_management/features/staff/presentation/widgets/doctor_schedule_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospAUuid = '4afb879e-e2cc-48eb-b13c-13fb14d117c9';
const _hospBUuid = '22222222-2222-4222-8222-222222222222';
const _hospAKey = 'uuid:$_hospAUuid';
const _doctorProfileUuid = '72c8f79a-9325-499a-892c-4844828b2818';
const _staffRowUuid = '2feaf312-6115-462b-b0ad-170cde803260';
const _patientUuid = 'b2697c8c-5cc1-4c5d-8d80-264d06aa490f';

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
  BackendApiClient api,
) async {
  final notifier = SessionNotifier(db, api);
  final err = await notifier.loginWithHospitalId(
    hospitalId: '100000000009',
    username: 'sahyadri_admin',
    password: 'StrongPassword12!',
    loginType: 'USER',
  );
  expect(err, isNull);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return notifier;
}

Map<String, dynamic> _authResponse({String role = 'HOSPITAL_ADMIN'}) => {
      'accessToken': 'jwt-sahyadri',
      'refreshToken': 'ref-sahyadri',
      'tokenType': 'Bearer',
      'expiresIn': 900,
      'user': {
        'id': 51,
        'username': 'sahyadri_admin',
        'fullName': 'Sahyadri Admin',
        'role': role,
        'hospitalId': 100000000009,
        'publicHospitalId': '100000000009',
        'hospitalUuid': _hospAUuid,
        'hospitalName': 'Sahyadri Multispeciality Hospital',
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues(const {});

  group('Doctor Schedule Availability & Slot Guard Regression Tests', () {
    testWidgets(
        'doctor without schedule displays 0 available slots, disables booking, and never calls POST /api/v1/appointments; configuring schedule enables valid slot booking',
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
        const StaffModel(
          id: 9,
          serverId: 9,
          uuid: _staffRowUuid,
          name: 'Dr. Amit Kulkarni',
          role: 'Doctor',
          regNo: 'TEST-MMC-2026-002',
          department: 'General Medicine',
          phone: '9888888888',
          email: 'dr.amit@sahyadri.org',
          feePaise: 50000,
          status: 'Active',
        ),
        hospitalKey: _hospAKey,
        enqueueSync: false,
      );

      await db.patientSyncDao.applyRemoteSnapshot(
        {
          'id': 99,
          'uuid': _patientUuid,
          'uhid': 'UHID-689964071431',
          'name': 'Amit Kulkarni',
          'gender': 'Male',
          'ageYears': 34,
          'phone': '9777777777',
          'status': 'ACTIVE',
          'version': 1,
          'hospitalUuid': _hospAUuid,
        },
        hospitalKey: _hospAKey,
      );

      var hasSchedule = false;
      var appointmentPostCalls = 0;
      final scheduleList = <Map<String, dynamic>>[];
      Map<String, dynamic>? postedAppointmentBody;
      String? lastQueriedDate;

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000009',
                'hospitalUuid': _hospAUuid,
                'name': 'Sahyadri Multispeciality Hospital',
                'timeZone': 'Asia/Kolkata',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/staff') {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'uuid': _staffRowUuid,
                  'name': 'Dr. Amit Kulkarni',
                  'role': 'doctor',
                  'department': 'General Medicine',
                  'specialisation': 'General Medicine',
                  'regNo': 'TEST-MMC-2026-002',
                  'phone': '9888888888',
                  'email': 'dr.amit@sahyadri.org',
                  'consultationFeePaise': 50000,
                  'active': true,
                  'hospitalUuid': _hospAUuid,
                }
              ]),
              200,
            );
          }
          if (request.url.path == '/api/v1/doctors') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': _doctorProfileUuid,
                    'staffId': 9,
                    'displayName': 'Dr. Amit Kulkarni',
                    'specialization': 'General Medicine',
                    'departmentName': 'General Medicine',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          if (request.url.path ==
                  '/api/v1/doctors/$_doctorProfileUuid/schedules' &&
              request.method == 'GET') {
            return http.Response(jsonEncode(scheduleList), 200);
          }
          if (request.url.path ==
                  '/api/v1/doctors/$_doctorProfileUuid/schedules' &&
              request.method == 'POST') {
            hasSchedule = true;
            final reqBody = jsonDecode(request.body) as Map<String, dynamic>;
            final created = {
              'id': 'sched-1',
              'doctorId': _doctorProfileUuid,
              'dayOfWeek': reqBody['dayOfWeek'],
              'startTime': reqBody['startTime'],
              'endTime': reqBody['endTime'],
              'slotMinutes': reqBody['slotMinutes'],
              'effectiveFrom': reqBody['effectiveFrom'],
              'effectiveUntil': reqBody['effectiveUntil'],
              'active': true,
            };
            scheduleList.add(created);
            return http.Response(jsonEncode(created), 201);
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/schedule-exceptions') {
            return http.Response('[]', 200);
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/availability') {
            lastQueriedDate = request.url.queryParameters['date'];
            if (!hasSchedule) {
              return http.Response('[]', 200);
            }
            final futureDay = lastQueriedDate ?? '2099-01-10';
            return http.Response(
              jsonEncode([
                {
                  'localStartTime': '14:00:00',
                  'localEndTime': '14:20:00',
                  'startsAt': '${futureDay}T14:00:00+05:30',
                  'endsAt': '${futureDay}T14:20:00+05:30',
                  'slotMinutes': 20,
                }
              ]),
              200,
            );
          }
          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'POST') {
            appointmentPostCalls++;
            postedAppointmentBody =
                jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'appointmentUuid': 'apt-created-1',
                'patientUuid': postedAppointmentBody!['patientUuid'],
                'patientName': 'Amit Kulkarni',
                'patientUhid': 'UHID-689964071431',
                'doctorUuid': postedAppointmentBody!['doctorUuid'],
                'doctorName': 'Dr. Amit Kulkarni',
                'startsAt': postedAppointmentBody!['startsAt'],
                'appointmentType': postedAppointmentBody!['appointmentType'],
                'status': 'SCHEDULED',
                'hospitalUuid': _hospAUuid,
              }),
              201,
            );
          }
          if (request.url.path == '/api/v1/appointments' &&
              request.method == 'GET') {
            return http.Response('{"items":[]}', 200);
          }
          if (request.url.path == '/api/v1/patients') {
            return http.Response('{"items":[]}', 200);
          }
          return http.Response('[]', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000009',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Sahyadri Multispeciality Hospital',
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

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const AppointmentFormScreen(),
          ),
          GoRoute(
            path: AppRoutes.appointments,
            builder: (_, __) => const Scaffold(body: Text('BOOKED_OK')),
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

      // Switch to a guaranteed future date (next month 10th)
      await tester.tap(find.textContaining('Date:'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // 1) Doctor without schedule -> shows 0 available slots banner & button is disabled
      expect(find.textContaining('0 available slots on'), findsOneWidget);
      expect(find.text('Configure Doctor Schedule'), findsOneWidget);

      final submitBtnFinder = find.widgetWithText(
        FilledButton,
        'Confirm Booking & Issue Token Slip',
      );
      final FilledButton disabledButton = tester.widget(submitBtnFinder);
      expect(disabledButton.onPressed, isNull);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Patient Name & UHID *'),
        'Amit Kulkarni (UHID-689964071431)',
      );
      await tester.pumpAndSettle();

      // Attempt tap even if scrolled -> must NOT fire POST /api/v1/appointments
      await tester.ensureVisible(submitBtnFinder);
      await tester.tap(submitBtnFinder, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(appointmentPostCalls, 0);

      // 2) Admin configures Doctor Schedule right from the guidance button
      await tester.tap(find.text('Configure Doctor Schedule'));
      await tester.pumpAndSettle();
      expect(find.byType(DoctorScheduleDialog), findsOneWidget);

      await tester.tap(find.text('Add Schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // 3) Server-available 02:00 PM (+05:30) slot now renders and enables submission
      expect(find.text('02:00 PM'), findsOneWidget);
      final FilledButton enabledButton = tester.widget(submitBtnFinder);
      expect(enabledButton.onPressed, isNotNull);

      await tester.ensureVisible(submitBtnFinder);
      await tester.tap(submitBtnFinder);
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 40));
        if (find.text('BOOKED_OK').evaluate().isNotEmpty) break;
      }

      expect(appointmentPostCalls, 1);
      expect(
        postedAppointmentBody?['doctorUuid'],
        _doctorProfileUuid,
      );
      expect(
        postedAppointmentBody?['patientUuid'],
        _patientUuid,
      );
      expect(
        postedAppointmentBody?['startsAt'],
        '${lastQueriedDate!}T14:00:00+05:30',
      );
      expect(find.text('BOOKED_OK'), findsOneWidget);
    });

    testWidgets(
        'StaffListScreen Doctor Schedules action resolves doctorUuid by staffId and opens DoctorScheduleDialog',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      db.activeHospitalKeyResolver = () => _hospAKey;
      await db.open();
      addTearDown(db.close);

      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authResponse()), 200);
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000009',
                'hospitalUuid': _hospAUuid,
                'name': 'Sahyadri Multispeciality Hospital',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/staff') {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'uuid': _staffRowUuid,
                  'name': 'Dr. Amit Kulkarni',
                  'role': 'doctor',
                  'department': 'General Medicine',
                  'specialisation': 'General Medicine',
                  'regNo': 'TEST-MMC-2026-002',
                  'phone': '9888888888',
                  'email': 'dr.amit@sahyadri.org',
                  'consultationFeePaise': 50000,
                  'active': true,
                  'hospitalUuid': _hospAUuid,
                }
              ]),
              200,
            );
          }
          if (request.url.path == '/api/v1/doctors') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': _doctorProfileUuid,
                    'staffId': 9,
                    'displayName': 'Dr. Amit Kulkarni',
                    'specialization': 'General Medicine',
                    'departmentName': 'General Medicine',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/schedules') {
            return http.Response('[]', 200);
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/schedule-exceptions') {
            return http.Response('[]', 200);
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/availability') {
            return http.Response('[]', 200);
          }
          return http.Response('[]', 200);
        }),
      );

      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000009',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Sahyadri Multispeciality Hospital',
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

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: StaffListScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Doctor Schedules'));
      await tester.pumpAndSettle();

      expect(find.byType(DoctorScheduleDialog), findsOneWidget);
      expect(find.textContaining('0 available slots on this date.'),
          findsOneWidget);
      expect(find.text('Add Schedule'), findsOneWidget);
    });

    testWidgets(
        'OnlineClinicalWorkspace disables Book button and shows message when doctor has 0 available slots',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = _MemoryOnlineTokenStore();
      final client = HospitalApiClient(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-login') {
            return http.Response(
              jsonEncode(_authResponse(role: 'ADMIN')),
              200,
            );
          }
          if (request.url.path == '/api/auth/me') {
            return http.Response(
              jsonEncode(_authResponse(role: 'ADMIN')['user']),
              200,
            );
          }
          if (request.url.path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '100000000009',
                'hospitalUuid': _hospAUuid,
                'name': 'Sahyadri Multispeciality Hospital',
                'timeZone': 'Asia/Kolkata',
                'status': 'APPROVED',
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/patients') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'uuid': _patientUuid,
                    'uhid': 'UHID-689964071431',
                    'name': 'Amit Kulkarni',
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/doctors') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': _doctorProfileUuid,
                    'displayName': 'Dr. Amit Kulkarni',
                    'specialization': 'General Medicine',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/availability') {
            return http.Response('[]', 200);
          }
          return http.Response('{"items":[]}', 200);
        }),
      );
      final onlineSession =
          OnlineHospitalSessionNotifier(client, store, autoRestore: false);
      await onlineSession.login(
        hospitalId: '100000000009',
        username: 'sahyadri_admin',
        password: 'StrongPassword12!',
      );
      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: '100000000009',
        hospitalUuid: _hospAUuid,
        hospitalName: 'Sahyadri Multispeciality Hospital',
      )!;
      final onlineApi = OnlineClinicalApi(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/v1/patients') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'uuid': _patientUuid,
                    'uhid': 'UHID-689964071431',
                    'name': 'Amit Kulkarni',
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/doctors') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': _doctorProfileUuid,
                    'displayName': 'Dr. Amit Kulkarni',
                    'specialization': 'General Medicine',
                    'active': true,
                    'hospitalUuid': _hospAUuid,
                  }
                ],
              }),
              200,
            );
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/availability') {
            return http.Response('[]', 200);
          }
          return http.Response('{"items":[]}', 200);
        }),
        accessToken: onlineSession.accessTokenForApi,
        refreshAccessToken: onlineSession.refreshAccessTokenForApi,
        expectedHospitalKey: _hospAKey,
      );

      final container = ProviderContainer(
        overrides: [
          onlineHospitalSessionProvider.overrideWith((_) => onlineSession),
          onlineClinicalApiProvider.overrideWithValue(onlineApi),
          activeTenantContextProvider.overrideWithValue(ctx),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: OnlineClinicalWorkspace()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Book'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('0 available slots for this doctor on'),
        findsOneWidget,
      );
      final FilledButton dialogBook = tester.widget(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Book'),
        ),
      );
      expect(dialogBook.onPressed, isNull);
    });

    test(
        'HmsRemoteRepository rejects cross-hospital doctor schedule/availability responses and preserves calendar date',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.open();
      addTearDown(db.close);

      String? capturedDateParam;
      final api = BackendApiClient(
        baseUrl: 'https://api.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/hospital-id-login') {
            return http.Response(jsonEncode(_authResponse()), 200);
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/availability') {
            capturedDateParam = request.url.queryParameters['date'];
            return http.Response(
              jsonEncode([
                {
                  'localStartTime': '14:00:00',
                  'localEndTime': '14:20:00',
                  'startsAt': '2026-12-18T14:00:00+05:30',
                  'endsAt': '2026-12-18T14:20:00+05:30',
                  'slotMinutes': 20,
                }
              ]),
              200,
            );
          }
          if (request.url.path ==
              '/api/v1/doctors/$_doctorProfileUuid/schedules') {
            return http.Response(
              jsonEncode([
                {
                  'id': 'sched-cross-tenant',
                  'doctorId': _doctorProfileUuid,
                  'hospitalUuid': _hospBUuid,
                  'dayOfWeek': 5,
                }
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );
      await _signInStandardHms(db, api);

      final repo = HmsRemoteRepository(
        api,
        expectedHospitalKey: _hospAKey,
        activeHospitalKeyReader: () => _hospAKey,
      );

      final slots = await repo.doctorAvailability(
        _doctorProfileUuid,
        DateTime(2026, 12, 18, 23, 30),
      );
      expect(capturedDateParam, '2026-12-18');
      expect(slots.single['startsAt'], '2026-12-18T14:00:00+05:30');

      await expectLater(
        () => repo.doctorSchedules(_doctorProfileUuid),
        throwsA(isA<TenantContextException>()),
      );
    });
  });
}
