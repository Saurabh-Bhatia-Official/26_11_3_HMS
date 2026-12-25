import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/features/appointments/presentation/screens/appointment_list_screen.dart';
import 'package:hospital_management/features/audit/presentation/screens/audit_log_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const hospitalKey = 'uuid:11111111-1111-4111-8111-111111111111';

  testWidgets(
      'AuditLogScreen displays freshly recorded logs via autoDispose and refresh button',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(db.close);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        activeHospitalKeyProvider.overrideWithValue(hospitalKey),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuditLogScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No audit logs recorded.'), findsOneWidget);

    // Insert a new audit record and tap Refresh
    await db.hmsDao.insertAuditLog(
      'dr.admin',
      'CREATE',
      'Patient',
      'Registered patient record (UHID-300001)',
      hospitalKey: hospitalKey,
    );
    await tester.tap(find.byTooltip('Refresh Audit Logs'));
    await tester.pumpAndSettle();

    expect(find.text('No audit logs recorded.'), findsNothing);
    expect(find.text('Patient'), findsOneWidget);
    expect(find.textContaining('UHID-300001'), findsOneWidget);
  });

  testWidgets(
      'AppointmentListScreen restores all appointments immediately when returning to All Doctors',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(db.close);

    final staff = [
      const StaffModel(
        id: 1,
        uuid: 'staff-1',
        name: 'Dr. Alice',
        role: 'Doctor',
        department: 'Cardiology',
        phone: '9000000001',
        email: 'alice@test.local',
        regNo: 'DOC-001',
        feePaise: 50000,
        status: 'Active',
      ),
      const StaffModel(
        id: 2,
        uuid: 'staff-2',
        name: 'Dr. Bob',
        role: 'Doctor',
        department: 'Orthopedics',
        phone: '9000000002',
        email: 'bob@test.local',
        regNo: 'DOC-002',
        feePaise: 60000,
        status: 'Active',
      ),
    ];

    final appointments = [
      const AppointmentModel(
        id: 1,
        tokenNo: '1',
        patientName: 'Patient One',
        uhid: 'UHID-3001',
        doctorName: 'Dr. Alice',
        department: 'Cardiology',
        date: '2026-12-25',
        timeSlot: '09:00 AM',
        status: 'Scheduled',
        visitType: 'New',
        notes: '',
      ),
      const AppointmentModel(
        id: 2,
        tokenNo: '2',
        patientName: 'Patient Two',
        uhid: 'UHID-3002',
        doctorName: 'Dr. Bob',
        department: 'Orthopedics',
        date: '2026-12-25',
        timeSlot: '10:00 AM',
        status: 'Scheduled',
        visitType: 'New',
        notes: '',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeHospitalKeyProvider.overrideWithValue(hospitalKey),
          staffListProvider.overrideWith((_) async => staff),
          appointmentsListProvider.overrideWith((_) async => appointments),
        ],
        child: const MaterialApp(home: AppointmentListScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Initially both appointments are visible
    expect(find.text('Total: 2 Slots Booked'), findsOneWidget);
    expect(find.textContaining('Patient One'), findsOneWidget);
    expect(find.textContaining('Patient Two'), findsOneWidget);

    // Select Dr. Alice -> only Patient One visible
    await tester.tap(find.text('All Doctors'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dr. Alice').last);
    await tester.pumpAndSettle();
    expect(find.text('Total: 1 Slots Booked'), findsOneWidget);
    expect(find.textContaining('Patient One'), findsOneWidget);
    expect(find.textContaining('Patient Two'), findsNothing);

    // Return to All Doctors -> BOTH appointments immediately restored
    await tester.tap(find.text('Dr. Alice').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Doctors').last);
    await tester.pumpAndSettle();
    expect(find.text('Total: 2 Slots Booked'), findsOneWidget);
    expect(find.textContaining('Patient One'), findsOneWidget);
    expect(find.textContaining('Patient Two'), findsOneWidget);
  });

  testWidgets(
      'AppointmentListScreen filters Dr. Amit Deshmukh & Dr. Priya Kulkarni even when remote appointment department is empty',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    addTearDown(db.close);

    final staff = [
      const StaffModel(
        id: 1,
        uuid: 'doc-amit-uuid',
        name: 'Dr. Amit Deshmukh',
        role: 'Doctor',
        department: 'Cardiology',
        phone: '9000000001',
        email: 'amit@test.local',
        regNo: 'DOC-101',
        feePaise: 50000,
        status: 'Active',
      ),
      const StaffModel(
        id: 2,
        uuid: 'doc-priya-uuid',
        name: 'Dr. Priya Kulkarni',
        role: 'Doctor',
        department: 'Pediatrics',
        phone: '9000000002',
        email: 'priya@test.local',
        regNo: 'DOC-102',
        feePaise: 60000,
        status: 'Active',
      ),
    ];

    // Remote appointments previously had department hardcoded to ''!
    final appointments = [
      const AppointmentModel(
        id: 1,
        tokenNo: '1',
        doctorUuid: 'doc-amit-uuid',
        patientName: 'Rohan Joshi',
        uhid: 'UHID-3101',
        doctorName: 'Dr. Amit Deshmukh',
        department: '',
        date: '2026-12-25',
        timeSlot: '09:00 AM',
        status: 'Scheduled',
        visitType: 'New',
        notes: '',
      ),
      const AppointmentModel(
        id: 2,
        tokenNo: '2',
        doctorUuid: 'doc-priya-uuid',
        patientName: 'Sneha Patil',
        uhid: 'UHID-3102',
        doctorName: 'Dr. Priya Kulkarni',
        department: '',
        date: '2026-12-25',
        timeSlot: '10:00 AM',
        status: 'Scheduled',
        visitType: 'New',
        notes: '',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeHospitalKeyProvider.overrideWithValue(hospitalKey),
          staffListProvider.overrideWith((_) async => staff),
          appointmentsListProvider.overrideWith((_) async => appointments),
        ],
        child: const MaterialApp(home: AppointmentListScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Total: 2 Slots Booked'), findsOneWidget);

    // Filter Dr. Amit Deshmukh
    await tester.tap(find.text('All Doctors'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dr. Amit Deshmukh').last);
    await tester.pumpAndSettle();
    expect(find.text('Total: 1 Slots Booked'), findsOneWidget);
    expect(find.textContaining('Rohan Joshi'), findsOneWidget);
    expect(find.textContaining('Sneha Patil'), findsNothing);

    // Filter Dr. Priya Kulkarni
    await tester.tap(find.text('Dr. Amit Deshmukh').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dr. Priya Kulkarni').last);
    await tester.pumpAndSettle();
    expect(find.text('Total: 1 Slots Booked'), findsOneWidget);
    expect(find.textContaining('Sneha Patil'), findsOneWidget);
    expect(find.textContaining('Rohan Joshi'), findsNothing);

    // Return to All Doctors
    await tester.tap(find.text('Dr. Priya Kulkarni').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Doctors').last);
    await tester.pumpAndSettle();
    expect(find.text('Total: 2 Slots Booked'), findsOneWidget);
    expect(find.textContaining('Rohan Joshi'), findsOneWidget);
    expect(find.textContaining('Sneha Patil'), findsOneWidget);
  });
}
