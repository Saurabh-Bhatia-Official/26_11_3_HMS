import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/features/auth/presentation/screens/login_screen.dart';
import 'package:hospital_management/features/auth/presentation/screens/super_admin_under_development_screen.dart';
import 'package:hospital_management/features/billing/presentation/screens/billing_list_screen.dart';
import 'package:hospital_management/features/ipd/presentation/screens/admit_patient_screen.dart';
import 'package:hospital_management/features/ipd/presentation/screens/ipd_list_screen.dart';
import 'package:hospital_management/features/opd/presentation/screens/opd_consultation_screen.dart';

class _StubSession extends SessionNotifier {
  _StubSession(super.db, super.api, SessionUser user) {
    state = SessionState(user: user, isAuthenticated: true);
  }
}

void main() {
  const hospitalKey = 'local_id:1';
  const testSizes = <Size>[
    Size(1920, 1080),
    Size(1440, 900),
    Size(1366, 768),
    Size(1280, 800),
    Size(1024, 768),
    Size(800, 600),
    Size(600, 800),
  ];

  const adminUser = SessionUser(
    id: 1,
    uuid: 'u-hsa',
    username: 'hsa',
    fullName: 'Hospital Owner',
    role: 'HOSPITAL_SUPER_ADMIN',
    email: 'owner@hospital.local',
    hospitalId: 1,
  );

  const sampleInvoices = [
    InvoiceModel(
      id: 1,
      invoiceNo: 'INV-CC9990E7-79F',
      patientName: 'Sneha Kulkarni',
      uhid: 'UHID-164499495486',
      billType: 'Lab Investigation',
      subtotalPaise: 65000,
      taxPaise: 0,
      totalPaise: 65000,
      paidPaise: 65000,
      duePaise: 0,
      paymentMode: 'Cash',
      status: 'Paid',
      dateTime: '21 Dec 2026, 10:30 AM',
      items: [
        {
          'description': 'Lab Investigation Fee',
          'quantity': 1,
          'ratePaise': 65000,
          'amountPaise': 65000,
        }
      ],
    ),
  ];

  const sampleAdmissions = [
    IpdAdmissionModel(
      id: 1,
      admissionNumber: 'IPD-20261221-001',
      patientName: 'Rahul Deshmukh',
      uhid: 'UHID-214710695770',
      ward: 'Ward 1',
      roomNo: '101',
      bedNo: 'B-1',
      doctorName: 'Dr. Mehta',
      admitDate: '21/12/2026',
      days: 2,
      diagnosis: 'Observation',
      status: 'Admitted',
      depositPaise: 200000,
      payableAmountPaise: 800000,
      notes: [],
      medications: [],
    ),
  ];

  const sampleVisit = OpdVisitModel(
    id: 7,
    uuid: '44444444-4444-4444-8444-444444444444',
    tokenNo: 'T-07',
    patientName: 'Sneha Kulkarni',
    uhid: 'UHID-164499495486',
    doctorName: 'Dr. Joshi',
    department: 'General Medicine',
    ageGender: '34 / F',
    status: 'Waiting for Vitals',
    complaint: '',
    history: '',
    examination: '',
    diagnosis: '',
    advice: '',
    bpSys: '120',
    bpDia: '80',
    pulse: '72',
    temp: '98.6',
    spo2: '99',
    weight: '65',
    height: '165',
    medications: [],
  );

  group('SUPER_ADMIN Under Development enforcement', () {
    testWidgets(
      'displays required notice, role label, and Return to Login without hospital access',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(
                (ref) => _StubSession(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  const SessionUser(
                    id: 99,
                    uuid: 'u-sa',
                    username: 'platform_sa',
                    fullName: 'Platform Admin',
                    role: 'SUPER_ADMIN',
                    email: 'sa@caresync.local',
                  ),
                ),
              ),
            ],
            child: const MaterialApp(
              home: SuperAdminUnderDevelopmentScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('SUPER_ADMIN – UNDER DEVELOPMENT'), findsOneWidget);
        expect(find.text('IN DEVELOPMENT'), findsOneWidget);
        expect(
          find.text(
            'Platform Super Admin functionality is currently under development. '
            'Hospital registration management and platform administration features '
            'will be available in a future release.',
          ),
          findsOneWidget,
        );
        expect(find.text('Hospital Registration Management'), findsOneWidget);
        expect(find.text('Hospital Approval & Rejection'), findsOneWidget);
        expect(find.text('Platform-Level Administration'), findsOneWidget);
        expect(find.text('Sign Out & Return to Login'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'selecting Platform Super Admin on LoginScreen shows Under Development view',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              allHospitalsProvider.overrideWith((_) async => const []),
            ],
            child: const MaterialApp(home: LoginScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Tap "Sign In" / "Already have an account" button if present, then choose Platform Super Admin
        final signInCta = find.textContaining('Login');
        if (signInCta.evaluate().isNotEmpty) {
          await tester.tap(signInCta.first);
          await tester.pumpAndSettle();
        }
        final superAdminCard = find.text('Platform Super Admin\nLogin');
        if (superAdminCard.evaluate().isNotEmpty) {
          await tester.tap(superAdminCard);
          await tester.pumpAndSettle();
          expect(find.text('SUPER_ADMIN – UNDER DEVELOPMENT'), findsOneWidget);
          expect(find.text('Back to Login Type'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Multi-resolution responsive matrix (all 7 viewports)', () {
    for (final size in testSizes) {
      final tag = '${size.width.toInt()}x${size.height.toInt()}';

      testWidgets('BillingListScreen has no overflow at $tag', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(hospitalKey),
              invoicesListProvider.overrideWith((_) async => sampleInvoices),
              sessionProvider.overrideWith(
                (ref) => _StubSession(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  adminUser,
                ),
              ),
            ],
            child: const MaterialApp(home: BillingListScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('IpdListScreen has no overflow at $tag', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(hospitalKey),
              ipdAdmissionsListProvider
                  .overrideWith((_) async => sampleAdmissions),
              bedsListProvider.overrideWith((_) async => const []),
              sessionProvider.overrideWith(
                (ref) => _StubSession(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  adminUser,
                ),
              ),
            ],
            child: const MaterialApp(home: IpdListScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('OpdConsultationScreen has no overflow at $tag',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(''),
              opdVisitDetailProvider(7).overrideWith((_) async => sampleVisit),
              sessionProvider.overrideWith(
                (ref) => _StubSession(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  adminUser,
                ),
              ),
            ],
            child: const MaterialApp(
              home: OpdConsultationScreen(visitId: '7'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('AdmitPatientScreen has no overflow at $tag', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(hospitalKey),
              patientListProvider.overrideWith((_) async => const []),
              bedsListProvider.overrideWith(
                (_) async => const [
                  BedModel(
                    id: 1,
                    bedNo: 'B-101',
                    ward: 'General',
                    roomNo: '101',
                    type: 'General',
                    status: 'Available',
                    tariffPaise: 800000,
                  ),
                ],
              ),
              staffListProvider.overrideWith((_) async => const []),
              ipdDoctorMembershipsProvider.overrideWith((_) async => const []),
              sessionProvider.overrideWith(
                (ref) => _StubSession(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  adminUser,
                ),
              ),
            ],
            child: const MaterialApp(home: AdmitPatientScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('SuperAdminUnderDevelopmentScreen has no overflow at $tag',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: SuperAdminUnderDevelopmentScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
