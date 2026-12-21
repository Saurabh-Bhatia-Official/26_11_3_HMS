import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/online_clinical_api.dart';
import 'package:hospital_management/features/auth/presentation/screens/online_hospital_dashboard.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospitalId = '123456789012';

void main() {
  testWidgets('shows all dashboard totals, recent appointments and statuses',
      (tester) async {
    final harness = await _harness(Future.value(_populatedDashboard()));
    addTearDown(harness.dispose);

    await tester.pumpWidget(_app(harness.container));
    await tester.pumpAndSettle();

    expect(find.text('Total patients'), findsOneWidget);
    expect(find.text('Total doctors'), findsOneWidget);
    expect(find.text('Total staff'), findsOneWidget);
    expect(find.text('Total appointments'), findsOneWidget);
    expect(find.text("Today's appointments"), findsOneWidget);
    expect(find.text('Pending appointments'), findsOneWidget);
    expect(find.text('Patient One'), findsOneWidget);
    expect(find.textContaining('Doctor One ·'), findsOneWidget);
    expect(find.text('Appointment status summary'), findsOneWidget);
    expect(find.text('In Consultation'), findsOneWidget);
  });

  testWidgets('shows a clear empty dashboard state', (tester) async {
    final harness = await _harness(Future.value(_emptyDashboard()));
    addTearDown(harness.dispose);

    await tester.pumpWidget(_app(harness.container));
    await tester.pumpAndSettle();

    expect(find.text('No hospital dashboard records are available yet.'),
        findsOneWidget);
    expect(find.text('No recent appointments.'), findsOneWidget);
  });

  testWidgets('shows a loading indicator while dashboard data loads',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    final harness = await _harness(pending.future);
    addTearDown(harness.dispose);

    await tester.pumpWidget(_app(harness.container));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pending.complete(_emptyDashboard());
  });

  testWidgets('shows a retry action when the dashboard request fails',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    final harness = await _harness(pending.future);
    addTearDown(harness.dispose);

    await tester.pumpWidget(_app(harness.container));
    pending.completeError(
        const OnlineApiException('Dashboard service unavailable.'));
    await tester.pumpAndSettle();

    expect(find.text('Dashboard data could not be loaded.'), findsOneWidget);
    expect(find.text('Dashboard service unavailable.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}

Widget _app(ProviderContainer container) => UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: OnlineHospitalDashboardScreen()),
    );

Future<_DashboardHarness> _harness(Future<Map<String, dynamic>> stats) async {
  final api = HospitalApiClient(
    baseUri: Uri.parse('https://dashboard.test'),
    client: MockClient(_sessionResponse),
  );
  final notifier = OnlineHospitalSessionNotifier(api, _MemoryTokenStore(),
      autoRestore: false);
  final loginError = await notifier.login(
    username: 'hospital-admin',
    password: 'test-password',
  );
  if (loginError != null) throw StateError(loginError);

  final container = ProviderContainer(overrides: [
    onlineHospitalSessionProvider.overrideWith((ref) => notifier),
    onlineHospitalDashboardStatsProvider.overrideWith((ref) => stats),
  ]);
  return _DashboardHarness(container, api);
}

Map<String, dynamic> _populatedDashboard() => {
      'totalPatients': 12,
      'totalDoctors': 4,
      'totalStaff': 18,
      'totalAppointments': 30,
      'todayAppointments': 5,
      'pendingAppointments': 2,
      'recentAppointments': [
        {
          'appointmentUuid': 'appointment-one',
          'patientName': 'Patient One',
          'doctorName': 'Doctor One',
          'startsAt': '2026-11-27T09:00:00Z',
          'status': 'CONFIRMED',
        }
      ],
      'appointmentStatusSummary': {
        'SCHEDULED': 1,
        'CONFIRMED': 1,
        'CHECKED_IN': 1,
        'IN_PROGRESS': 1,
        'COMPLETED': 1,
        'CANCELLED': 0,
        'NO_SHOW': 0,
      },
    };

Map<String, dynamic> _emptyDashboard() => {
      'totalPatients': 0,
      'totalDoctors': 0,
      'totalStaff': 0,
      'totalAppointments': 0,
      'todayAppointments': 0,
      'pendingAppointments': 0,
      'recentAppointments': <Map<String, dynamic>>[],
      'appointmentStatusSummary': <String, int>{},
    };

Future<http.Response> _sessionResponse(http.Request request) async {
  final response = switch (request.url.path) {
    '/api/auth/hospital-login' => _tokenResponse(),
    '/api/auth/me' => http.Response(
        jsonEncode({
          'id': 5,
          'username': 'hospital-admin',
          'fullName': 'Hospital Admin',
          'role': 'HOSPITAL_ADMIN',
          'hospitalId': _hospitalId,
        }),
        200),
    '/api/v1/hospitals/me' => http.Response(
        jsonEncode({
          'hospitalId': _hospitalId,
          'name': 'North Clinic',
          'code': 'NC-1',
          'type': 'Clinic',
        }),
        200),
    _ => http.Response('{"error":"Unexpected session request"}', 404),
  };
  return response;
}

http.Response _tokenResponse() => http.Response(
      jsonEncode({
        'accessToken': 'dashboard-access',
        'refreshToken': 'dashboard-refresh',
        'tokenType': 'Bearer',
        'expiresIn': 900,
        'user': {
          'id': 5,
          'username': 'hospital-admin',
          'fullName': 'Hospital Admin',
          'role': 'HOSPITAL_ADMIN',
          'hospitalId': _hospitalId,
        },
      }),
      200,
    );

class _MemoryTokenStore implements OnlineTokenStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _DashboardHarness {
  _DashboardHarness(this.container, this.api);

  final ProviderContainer container;
  final HospitalApiClient api;

  void dispose() {
    container.dispose();
    api.close();
  }
}
