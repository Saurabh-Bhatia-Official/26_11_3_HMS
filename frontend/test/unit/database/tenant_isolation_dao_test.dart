import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

void main() {
  const keyA = 'local_id:1';
  const keyB = 'uuid:22222222-2222-4222-8222-222222222222';
  const uuidB = '22222222-2222-4222-8222-222222222222';
  const uuidA = '11111111-1111-4111-8111-111111111111';

  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
  });

  tearDown(() async => db.close());

  group('DAO Tenant Isolation & Safeguards', () {
    test(
      'throws TenantContextException when hospital-scoped DAO methods are called without a valid hospitalKey (never defaults to empty)',
      () async {
        expect(
          () => db.patientsDao.getAllPatients(),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          () => db.patientsDao.getAllPatients(hospitalKey: ''),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          () => db.patientSyncDao.pending(),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          () => db.hmsDao.getAllStaff(),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          () => db.hmsDao.getDashboardStats(hospitalKey: ''),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          () => db.settingsDao
              .getHospitalSetting('hospital_name', hospitalKey: ''),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          () => db.settingsDao.upsertSetting('opd_fee', '500'),
          throwsA(isA<TenantContextException>()),
        );
      },
    );

    test(
      'PatientsDao isolates patients and allergies across hospitals even with identical UHID, phone, and name, and blocks cross-hospital update/delete/join',
      () async {
        final now = DateTime.utc(2026, 1, 1).toIso8601String();
        // Insert a quarantined NULL patient row directly in SQLite
        await db.customStatement(
          "INSERT INTO patients (hospital_key, uuid, uhid, name, phone, created_at, updated_at, is_deleted) "
          "VALUES (NULL, '33333333-3333-4333-8333-333333333333', 'UHID-001', 'Shared Name', '9999999999', '$now', '$now', 0)",
        );

        final pA = await db.patientsDao.insertPatient(
          PatientsCompanion.insert(
            uuid: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            uhid: 'UHID-001',
            name: 'Shared Name',
            phone: const Value('9999999999'),
            createdAt: now,
            updatedAt: now,
          ),
          hospitalKey: keyA,
        );
        final pB = await db.patientsDao.insertPatient(
          PatientsCompanion.insert(
            uuid: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
            uhid: 'UHID-001',
            name: 'Shared Name',
            phone: const Value('9999999999'),
            createdAt: now,
            updatedAt: now,
          ),
          hospitalKey: keyB,
        );

        final listA = await db.patientsDao.getAllPatients(hospitalKey: keyA);
        final listB = await db.patientsDao.getAllPatients(hospitalKey: keyB);
        expect(listA.map((e) => e.id).toList(), [pA]);
        expect(listB.map((e) => e.id).toList(), [pB]);

        // Cross-hospital reads by ID / UHID / Phone / Search return only owner's record
        expect(await db.patientsDao.findPatientById(pB, hospitalKey: keyA),
            isNull);
        expect(
          (await db.patientsDao
                  .findPatientByUhid('UHID-001', hospitalKey: keyA))
              ?.id,
          pA,
        );
        expect(
          (await db.patientsDao
                  .findPatientByPhone('9999999999', hospitalKey: keyB))
              ?.id,
          pB,
        );
        expect(
          (await db.patientsDao.searchPatients('Shared', hospitalKey: keyA))
              .map((e) => e.id),
          [pA],
        );

        // Cross-hospital update and soft-delete fail safely and leave B untouched
        final updatedCross = await db.patientsDao.updatePatient(
          PatientsCompanion(
            id: Value(pB),
            name: const Value('Hacked Name'),
            updatedAt: Value(now),
          ),
          hospitalKey: keyA,
        );
        expect(updatedCross, isFalse);
        await db.patientsDao.softDeletePatient(pB, hospitalKey: keyA);
        final pBCheck =
            await db.patientsDao.findPatientById(pB, hospitalKey: keyB);
        expect(pBCheck, isNotNull);
        expect(pBCheck!.name, 'Shared Name');
        expect(pBCheck.isDeleted, isFalse);

        // Allergies JOIN & cross-tenant guard
        final allergyBId = await db.patientsDao.insertAllergy(
          PatientAllergiesCompanion.insert(
            patientId: pB,
            allergen: 'Penicillin',
            createdAt: now,
          ),
          hospitalKey: keyB,
        );
        await expectLater(
          db.patientsDao.insertAllergy(
            PatientAllergiesCompanion.insert(
              patientId: pB,
              allergen: 'Aspirin',
              createdAt: now,
            ),
            hospitalKey: keyA,
          ),
          throwsA(isA<TenantContextException>()),
        );
        expect(
          await db.patientsDao.getAllergiesForPatient(pB, hospitalKey: keyA),
          isEmpty,
        );
        await db.patientsDao.deleteAllergy(allergyBId, hospitalKey: keyA);
        expect(
          (await db.patientsDao.getAllergiesForPatient(pB, hospitalKey: keyB))
              .single
              .allergen,
          'Penicillin',
        );
      },
    );

    test(
      'PatientSyncDao isolates outbox & sync state per hospital, skips quarantined rows, and rejects cross-hospital remote snapshots',
      () async {
        const sharedUuid = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
        final now = DateTime.utc(2026).toIso8601String();

        // Quarantined row in outbox (NULL hospital_key) must never replay
        await db.customStatement(
          "INSERT INTO patient_sync_outbox (operation_id, hospital_key, patient_uuid, operation, payload, created_at, state) "
          "VALUES ('op-q1', NULL, 'qqqqqqqq-qqqq-4qqq-8qqq-qqqqqqqqqqqq', 'CREATE', '{}', '$now', 'PENDING'), "
          "('op-q2', NULL, 'qqqqqqqq-qqqq-4qqq-8qqq-qqqqqqqqqqqq', 'CREATE', '{}', '$now', 'BLOCKED_AUTH')",
        );

        await db.patientSyncDao.enqueue(
          operationId: 'op-a-1',
          patientUuid: sharedUuid,
          operation: 'CREATE',
          payload: '{"name":"Pat A"}',
          createdAt: now,
          hospitalKey: keyA,
        );
        await db.patientSyncDao.enqueue(
          operationId: 'op-b-1',
          patientUuid: sharedUuid,
          operation: 'CREATE',
          payload: '{"name":"Pat B"}',
          createdAt: now,
          hospitalKey: keyB,
        );

        final pendingA = await db.patientSyncDao.pending(hospitalKey: keyA);
        final pendingB = await db.patientSyncDao.pending(hospitalKey: keyB);
        expect(pendingA.map((e) => e.operationId).toList(), ['op-a-1']);
        expect(pendingB.map((e) => e.operationId).toList(), ['op-b-1']);

        // Acknowledge A only; B remains pending and outbox count is unaffected
        await db.patientSyncDao.acknowledge(
          operationId: 'op-a-1',
          patientUuid: sharedUuid,
          serverPatientId: 101,
          canonicalUhid: 'HA-101',
          serverVersion: 1,
          serverStatus: 'ACTIVE',
          updatedAt: now,
          hospitalKey: keyA,
        );
        expect(await db.patientSyncDao.pending(hospitalKey: keyA), isEmpty);
        expect(
          (await db.patientSyncDao.pending(hospitalKey: keyB))
              .single
              .operationId,
          'op-b-1',
        );
        expect(
          await db.patientSyncDao.canonicalUhid(sharedUuid, hospitalKey: keyA),
          'HA-101',
        );
        expect(
          await db.patientSyncDao.canonicalUhid(sharedUuid, hospitalKey: keyB),
          isNull,
        );

        // Quarantined rows untouched even after requeueAuthorizationBlocked
        await db.patientSyncDao.requeueAuthorizationBlocked(hospitalKey: keyA);
        final q2 = await db
            .customSelect(
              "SELECT state FROM patient_sync_outbox WHERE operation_id = 'op-q2'",
            )
            .getSingle();
        expect(q2.data['state'], 'BLOCKED_AUTH');

        // Reject remote snapshot carrying another hospital's UUID
        await expectLater(
          db.patientSyncDao.applyRemoteSnapshot(
            {
              'id': 500,
              'uuid': sharedUuid,
              'uhid': 'HA-500',
              'name': 'Hospital A Snapshot',
              'version': 1,
              'hospitalUuid': uuidA,
            },
            hospitalKey: keyB,
          ),
          throwsA(isA<TenantContextException>()),
        );
      },
    );

    test(
      'SettingsDao strictly separates global settings from per-hospital settings',
      () async {
        await db.settingsDao.upsertGlobalSetting('theme_mode', 'dark');
        await db.settingsDao.upsertHospitalSetting(
          'hospital_name',
          'North Hospital',
          hospitalKey: keyA,
        );
        await db.settingsDao.upsertHospitalSetting(
          'hospital_name',
          'South Cloud Hospital',
          hospitalKey: keyB,
        );
        await db.settingsDao.upsertHospitalSetting(
          'opd_fee',
          '400',
          hospitalKey: keyA,
        );

        expect(
          (await db.settingsDao.getGlobalSetting('theme_mode'))?.value,
          'dark',
        );
        expect(
          (await db.settingsDao
                  .getHospitalSetting('hospital_name', hospitalKey: keyA))
              ?.value,
          'North Hospital',
        );
        expect(
          (await db.settingsDao
                  .getHospitalSetting('hospital_name', hospitalKey: keyB))
              ?.value,
          'South Cloud Hospital',
        );
        expect(
          await db.settingsDao.getHospitalSetting('opd_fee', hospitalKey: keyB),
          isNull,
        );

        // Enforce strict separation guards
        expect(
          () => db.settingsDao.getGlobalSetting('hospital_name'),
          throwsA(isA<ArgumentError>()),
        );
        expect(
          () => db.settingsDao
              .upsertHospitalSetting('theme_mode', 'light', hospitalKey: keyA),
          throwsA(isA<ArgumentError>()),
        );

        final allA =
            await db.settingsDao.getAllHospitalSettings(hospitalKey: keyA);
        expect(allA.any((s) => s.key == 'theme_mode'), isFalse);
      },
    );

    test(
      'HmsDao isolates all operational modules, aggregates, sync outbox, and clearAllData across two hospitals while blocking cross-hospital writes',
      () async {
        final today = DateTime.now().toIso8601String().substring(0, 10);

        // Quarantined sync_outbox row must never replay
        await db.customStatement(
          "INSERT INTO sync_outbox (operation_id, hospital_key, resource_type, method, path, payload_json, status, created_at) "
          "VALUES ('sync-q', NULL, 'invoice', 'POST', '/api/billing/invoices', '{}', 'pending', '2026-01-01T00:00:00Z')",
        );

        // Staff
        await db.hmsDao.insertStaff(
          const StaffModel(
            id: 0,
            uuid: 's-a',
            name: 'Dr. Alpha',
            role: 'Doctor',
            regNo: 'REG-1',
            department: 'Cardiology',
            phone: '9000000001',
            email: 'alpha@a.local',
            feePaise: 50000,
            status: 'Active',
          ),
          hospitalKey: keyA,
        );
        await db.hmsDao.insertStaff(
          const StaffModel(
            id: 0,
            uuid: 's-b',
            name: 'Dr. Beta',
            role: 'Doctor',
            regNo: 'REG-1',
            department: 'Neurology',
            phone: '9000000002',
            email: 'beta@b.local',
            feePaise: 70000,
            status: 'Active',
          ),
          hospitalKey: keyB,
        );
        final staffA = await db.hmsDao.getAllStaff(hospitalKey: keyA);
        final staffB = await db.hmsDao.getAllStaff(hospitalKey: keyB);
        expect(staffA.map((s) => s.name).toList(), ['Dr. Alpha']);
        expect(staffB.map((s) => s.name).toList(), ['Dr. Beta']);
        expect(
          await db.hmsDao.getStaffById(staffB.single.id, hospitalKey: keyA),
          isNull,
        );
        await db.hmsDao
            .deleteStaff(staffB.single.id, 'Dr. Beta', hospitalKey: keyA);
        expect(await db.hmsDao.getAllStaff(hospitalKey: keyB), hasLength(1));

        // Beds (identical 'ICU-01' in both A and B)
        final bedAId = await db.hmsDao.insertBed(
          const BedModel(
            id: 0,
            bedNo: 'ICU-01',
            ward: 'ICU',
            type: 'ICU',
            tariffPaise: 500000,
            status: 'Available',
          ),
          hospitalKey: keyA,
        );
        final bedBId = await db.hmsDao.insertBed(
          const BedModel(
            id: 0,
            bedNo: 'ICU-01',
            ward: 'ICU-South',
            type: 'ICU',
            tariffPaise: 700000,
            status: 'Available',
          ),
          hospitalKey: keyB,
        );
        expect(bedAId, isNot(equals(bedBId)));
        // Cross-hospital deleteBed & updateBedStatus fail silently for keyA
        await db.hmsDao.deleteBed(bedBId, 'ICU-01', hospitalKey: keyA);
        await db.hmsDao.updateBedStatus('ICU-01', 'Occupied',
            patientName: 'Wrong', hospitalKey: keyA);
        final bedsBAfterCross = await db.hmsDao.getAllBeds(hospitalKey: keyB);
        expect(bedsBAfterCross.single.status, 'Available');
        expect(bedsBAfterCross.single.ward, 'ICU-South');

        // Appointments + OPD (identical UHID, doctor, slot in A and B)
        final aptTemplate = AppointmentModel(
          id: 0,
          tokenNo: 'T1',
          patientName: 'Patient X',
          uhid: 'UHID-100',
          doctorName: 'Dr. Common',
          department: 'General',
          date: today,
          timeSlot: '10:00 AM',
          status: 'Scheduled',
          visitType: 'New',
          notes: '',
        );
        await db.hmsDao.insertAppointment(aptTemplate, hospitalKey: keyA);
        await db.hmsDao.insertAppointment(aptTemplate, hospitalKey: keyB);
        var aptA =
            (await db.hmsDao.getAllAppointments(hospitalKey: keyA)).single;
        final aptB =
            (await db.hmsDao.getAllAppointments(hospitalKey: keyB)).single;

        await expectLater(
          db.hmsDao.startOpdForAppointment(aptB, hospitalKey: keyA),
          throwsA(isA<TenantContextException>()),
        );

        // OPD can start only after the appointment is checked in.
        await db.hmsDao.updateAppointmentStatus(
          aptA.id,
          'Confirmed',
          hospitalKey: keyA,
          enqueueSync: false,
        );
        await db.hmsDao.updateAppointmentStatus(
          aptA.id,
          'Checked In',
          hospitalKey: keyA,
          enqueueSync: false,
        );
        // Reload so startOpdForAppointment receives the current status.
        aptA = (await db.hmsDao.getAllAppointments(hospitalKey: keyA)).single;

        await db.hmsDao.startOpdForAppointment(aptA, hospitalKey: keyA);
        expect(
            await db.hmsDao.getAllOpdVisits(hospitalKey: keyA), hasLength(1));
        expect(await db.hmsDao.getAllOpdVisits(hospitalKey: keyB), isEmpty);

        // IPD Admissions (Hospital A has occupied bed 'ICU-01', Hospital B stays Available)
        await db.hmsDao.insertIpdAdmission(
          const IpdAdmissionModel(
            id: 0,
            patientName: 'Inpatient B',
            uhid: 'UHID-B1',
            ward: 'ICU-South',
            bedNo: 'ICU-01',
            doctorName: 'Dr. Beta',
            admitDate: '01/01/2026',
            days: 1,
            diagnosis: 'Observation',
            status: 'Admitted',
            depositPaise: 0,
            notes: [],
            medications: [],
          ),
          hospitalKey: keyB,
        );
        final admB =
            (await db.hmsDao.getAllIpdAdmissions(hospitalKey: keyB)).single;
        await db.hmsDao
            .quickDischargePatient(admB.id, 'ICU-01', hospitalKey: keyA);
        expect(
          (await db.hmsDao.getIpdAdmissionById(admB.id, hospitalKey: keyB))
              ?.status,
          'Admitted',
        );

        // Lab Orders (identical orderNo 'LAB-001' in A and B)
        await db.hmsDao.insertLabOrder(
          const LabOrderModel(
            id: 0,
            orderNo: 'LAB-001',
            patientName: 'Pat A',
            uhid: 'U1',
            testName: 'CBC',
            doctorName: 'Dr. A',
            sampleType: 'Blood',
            priority: 'Routine',
            status: 'Pending',
            orderedAt: '2026-01-01',
            parameters: [],
          ),
          hospitalKey: keyA,
        );
        await db.hmsDao.insertLabOrder(
          const LabOrderModel(
            id: 0,
            orderNo: 'LAB-001',
            patientName: 'Pat B',
            uhid: 'U1',
            testName: 'LFT',
            doctorName: 'Dr. B',
            sampleType: 'Serum',
            priority: 'STAT',
            status: 'Completed',
            orderedAt: '2026-01-01',
            parameters: [],
          ),
          hospitalKey: keyB,
        );
        expect(
          (await db.hmsDao.getLabOrderById('LAB-001', hospitalKey: keyA))
              ?.testName,
          'CBC',
        );
        expect(
          (await db.hmsDao.getLabOrderById('LAB-001', hospitalKey: keyB))
              ?.testName,
          'LFT',
        );
        await db.hmsDao.deleteLabOrder('LAB-001', 'LFT', hospitalKey: keyA);
        expect(
          await db.hmsDao.getLabOrderById('LAB-001', hospitalKey: keyB),
          isNotNull,
        );

        // Pharmacy: medicine + batch + supplier + GRN isolation
        final medAId = await db.hmsDao.insertMedicine(
          const MedicineModel(
            id: 0,
            name: 'Amoxicillin',
            genericName: 'Amoxicillin',
            category: 'Antibiotic',
            stockQty: 5,
            reorderLevel: 10,
            unit: 'Capsule',
            supplier: 'Supplier A',
          ),
          batchNo: 'B-01',
          expiryDate: '2028-01-01',
          hospitalKey: keyA,
        );
        final medBId = await db.hmsDao.insertMedicine(
          const MedicineModel(
            id: 0,
            name: 'Amoxicillin',
            genericName: 'Amoxicillin',
            category: 'Antibiotic',
            stockQty: 50,
            reorderLevel: 5,
            unit: 'Capsule',
            supplier: 'Supplier B',
          ),
          batchNo: 'B-01',
          expiryDate: '2028-01-01',
          hospitalKey: keyB,
        );
        await expectLater(
          db.hmsDao.insertBatch(
            const MedicineBatchModel(
              id: 0,
              medicineId: 99999,
              medicineName: 'Amoxicillin',
              batchNo: 'X-99',
              expiryDate: '2028-05-01',
              stockQty: 10,
              mrpPaise: 500,
              costPaise: 300,
            ),
            hospitalKey: keyA,
          ),
          throwsA(isA<TenantContextException>()),
        );
        await expectLater(
          db.hmsDao.insertBatch(
            MedicineBatchModel(
              id: 0,
              medicineId: medBId,
              medicineName: 'Amoxicillin',
              batchNo: 'X-99',
              expiryDate: '2028-05-01',
              stockQty: 10,
              mrpPaise: 500,
              costPaise: 300,
            ),
            hospitalKey: keyA,
          ),
          throwsA(isA<TenantContextException>()),
        );
        await db.hmsDao
            .dispenseMedicine(medBId, 20, 'Pat A', hospitalKey: keyA);
        expect(
          (await db.hmsDao.getAllMedicines(hospitalKey: keyB)).single.stockQty,
          50,
        );
        expect(
          (await db.hmsDao.getLowStockMedicines(hospitalKey: keyA)).single.id,
          medAId,
        );
        expect(
            await db.hmsDao.getLowStockMedicines(hospitalKey: keyB), isEmpty);

        // Billing Invoices (identical 'INV-001' across A and B; different totals)
        final invAOnly = InvoiceModel(
          id: 0,
          invoiceNo: 'INV-001',
          patientName: 'Pat A',
          uhid: 'U1',
          billType: 'OPD',
          subtotalPaise: 10000,
          taxPaise: 0,
          totalPaise: 10000,
          paidPaise: 10000,
          duePaise: 0,
          paymentMode: 'Cash',
          status: 'Paid',
          dateTime: today,
          items: const [],
        );
        await db.hmsDao.insertInvoice(invAOnly, hospitalKey: keyA);
        await db.hmsDao.insertInvoice(
          InvoiceModel(
            id: 0,
            invoiceNo: 'INV-001',
            patientName: 'Pat B',
            uhid: 'U1',
            billType: 'Pharmacy',
            subtotalPaise: 90000,
            taxPaise: 0,
            totalPaise: 90000,
            paidPaise: 90000,
            duePaise: 0,
            paymentMode: 'Card',
            status: 'Paid',
            dateTime: today,
            items: const [],
          ),
          hospitalKey: keyB,
        );
        await db.hmsDao.insertInvoice(
          InvoiceModel(
            id: 0,
            invoiceNo: 'INV-B-ONLY',
            patientName: 'Pat B Only',
            uhid: 'U2',
            billType: 'Lab',
            subtotalPaise: 5000,
            taxPaise: 0,
            totalPaise: 5000,
            paidPaise: 5000,
            duePaise: 0,
            paymentMode: 'Cash',
            status: 'Paid',
            dateTime: today,
            items: const [],
          ),
          hospitalKey: keyB,
        );
        final invBOnly =
            (await db.hmsDao.getInvoiceById('INV-B-ONLY', hospitalKey: keyB))!;
        await db.hmsDao
            .deleteInvoice(invBOnly.id, 'INV-B-ONLY', hospitalKey: keyA);
        expect(
          await db.hmsDao.getInvoiceById('INV-B-ONLY', hospitalKey: keyB),
          isNotNull,
        );

        // Dashboard & Reports aggregates strictly isolated
        final statsA = await db.hmsDao
            .getDashboardStats(targetDate: today, hospitalKey: keyA);
        final statsB = await db.hmsDao
            .getDashboardStats(targetDate: today, hospitalKey: keyB);
        expect(statsA['todayRevenuePaise'], 10000);
        expect(statsB['todayRevenuePaise'], 95000);
        expect(statsA['todayOpdVisits'], 1);
        expect(statsB['todayOpdVisits'], 0);
        expect(statsA['currentAdmissions'], 0);
        expect(statsB['currentAdmissions'], 1);
        expect(statsA['lowStockMedicines'], 1);
        expect(statsB['lowStockMedicines'], 0);
        expect(statsA['pendingLabOrders'], 0); // LAB-001 in A was deleted above

        final reportsA = await db.hmsDao.getReportsData(hospitalKey: keyA);
        final reportsB = await db.hmsDao.getReportsData(hospitalKey: keyB);
        expect(reportsA['totalRevenuePaise'], 10000);
        expect(reportsB['totalRevenuePaise'], 95000);
        expect(reportsA['totalAdmissions'], 0);
        expect(reportsB['totalAdmissions'], 1);

        // Sync outbox strictly isolated & quarantined row stays un-returned
        final outboxA =
            await db.hmsDao.getPendingSyncOperations(hospitalKey: keyA);
        final outboxB =
            await db.hmsDao.getPendingSyncOperations(hospitalKey: keyB);
        expect(outboxA.any((o) => o['operation_id'] == 'sync-q'), isFalse);
        expect(outboxB.any((o) => o['operation_id'] == 'sync-q'), isFalse);
        expect(
          outboxA.any(
              (o) => (o['path'] as String).contains('/api/billing/invoices')),
          isTrue,
        );

        // clearAllData on A leaves Hospital B and quarantined rows intact
        await db.hmsDao.clearAllData(hospitalKey: keyA);
        expect(await db.hmsDao.getAllAppointments(hospitalKey: keyA), isEmpty);
        expect(await db.hmsDao.getAllInvoices(hospitalKey: keyA), isEmpty);
        expect(await db.hmsDao.getAllAppointments(hospitalKey: keyB),
            hasLength(1));
        expect(await db.hmsDao.getAllInvoices(hospitalKey: keyB), hasLength(2));
        expect(await db.hmsDao.getAllIpdAdmissions(hospitalKey: keyB),
            hasLength(1));
        final qRow = await db
            .customSelect(
              "SELECT operation_id FROM sync_outbox WHERE operation_id = 'sync-q'",
            )
            .getSingleOrNull();
        expect(qRow, isNotNull);
      },
    );

    test(
      'AppDatabase user helpers isolate per-hospital user listing/deletion while preserving login authentication',
      () async {
        // Provision Hospital 2
        final hosp2Id = await db.hmsDao.insertHospital(
          const HospitalModel(
            uuid: uuidB,
            name: 'South Branch',
            code: 'SB',
            type: 'Clinic',
          ),
        );

        final hashA = hashPassword('PassA@123', 'saltA');
        final hashB = hashPassword('PassB@123', 'saltB');
        await db.createRegularUser(
          username: 'shared_doc',
          passwordHash: hashA,
          fullName: 'Doc Hospital 1',
          role: 'Doctor',
          email: 'd1@a.local',
          hospitalId: 1,
          hospitalName: 'CareSync Central Hospital',
        );
        await db.createRegularUser(
          username: 'shared_doc',
          passwordHash: hashB,
          fullName: 'Doc Hospital 2',
          role: 'Doctor',
          email: 'd2@b.local',
          hospitalId: hosp2Id,
          hospitalName: 'South Branch',
        );

        final usersH1 = await db.getAllUsers(hospitalId: 1);
        final usersH2 = await db.getAllUsers(hospitalId: hosp2Id);

        expect(
          usersH1.where((u) => u.username == 'shared_doc').single.fullName,
          'Doc Hospital 1',
        );
        expect(
          usersH2.where((u) => u.username == 'shared_doc').single.fullName,
          'Doc Hospital 2',
        );
        // Hospital 2 must not see Hospital 1 demo accounts
        expect(usersH2.any((u) => u.username == 'reception'), isFalse);

        // Deleting shared_doc without hospitalId must reject ambiguity
        await expectLater(
          db.deleteCustomUser('shared_doc'),
          throwsA(isA<TenantContextException>()),
        );

        // Deleting in Hospital 1 leaves Hospital 2 user intact and able to log in
        await db.deleteCustomUser('shared_doc', hospitalId: 1);
        final usersH1After = await db.getAllUsers(hospitalId: 1);
        expect(usersH1After.any((u) => u.username == 'shared_doc'), isFalse);

        final sessionNotifier =
            SessionNotifier(db, BackendApiClient(baseUrl: ''));
        final loginError = await sessionNotifier.login(
          'shared_doc',
          'PassB@123',
          selectedHospitalId: hosp2Id,
          selectedHospitalName: 'South Branch',
        );
        expect(loginError, isNull);
        expect(sessionNotifier.state.isAuthenticated, isTrue);
        expect(sessionNotifier.state.user?.hospitalId, hosp2Id);
      },
    );
  });
}
