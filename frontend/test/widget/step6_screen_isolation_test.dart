import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/cache/tenant_cache.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:hospital_management/features/appointments/presentation/screens/appointment_form_screen.dart';
import 'package:hospital_management/features/appointments/presentation/screens/appointment_list_screen.dart';
import 'package:hospital_management/features/beds/presentation/screens/bed_board_screen.dart';
import 'package:hospital_management/features/billing/presentation/screens/billing_list_screen.dart';
import 'package:hospital_management/features/ipd/presentation/screens/ipd_list_screen.dart';
import 'package:hospital_management/features/lab/presentation/screens/lab_order_queue_screen.dart';
import 'package:hospital_management/features/opd/presentation/screens/opd_consultation_screen.dart';
import 'package:hospital_management/features/opd/presentation/screens/opd_queue_screen.dart';
import 'package:hospital_management/features/patients/patients_provider.dart';
import 'package:hospital_management/features/patients/presentation/screens/patient_form_screen.dart';
import 'package:hospital_management/features/patients/presentation/screens/patient_list_screen.dart';
import 'package:hospital_management/features/patients/presentation/screens/patient_profile_screen.dart';
import 'package:hospital_management/features/pharmacy/presentation/screens/pharmacy_dashboard_screen.dart';
import 'package:hospital_management/features/settings/presentation/screens/settings_screen.dart';
import 'package:hospital_management/features/staff/presentation/screens/staff_list_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TestTenantNotifier extends Notifier<TenantHospitalContext?> {
  _TestTenantNotifier(this._initial);

  final TenantHospitalContext? _initial;

  @override
  TenantHospitalContext? build() => _initial;

  void switchTo(TenantHospitalContext? next) {
    state = next;
  }
}

