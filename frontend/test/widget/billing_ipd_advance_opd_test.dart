import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/utils/advance_payment_validator.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/features/billing/presentation/screens/billing_list_screen.dart';
import 'package:hospital_management/features/billing/presentation/screens/invoice_detail_screen.dart';
import 'package:hospital_management/features/ipd/presentation/screens/admit_patient_screen.dart';
import 'package:hospital_management/features/ipd/presentation/screens/ipd_list_screen.dart';
import 'package:hospital_management/features/opd/presentation/screens/opd_consultation_screen.dart';

void main() {
  const hospitalKey = 'local_id:1';
  const otherHospitalKey = 'local_id:2';

  group('AdvancePaymentValidator — mandatory 25% minimum rule', () {
    test('matches all reference payable/minimum examples exactly', () {
      const cases = <int, int>{
        100000: 25000, // ₹1,000 -> ₹250
        200000: 50000, // ₹2,000 -> ₹500
        500000: 125000, // ₹5,000 -> ₹1,250
        800000: 200000, // ₹8,000 -> ₹2,000
        1000000: 250000, // ₹10,000 -> ₹2,500
        1500000: 375000, // ₹15,000 -> ₹3,750
        2000000: 500000, // ₹20,000 -> ₹5,000
      };
      cases.forEach((payable, expectedMin) {
        expect(
          AdvancePaymentValidator.calculateMinimumAdvancePaise(payable),
          expectedMin,
          reason: 'payable=$payable',
        );
      });
    });

    test('rounds odd paise upward (ceil) to match backend BigDecimal', () {
      expect(AdvancePaymentValidator.calculateMinimumAdvancePaise(101), 26);
      expect(AdvancePaymentValidator.calculateMinimumAdvancePaise(100), 25);
      expect(AdvancePaymentValidator.calculateMinimumAdvancePaise(1), 1);
      expect(AdvancePaymentValidator.calculateMinimumAdvancePaise(0), 0);
    });

    test('validates ₹8,000 payable scenarios strictly', () {
      const payable = 800000;
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 100000, // ₹1,000
        ),
        AdvancePaymentValidator.minimumAdvanceErrorMessage,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 199900, // ₹1,999
        ),
        AdvancePaymentValidator.minimumAdvanceErrorMessage,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 0, // ₹0
        ),
        AdvancePaymentValidator.minimumAdvanceErrorMessage,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: -100, // negative
        ),
        isNotNull,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 200000, // ₹2,000 (exact 25%)
        ),
        isNull,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 300000, // ₹3,000
        ),
        isNull,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 800000, // ₹8,000 (full payment)
        ),
        isNull,
      );
      expect(
        AdvancePaymentValidator.validateAdvancePaymentPaise(
          totalPayablePaise: payable,
          advancePaise: 800100, // > total payable
        ),
        isNotNull,
      );
    });

    test('parses decimal rupee strings without floating-point drift', () {
      expect(AdvancePaymentValidator.parseRupeesToPaise('650'), 65000);
      expect(AdvancePaymentValidator.parseRupeesToPaise('650.5'), 65050);
      expect(AdvancePaymentValidator.parseRupeesToPaise('650.50'), 65050);
      expect(AdvancePaymentValidator.parseRupeesToPaise('₹1,250.75'), 125075);
      expect(AdvancePaymentValidator.parseRupeesToPaise(''), isNull);
      expect(AdvancePaymentValidator.parseRupeesToPaise('abc'), isNull);
      expect(AdvancePaymentValidator.parseRupeesToPaise('10.123'), isNull);
    });

    test('calculates remaining balance correctly', () {
      expect(
        AdvancePaymentValidator.calculateRemainingBalancePaise(800000, 200000),
        600000,
      );
      expect(
        AdvancePaymentValidator.calculateRemainingBalancePaise(800000, 800000),
        0,
      );
    });
  });

  group('Billing persistence, filtering, idempotency, and receipt detail', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.hmsDao.initTablesAndSeed();
    });

    tearDown(() async => db.close());

    test('₹650 Lab Investigation invoice persists idempotently per hospital',
        () async {
      const invUuid = '11111111-1111-4111-8111-111111111111';
      const inv = InvoiceModel(
        id: 0,
        uuid: invUuid,
        invoiceNo: 'INV-LAB-650',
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
        dateTime: 'Today, 10:00 AM',
        items: const [
          {
            'description': 'Lab Investigation Fee',
            'quantity': 1,
            'ratePaise': 65000,
            'amountPaise': 65000,
          },
        ],
      );

      await db.hmsDao.insertInvoice(inv, hospitalKey: hospitalKey);
      // Retrying the same invoice UUID/number updates rather than duplicating.
      await db.hmsDao.insertInvoice(inv, hospitalKey: hospitalKey);

      final hospA = await db.hmsDao.getAllInvoices(hospitalKey: hospitalKey);
      final hospB =
          await db.hmsDao.getAllInvoices(hospitalKey: otherHospitalKey);
      expect(hospA, hasLength(1));
      expect(hospA.single.paidPaise, 65000);
      expect(hospA.single.billType, 'Lab Investigation');
      expect(hospB, isEmpty);
    });

    test('HmsRemoteRepository maps lowercase invoiceType to display labels',
        () {
      expect(HmsRemoteRepository.invoiceTypeLabel('lab'), 'Lab Investigation');
      expect(HmsRemoteRepository.invoiceTypeLabel('opd'), 'OPD Consultation');
      expect(
        HmsRemoteRepository.invoiceTypeLabel('pharmacy'),
        'Pharmacy Dispensing',
      );
      expect(HmsRemoteRepository.invoiceTypeLabel('ipd'), 'IPD Interim Bill');
    });

    testWidgets(
      'BillingListScreen filters Lab Investigation and displays backend-coded rows',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final invoices = [
          const InvoiceModel(
            id: 1,
            invoiceNo: 'INV-LAB-01',
            patientName: 'Sneha Kulkarni',
            uhid: 'UHID-164499495486',
            billType: 'lab', // legacy backend lowercase cache value
            subtotalPaise: 65000,
            taxPaise: 0,
            totalPaise: 65000,
            paidPaise: 65000,
            duePaise: 0,
            paymentMode: 'Cash',
            status: 'Paid',
            dateTime: '2026-12-21',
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

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(hospitalKey),
              invoicesListProvider.overrideWith((_) async => invoices),
              sessionProvider.overrideWith(
                (ref) => _StubSessionNotifier(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  const SessionUser(
                    id: 1,
                    uuid: 'u1',
                    username: 'admin',
                    fullName: 'Admin',
                    role: 'ADMIN',
                    email: 'admin@test.local',
                    hospitalId: 1,
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: BillingListScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('INV-LAB-01'), findsOneWidget);
        expect(find.text('Total Collected: ₹650.00'), findsOneWidget);

        // Select Lab Investigation filter
        await tester.tap(find.text('All Invoices'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lab Investigations').last);
        await tester.pumpAndSettle();

        expect(find.text('INV-LAB-01'), findsOneWidget);
        expect(find.text('No invoices recorded.'), findsNothing);
      },
    );

    testWidgets(
      'InvoiceDetailScreen displays item description instead of fallback label',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const invoice = InvoiceModel(
          id: 42,
          invoiceNo: 'INV-LAB-650',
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
          dateTime: '2026-12-21',
          items: [
            {
              'description': 'Lab Investigation Fee',
              'qty': 1,
              'unit_price_paise': 65000,
              'total_paise': 65000,
            }
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(hospitalKey),
              invoiceDetailProvider('42').overrideWith((_) async => invoice),
              invoicesListProvider.overrideWith((_) async => const [invoice]),
              hospitalInfoProvider.overrideWith(
                (_) async => {'name': 'Sahyadri Multispeciality Hospital'},
              ),
            ],
            child: const MaterialApp(
              home: InvoiceDetailScreen(invoiceId: '42'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Lab Investigation Fee'), findsOneWidget);
        expect(find.text('Medical Service'), findsNothing);
      },
    );
  });

  group('IPD admissions, Bed Board integration, and tenant isolation', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.hmsDao.initTablesAndSeed();
    });

    tearDown(() async => db.close());

    test(
      'admit occupies bed, remote sync updates status/room, discharge frees bed',
      () async {
        await db.customStatement(
          '''
          INSERT INTO beds (hospital_key, ward, room_no, bed_no, bed_type, status, tariff_paise)
          VALUES (?, 'Ward 1', '101', 'B-1', 'General', 'Available', 400000)
          ''',
          [hospitalKey],
        );

        const admUuid = '22222222-2222-4222-8222-222222222222';
        await db.hmsDao.insertIpdAdmission(
          const IpdAdmissionModel(
            id: 0,
            uuid: admUuid,
            visitUuid: '33333333-3333-4333-8333-333333333333',
            patientName: 'Rahul Deshmukh',
            uhid: 'UHID-214710695770',
            ward: 'Ward 1',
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
          hospitalKey: hospitalKey,
        );

        final bedsAfterAdmit =
            await db.hmsDao.getAllBeds(hospitalKey: hospitalKey);
        expect(bedsAfterAdmit.single.status, 'Occupied');

        final list =
            await db.hmsDao.getAllIpdAdmissions(hospitalKey: hospitalKey);
        expect(list, hasLength(1));
        expect(list.single.roomNo, '101');
        expect(list.single.payableAmountPaise, 800000);
        expect(list.single.remainingBalancePaise, 600000);
        expect(list.single.admissionNumber, isNotEmpty);

        // Tenant isolation: another hospital cannot see this admission.
        expect(
          await db.hmsDao.getAllIpdAdmissions(hospitalKey: otherHospitalKey),
          isEmpty,
        );

        // Remote refresh updates admissionNumber, roomNumber, and status.
        await db.hmsDao.insertRemoteIpdAdmission(
          {
            'uuid': admUuid,
            'admissionNumber': 'IPD-20261221-ABCDEF',
            'patientName': 'Rahul Deshmukh',
            'uhid': 'UHID-214710695770',
            'doctorName': 'Dr. Mehta',
            'admitDate': '2026-12-21T10:00:00Z',
            'status': 'DISCHARGED',
            'depositPaise': 200000,
            'payableAmountPaise': 800000,
            'bed': {
              'wardName': 'Ward 1',
              'roomNumber': '101-A',
              'bedNo': 'B-1',
            },
          },
          hospitalKey: hospitalKey,
        );
        final refreshed =
            await db.hmsDao.getAllIpdAdmissions(hospitalKey: hospitalKey);
        expect(refreshed.single.admissionNumber, 'IPD-20261221-ABCDEF');
        expect(refreshed.single.roomNo, '101-A');
        expect(refreshed.single.status, 'Discharged');
      },
    );

    testWidgets(
      'IpdListScreen deduplicates ward options, matches exact wards, and counts active only',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final admissions = [
          const IpdAdmissionModel(
            id: 1,
            admissionNumber: 'IPD-001',
            patientName: 'Active Patient',
            uhid: 'UHID-1',
            ward: '1',
            roomNo: '101',
            bedNo: 'B1',
            doctorName: 'Dr. A',
            admitDate: '21/12/2026',
            days: 2,
            diagnosis: 'Fever',
            status: 'Admitted',
            depositPaise: 200000,
            payableAmountPaise: 800000,
            notes: [],
            medications: [],
          ),
          const IpdAdmissionModel(
            id: 2,
            admissionNumber: 'IPD-002',
            patientName: 'Ward Ten Patient',
            uhid: 'UHID-2',
            ward: '10',
            roomNo: '1001',
            bedNo: 'B10',
            doctorName: 'Dr. B',
            admitDate: '20/12/2026',
            days: 1,
            diagnosis: 'Checkup',
            status: 'Admitted',
            depositPaise: 100000,
            payableAmountPaise: 400000,
            notes: [],
            medications: [],
          ),
          const IpdAdmissionModel(
            id: 3,
            admissionNumber: 'IPD-003',
            patientName: 'Old Discharged',
            uhid: 'UHID-3',
            ward: '1',
            roomNo: '102',
            bedNo: 'B2',
            doctorName: 'Dr. A',
            admitDate: '15/12/2026',
            days: 3,
            diagnosis: 'Done',
            status: 'Discharged',
            depositPaise: 100000,
            notes: [],
            medications: [],
          ),
        ];

        final beds = [
          const BedModel(
            id: 1,
            bedNo: 'B1',
            ward: '1',
            roomNo: '101',
            type: 'General',
            status: 'Occupied',
            tariffPaise: 400000,
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeHospitalKeyProvider.overrideWithValue(hospitalKey),
              ipdAdmissionsListProvider.overrideWith((_) async => admissions),
              bedsListProvider.overrideWith((_) async => beds),
              sessionProvider.overrideWith(
                (ref) => _StubSessionNotifier(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  const SessionUser(
                    id: 1,
                    uuid: 'u1',
                    username: 'admin',
                    fullName: 'Admin',
                    role: 'ADMIN',
                    email: 'admin@test.local',
                    hospitalId: 1,
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: IpdListScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Total Inpatients: 2'), findsOneWidget);
        expect(find.text('Active Patient'), findsOneWidget);
        expect(find.text('Ward Ten Patient'), findsOneWidget);
        expect(find.text('Old Discharged'), findsNothing);
        expect(find.text('IPD-001'), findsOneWidget);

        // Filter by ward '1' must NOT match ward '10'.
        await tester.tap(find.text('All Wards'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('1').last);
        await tester.pumpAndSettle();

        expect(find.text('Active Patient'), findsOneWidget);
        expect(find.text('Ward Ten Patient'), findsNothing);
      },
    );

    testWidgets(
      'AdmitPatientScreen enforces 25% minimum advance and disables submit below 25%',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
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
                    tariffPaise: 800000, // ₹8,000/day
                  ),
                ],
              ),
              staffListProvider.overrideWith((_) async => const []),
              ipdDoctorMembershipsProvider.overrideWith((_) async => const []),
              sessionProvider.overrideWith(
                (ref) => _StubSessionNotifier(
                  ref.watch(appDatabaseProvider),
                  ref.watch(backendApiClientProvider),
                  const SessionUser(
                    id: 1,
                    uuid: 'u1',
                    username: 'admin',
                    fullName: 'Admin',
                    role: 'ADMIN',
                    email: 'admin@test.local',
                    hospitalId: 1,
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: AdmitPatientScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Enter ₹1,999 advance against ₹8,000 payable
        final advanceField =
            find.widgetWithText(TextFormField, 'Advance Deposit Amount (₹) *');
        await tester.enterText(advanceField, '1999');
        await tester.pumpAndSettle();

        expect(
          find.text(AdvancePaymentValidator.minimumAdvanceErrorMessage),
          findsOneWidget,
        );
        final submitFinder = find.widgetWithText(
          FilledButton,
          'Confirm Admission & Assign Bed',
        );
        final submitBtnDisabled = tester.widget<FilledButton>(submitFinder);
        expect(submitBtnDisabled.onPressed, isNull);

        // Tap 25% Minimum chip (₹2,000) -> button enables and error clears
        await tester.tap(find.text('25% Minimum (₹2,000)'));
        await tester.pumpAndSettle();
        expect(
          find.text(AdvancePaymentValidator.minimumAdvanceErrorMessage),
          findsNothing,
        );
        final submitBtnEnabled = tester.widget<FilledButton>(submitFinder);
        expect(submitBtnEnabled.onPressed, isNotNull);
        expect(find.text('₹6,000.00'), findsOneWidget); // remaining balance
      },
    );
  });

  group('OpdConsultationScreen redesign responsiveness', () {
    for (final size in const [Size(1440, 1024), Size(800, 600)]) {
      testWidgets(
        'renders redesigned OPD workspace without overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          const visit = OpdVisitModel(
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

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                activeHospitalKeyProvider.overrideWithValue(''),
                opdVisitDetailProvider(7).overrideWith((_) async => visit),
                sessionProvider.overrideWith(
                  (ref) => _StubSessionNotifier(
                    ref.watch(appDatabaseProvider),
                    ref.watch(backendApiClientProvider),
                    const SessionUser(
                      id: 1,
                      uuid: 'u1',
                      username: 'doctor',
                      fullName: 'Dr. Joshi',
                      role: 'DOCTOR',
                      email: 'doc@test.local',
                      hospitalId: 1,
                    ),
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
          expect(find.text('Sneha Kulkarni'), findsOneWidget);
          expect(find.text('ALLERGY CHECK REQUIRED'), findsOneWidget);
          expect(find.text('Save Draft'), findsOneWidget);
          expect(find.text('Quick Diagnosis Templates:'), findsOneWidget);
        },
      );
    }
  });
}

class _StubSessionNotifier extends SessionNotifier {
  _StubSessionNotifier(super.db, super.api, SessionUser user) {
    state = SessionState(user: user, isAuthenticated: true);
  }
}