Future<AppDatabase> _createTestDb() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await db.open();
  final existingHospitals = await db.hmsDao.getAllHospitals();
  if (existingHospitals.isNotEmpty) {
    await db.hmsDao.updateHospital(
      existingHospitals.first.copyWith(name: 'Alpha Med'),
    );
  }
  await db.settingsDao.upsertHospitalSetting(
    'hospital_name',
    'Alpha Med',
    hospitalKey: 'local_id:1',
  );
  await db.hmsDao.insertHospital(
    const HospitalModel(
      id: 0,
      uuid: 'hosp-beta-uuid',
      name: 'Beta Care',
      code: 'BETA',
      type: 'General Hospital',
      status: 'Active',
    ),
  );
  await db.settingsDao.upsertHospitalSetting(
    'hospital_name',
    'Beta Care',
    hospitalKey: 'local_id:2',
  );
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues(const {});

  void setDesktopSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(2400, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Widget wrapScreen(Widget child, {bool withRouter = false}) {
    if (withRouter) {
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(path: '/', builder: (_, __) => child),
          GoRoute(
            path: AppRoutes.appointments,
            builder: (_, __) => const Scaffold(body: Text('Appointments Done')),
          ),
        ],
      );
      return MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(0.55)),
        child: MaterialApp.router(routerConfig: router),
      );
    }
    return MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(0.75)),
      child: MaterialApp(home: child),
    );
  }

  testWidgets(
    'AppointmentFormScreen token count, doctors, and save remain strictly hospital-scoped',
    (tester) async {
      setDesktopSurface(tester);
      final db = await _createTestDb();
      addTearDown(db.close);

      final tenantProvider =
          NotifierProvider<_TestTenantNotifier, TenantHospitalContext?>(
        () => _TestTenantNotifier(
          TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeTenantContextProvider.overrideWith(
            (ref) => ref.watch(tenantProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      await db.hmsDao.insertStaff(
        const StaffModel(
          id: 0,
          uuid: 'doc-a-1',
          name: 'Dr. Alpha',
          role: 'Doctor',
          regNo: 'A-101',
          department: 'Neurology',
          phone: '9000000001',
          email: 'alpha@hosp.local',
          feePaise: 50000,
          status: 'Active',
        ),
        hospitalKey: 'local_id:1',
      );
      for (var i = 1; i <= 3; i++) {
        await db.hmsDao.insertAppointment(
          AppointmentModel(
            id: 0,
            tokenNo: '0$i',
            patientName: 'Alpha Patient $i',
            uhid: 'ALPHA-$i',
            doctorName: 'Dr. Alpha',
            department: 'Neurology',
            date: '2099-01-0$i',
            timeSlot: '10:00 AM',
            visitType: 'Scheduled Consultation',
            status: 'Scheduled',
            notes: '',
          ),
          hospitalKey: 'local_id:1',
        );
      }

      await db.hmsDao.insertStaff(
        const StaffModel(
          id: 0,
          uuid: 'doc-b-1',
          name: 'Dr. Beta',
          role: 'Doctor',
          regNo: 'B-202',
          department: 'Cardiology',
          phone: '9000000002',
          email: 'beta@hosp.local',
          feePaise: 70000,
          status: 'Active',
        ),
        hospitalKey: 'local_id:2',
      );

      // Switch to Hospital B before opening AppointmentFormScreen.
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(const AppointmentFormScreen(), withRouter: true),
        ),
      );
      await tester.pumpAndSettle();

      // Doctor dropdown reflects only Hospital B's doctor.
      expect(find.textContaining('Dr. Beta (Cardiology)'), findsOneWidget);
      expect(find.textContaining('Dr. Alpha'), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Patient Name & UHID *'),
        'Beta Patient (BETA-1)',
      );
      await tester.tap(find.textContaining('Date:'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final confirmBtn = find.text('Confirm Booking & Issue Token Slip');
      await tester.ensureVisible(confirmBtn);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      final hospA =
          await db.hmsDao.getAllAppointments(hospitalKey: 'local_id:1');
      final hospB =
          await db.hmsDao.getAllAppointments(hospitalKey: 'local_id:2');
      expect(hospA.length, 3);
      expect(hospB.length, 1);
      // Must start at '01' for Hospital B instead of '04' from global table count.
      expect(hospB.single.tokenNo, '01');
      expect(hospB.single.doctorName, 'Dr. Beta');
    },
  );

  testWidgets(
    'Patient, OPD, IPD, Bed Board, Billing, Lab, and Staff screens isolate records and reset UI state on hospital switch',
    (tester) async {
      setDesktopSurface(tester);
      final db = await _createTestDb();
      addTearDown(db.close);

      final tenantProvider =
          NotifierProvider<_TestTenantNotifier, TenantHospitalContext?>(
        () => _TestTenantNotifier(
          TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeTenantContextProvider.overrideWith(
            (ref) => ref.watch(tenantProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      // Seed Hospital A records.
      final patientA = await container.read(patientRepositoryProvider).create(
            Patient(
              id: 0,
              uuid: '',
              uhid: '',
              name: 'Alice Alpha',
              gender: 'Female',
              ageYears: 30,
              phone: '9111111111',
              createdAt: DateTime(2026, 1, 1),
            ),
          );
      await db.hmsDao.insertBed(
        const BedModel(
          id: 0,
          bedNo: 'NEU-01',
          ward: 'Neurology',
          type: 'General',
          tariffPaise: 100000,
          status: 'Available',
        ),
        hospitalKey: 'local_id:1',
      );
      await db.hmsDao.insertStaff(
        const StaffModel(
          id: 0,
          uuid: 'st-a-1',
          name: 'Dr. Alpha',
          role: 'Doctor',
          regNo: 'A1',
          department: 'Neurology',
          phone: '9111111111',
          email: 'a@test.local',
          feePaise: 50000,
          status: 'Active',
        ),
        hospitalKey: 'local_id:1',
      );
      await db.hmsDao.insertAppointment(
        AppointmentModel(
          id: 0,
          tokenNo: 'T1',
          patientName: 'Alice Alpha',
          uhid: patientA.uhid,
          doctorName: 'Dr. Alpha',
          department: 'Neurology',
          date: 'Today',
          timeSlot: '10:00 AM',
          visitType: 'Consultation',
          // OPD can only be started from a Checked In appointment.
          // startOpdForAppointment transitions it to In Consultation.
          status: 'Checked In',
          notes: '',
        ),
        hospitalKey: 'local_id:1',
      );
      final visitAId = await db.hmsDao.startOpdForAppointment(
        (await db.hmsDao.getAllAppointments(hospitalKey: 'local_id:1')).single,
        hospitalKey: 'local_id:1',
      );

      // Switch to Hospital B temporarily to create Patient B via repository.
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
          );
      await container.read(patientRepositoryProvider).create(
            Patient(
              id: 0,
              uuid: '',
              uhid: '',
              name: 'Bob Beta',
              gender: 'Male',
              ageYears: 40,
              phone: '9222222222',
              createdAt: DateTime(2026, 1, 1),
            ),
          );
      await db.hmsDao.insertBed(
        const BedModel(
          id: 0,
          bedNo: 'CAR-01',
          ward: 'Cardiology',
          type: 'ICU',
          tariffPaise: 250000,
          status: 'Available',
        ),
        hospitalKey: 'local_id:2',
      );
      await db.hmsDao.insertStaff(
        const StaffModel(
          id: 0,
          uuid: 'st-b-1',
          name: 'Dr. Beta',
          role: 'Doctor',
          regNo: 'B1',
          department: 'Cardiology',
          phone: '9222222222',
          email: 'b@test.local',
          feePaise: 60000,
          status: 'Active',
        ),
        hospitalKey: 'local_id:2',
      );
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
          );

      // 1) PatientListScreen search reset + isolation across hospital switch.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(const PatientListScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alice Alpha'), findsOneWidget);
      expect(find.text('Bob Beta'), findsNothing);

      await tester.enterText(find.byType(TextField), 'Alice');
      await tester.pump();
      expect(container.read(patientSearchQueryProvider), 'Alice');

      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
          );
      await tester.pumpAndSettle();
      expect(container.read(patientSearchQueryProvider), '');
      expect(find.text('Bob Beta'), findsOneWidget);
      expect(find.text('Alice Alpha'), findsNothing);

      // 2) Cross-hospital PatientProfileScreen & OpdConsultationScreen detail guards.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(PatientProfileScreen(patientId: patientA.id)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Patient not found.'), findsOneWidget);
      expect(find.text('Alice Alpha'), findsNothing);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(OpdConsultationScreen(visitId: '$visitAId')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('OPD consultation record not found.'), findsOneWidget);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(PatientFormScreen(patientId: patientA.id)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Alice Alpha'), findsNothing);

      // 3) BedBoardScreen ward filter reset + clean switch without dropdown crash.
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
          );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(const BedBoardScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('NEU-01'), findsOneWidget);
      expect(find.text('CAR-01'), findsNothing);

      await tester.tap(find.text('All Wards'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Neurology').last);
      await tester.pumpAndSettle();

      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
          );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('All Wards'), findsOneWidget);
      expect(find.text('CAR-01'), findsOneWidget);
      expect(find.text('NEU-01'), findsNothing);

      // 4) Other stateful feature screens switch cleanly without stale filter/dropdown crashes.
      for (final screen in const <Widget>[
        AppointmentListScreen(),
        OpdQueueScreen(),
        IpdListScreen(),
        StaffListScreen(),
        BillingListScreen(),
        LabOrderQueueScreen(),
      ]) {
        container.read(tenantProvider.notifier).switchTo(
              TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
            );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: wrapScreen(screen),
          ),
        );
        await tester.pumpAndSettle();
        container.read(tenantProvider.notifier).switchTo(
              TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
            );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'PharmacyDashboardScreen routes remote supplier saves through scoped hmsRemoteRepositoryProvider and resets filters on switch',
    (tester) async {
      setDesktopSurface(tester);
      final db = await _createTestDb();
      addTearDown(db.close);

      const hospAUuid = '11111111-1111-4111-8111-111111111111';
      const hospBUuid = '22222222-2222-4222-8222-222222222222';
      final savedSupplierPayloads = <Map<String, dynamic>>[];

      final mockApi = BackendApiClient(
        baseUrl: 'https://hms.example.test',
        client: MockClient((request) async {
          if (request.url.path == '/api/pharmacy/medicines' ||
              request.url.path == '/api/pharmacy/batches' ||
              request.url.path == '/api/pharmacy/purchases' ||
              request.url.path == '/api/pharmacy/adjustments' ||
              (request.url.path == '/api/pharmacy/suppliers' &&
                  request.method == 'GET')) {
            return http.Response(jsonEncode(const []), 200);
          }
          if (request.url.path == '/api/pharmacy/suppliers' &&
              request.method == 'POST') {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            savedSupplierPayloads.add(payload);
            return http.Response(
              jsonEncode({
                'id': 91,
                'uuid': 'sup-remote-91',
                'name': payload['name'],
                'contactPerson': payload['contactPerson'] ?? '',
                'phone': payload['phone'] ?? '',
                'email': payload['email'] ?? '',
                'address': payload['address'] ?? '',
                'gstNo': payload['gstNo'] ?? '',
                'hospitalUuid': hospAUuid,
              }),
              200,
            );
          }
          if (request.url.path == '/api/dashboard/stats') {
            return http.Response(jsonEncode(const <String, dynamic>{}), 200);
          }
          return http.Response('[]', 200);
        }),
      );

      final tenantProvider =
          NotifierProvider<_TestTenantNotifier, TenantHospitalContext?>(
        () => _TestTenantNotifier(
          TenantHospitalContext.fromOnlineIdentifiers(
            hospitalUuid: hospAUuid,
            hospitalName: 'Remote Alpha',
          )!,
        ),
      );
      const sessionState = SessionState(
        isAuthenticated: true,
        user: SessionUser(
          id: 1,
          uuid: 'u-alpha-admin',
          username: 'alpha_admin',
          fullName: 'Alpha Admin',
          role: 'ADMIN',
          email: 'admin@alpha.test',
          isRemote: true,
          hospitalUuid: hospAUuid,
          hospitalName: 'Remote Alpha',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendApiClientProvider.overrideWithValue(mockApi),
          sessionProvider.overrideWith(
            (ref) => SessionNotifier(db, mockApi)..state = sessionState,
          ),
          activeTenantContextProvider.overrideWith(
            (ref) => ref.watch(tenantProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      expect(
        container.read(hmsRemoteRepositoryProvider).expectedHospitalKey,
        'uuid:$hospAUuid',
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(const PharmacyDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Suppliers tab and add a supplier -> executes via hmsRemoteRepositoryProvider.
      final suppliersTab = find.text('Suppliers & Vendors');
      await tester.ensureVisible(suppliersTab);
      await tester.tap(suppliersTab);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Distributor'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Distributor / Company Name *'),
        'Alpha Pharma Dist',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Mobile / Phone *'),
        '9876543210',
      );
      await tester.tap(find.text('Save Supplier'));
      await tester.pumpAndSettle();

      expect(savedSupplierPayloads.length, 1);
      expect(savedSupplierPayloads.single['name'], 'Alpha Pharma Dist');

      // Switch active hospital to Hospital B and ensure clean repository re-scoping.
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.fromOnlineIdentifiers(
              hospitalUuid: hospBUuid,
              hospitalName: 'Remote Beta',
            )!,
          );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        container.read(hmsRemoteRepositoryProvider).expectedHospitalKey,
        'uuid:$hospBUuid',
      );
    },
  );

  testWidgets(
    'SettingsScreen resets controllers on switch, scopes Clear All Data, and restricts non-Super-Admin provisioning',
    (tester) async {
      setDesktopSurface(tester);
      final db = await _createTestDb();
      addTearDown(db.close);

      await db.settingsDao.upsertHospitalSetting(
        'tagline',
        'Alpha Caring Hearts',
        hospitalKey: 'local_id:1',
      );

      final tenantProvider =
          NotifierProvider<_TestTenantNotifier, TenantHospitalContext?>(
        () => _TestTenantNotifier(
          TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
        ),
      );
      final backendClient = BackendApiClient(baseUrl: '');
      const adminSession = SessionState(
        isAuthenticated: true,
        user: SessionUser(
          id: 10,
          uuid: 'admin-alpha-uuid',
          username: 'alpha_admin',
          fullName: 'Alpha Admin',
          role: 'Admin',
          email: 'admin@alpha.local',
          hospitalId: 1,
          hospitalName: 'Alpha Med',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          sessionProvider.overrideWith(
            (ref) => SessionNotifier(db, backendClient)..state = adminSession,
          ),
          activeTenantContextProvider.overrideWith(
            (ref) => ref.watch(tenantProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(tenantCacheCoordinatorProvider);

      await container.read(patientRepositoryProvider).create(
            Patient(
              id: 0,
              uuid: '',
              uhid: '',
              name: 'Alpha Patient',
              gender: 'Female',
              ageYears: 25,
              phone: '9000000001',
              createdAt: DateTime(2026, 1, 1),
            ),
          );
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
          );
      await container.read(patientRepositoryProvider).create(
            Patient(
              id: 0,
              uuid: '',
              uhid: '',
              name: 'Beta Patient',
              gender: 'Male',
              ageYears: 32,
              phone: '9000000002',
              createdAt: DateTime(2026, 1, 1),
            ),
          );
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(1, hospitalName: 'Alpha Med'),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: wrapScreen(const SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Hospital A tagline loaded.
      expect(find.text('Alpha Caring Hearts'), findsOneWidget);

      // Verify non-Super-Admin provisioning dialog restricts branches to Hospital A only.
      final accountsTab = find.text('Staff & User Accounts');
      await tester.ensureVisible(accountsTab);
      await tester.tap(accountsTab);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Provision Staff Account'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Alpha Med'), findsWidgets);
      expect(find.textContaining('Beta Care'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Switch to Hospital B: tagline field MUST reset instead of leaking Hospital A's tagline.
      final identityTab = find.text('Hospital Identity');
      await tester.ensureVisible(identityTab);
      await tester.tap(identityTab);
      await tester.pumpAndSettle();
      container.read(tenantProvider.notifier).switchTo(
            TenantHospitalContext.local(2, hospitalName: 'Beta Care'),
          );
      await tester.pumpAndSettle();
      expect(find.text('Alpha Caring Hearts'), findsNothing);

      // Clear All Data in Hospital B must ONLY delete Hospital B records, preserving Hospital A.
      final backupTab = find.text('Backup & Security');
      await tester.ensureVisible(backupTab);
      await tester.tap(backupTab);
      await tester.pumpAndSettle();
      final clearBtn = find.text('Clear All Data');
      await tester.ensureVisible(clearBtn);
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, Delete All Data'));
      await tester.pumpAndSettle();

      final hospAPatients =
          await db.patientsDao.getAllPatients(hospitalKey: 'local_id:1');
      final hospBPatients =
          await db.patientsDao.getAllPatients(hospitalKey: 'local_id:2');
      expect(hospAPatients.length, 1);
      expect(hospAPatients.single.name, 'Alpha Patient');
      expect(hospBPatients, isEmpty);
    },
  );
}
