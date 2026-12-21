import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/models/hospital_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:hospital_management/data/repositories/patient_repository_impl.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:http/http.dart' as http;

/// Real end-to-end offline -> restart -> online PostgreSQL verification.
///
/// Activated explicitly via environment variables so normal unit tests stay
/// isolated and fast:
///   CARESYNC_LIVE_PHASE=offline  (Spring Boot completely STOPPED)
///   CARESYNC_LIVE_PHASE=online   (Spring Boot running on postgres profile)
///   CARESYNC_LIVE_DB_PATH=<path to persistent .sqlite file>
///   CARESYNC_LIVE_CODE=<unique hospital code, e.g. CSE2E123456>
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  final phase = Platform.environment['CARESYNC_LIVE_PHASE'] ?? '';
  final dbPath = Platform.environment['CARESYNC_LIVE_DB_PATH'] ?? '';
  final code = Platform.environment['CARESYNC_LIVE_CODE'] ?? '';

  test(
    'PHASE 1 (TRUE OFFLINE): hospital setup, login, patient, ward/room/bed, restart persistence',
    skip: phase != 'offline',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final dbFile = File(dbPath);
      if (dbFile.existsSync()) dbFile.deleteSync();

      // Ensure Spring Boot is truly unreachable before running offline ops.
      final probeApi = BackendApiClient(baseUrl: 'http://127.0.0.1:12223');
      final swProbe = Stopwatch()..start();
      final reachable = await probeApi.isBackendReachable(
        timeout: const Duration(seconds: 2),
        forceProbe: true,
      );
      swProbe.stop();
      expect(reachable, isFalse,
          reason: 'Spring Boot must be STOPPED for true offline test.');
      stdout.writeln('OFFLINE_PROBE_MS=${swProbe.elapsedMilliseconds}');

      // Open persistent file-backed SQLite DB.
      var db = AppDatabase.forTesting(NativeDatabase(dbFile));
      await db.hmsDao.initTablesAndSeed();

      // 1. Offline hospital registration + 7 role accounts (PBKDF2-SHA256).
      final swCreate = Stopwatch()..start();
      final localHospId = await db.hmsDao.createHospitalWithDefaultStaff(
        hospital: HospitalModel(
          uuid: 'offline-hosp-$code',
          name: 'CareSync Offline E2E $code',
          code: code,
          type: 'Multispeciality Hospital',
          address: '100 Offline Road',
          phone: '9876543210',
          email: 'e2e-$code@caresync.local'.toLowerCase(),
          taxId: 'TAX-$code',
          status: 'PENDING_SYNC',
        ),
        superAdminUsername: '${code.toLowerCase()}_sa',
        superAdminFullName: 'E2E Super Admin',
        superAdminEmail: 'e2e-$code@caresync.local'.toLowerCase(),
        superAdminPassword: 'SuperAdmin@1234',
        adminUsername: '${code.toLowerCase()}_adm',
        adminPassword: 'Admin@123456',
        doctorUsername: '${code.toLowerCase()}_doc',
        doctorPassword: 'Doctor@12345',
        nurseUsername: '${code.toLowerCase()}_nur',
        nursePassword: 'Nurse@123456',
        staffUsername: '${code.toLowerCase()}_stf',
        staffPassword: 'Staff@123456',
      );
      swCreate.stop();
      stdout.writeln('OFFLINE_HOSP_CREATE_MS=${swCreate.elapsedMilliseconds}');
      expect(localHospId, greaterThan(0));

      final localKey = 'local_id:$localHospId';

      // 2. Real offline login verification using PBKDF2 hash.
      final session = SessionNotifier(db, probeApi);
      final loginErr = await session.loginWithHospitalId(
        username: '${code.toLowerCase()}_sa',
        password: 'SuperAdmin@1234',
        loginType: 'SUPER_ADMIN',
        offlineHospitalId: localHospId,
        offlineHospitalName: 'CareSync Offline E2E $code',
      );
      expect(loginErr, isNull, reason: 'Offline hospital login must succeed.');

      // 3. Offline Patient registration.
      final patientRepo = PatientRepositoryImpl(db, hospitalKey: localKey);
      final patient = await patientRepo.create(
        Patient(
          id: 0,
          uuid: '',
          uhid: '',
          name: 'Offline E2E Patient',
          gender: 'Male',
          phone: '9999888877',
          createdAt: DateTime.now(),
        ),
      );
      expect(patient.id, greaterThan(0));
      expect(patient.uuid, isNotEmpty);

      // 4. Offline Ward -> Room -> Bed operations.
      final ward = await db.hmsDao.insertWard(
        name: 'Offline General Ward',
        wardCode: 'OFF-GW',
        description: 'Created while Spring Boot stopped',
        hospitalKey: localKey,
        enqueueSync: true,
      );
      final room = await db.hmsDao.insertRoom(
        wardId: ward.id,
        roomNumber: 'OFF-101',
        roomType: 'General',
        floor: '1',
        hospitalKey: localKey,
        enqueueSync: true,
      );
      final bedId = await db.hmsDao.insertBed(
        BedModel(
          id: 0,
          bedNo: 'OFF-B1',
          ward: ward.name,
          wardId: ward.id,
          roomId: room.id,
          roomNo: room.roomNumber,
          type: 'General',
          tariffPaise: 90000,
          status: 'Available',
        ),
        hospitalKey: localKey,
        enqueueSync: true,
      );
      expect(bedId, greaterThan(0));

      final pendingBeforeClose =
          await db.hmsDao.getPendingSyncCount(hospitalKey: localKey);
      final patientPendingBeforeClose =
          await db.patientSyncDao.countPendingOutbox(hospitalKey: localKey);
      expect(pendingBeforeClose, 3); // ward, room, bed
      expect(patientPendingBeforeClose, 1);

      // 5. Simulate full app restart by closing & reopening the SQLite file.
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(dbFile));
      await db.hmsDao.initTablesAndSeed();

      final hospAfter = await db.hmsDao.getHospitalById(localHospId);
      expect(hospAfter?.status, 'PENDING_SYNC');
      expect((await db.hmsDao.getAllWards(hospitalKey: localKey)).length, 1);
      expect(
          (await db.hmsDao.getAllRooms(wardId: ward.id, hospitalKey: localKey))
              .length,
          1);
      expect((await db.hmsDao.getAllBeds(hospitalKey: localKey)).length, 1);
      expect(
          (await db.patientsDao.getAllPatients(hospitalKey: localKey)).length,
          1);
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: localKey), 3);
      expect(
          await db.patientSyncDao.countPendingOutbox(hospitalKey: localKey), 1);

      await db.close();
      stdout.writeln('OFFLINE_PHASE_OK localHospitalId=$localHospId');
    },
  );

  test(
    'PHASE 2 (ONLINE PROVISION + RBAC + SYNC): reconcile Hospital ID, verify role reads, replay offline outbox to Postgres',
    skip: phase != 'online',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final dbFile = File(dbPath);
      expect(dbFile.existsSync(), isTrue);

      final db = AppDatabase.forTesting(NativeDatabase(dbFile));
      await db.hmsDao.initTablesAndSeed();

      final hospitals = await db.hmsDao.getAllHospitals();
      final offlineHosp = hospitals.firstWhere((h) => h.code == code);
      final localHospId = offlineHosp.id;

      final api = BackendApiClient(baseUrl: 'http://127.0.0.1:12223');
      expect(await api.isBackendReachable(forceProbe: true), isTrue);

      // 1. Provision offline hospital online -> obtain canonical 12-digit ID + setup token.
      final reg = await api.registerHospitalOnly(
        name: offlineHosp.name,
        code: offlineHosp.code,
        type: offlineHosp.type,
        address: offlineHosp.address,
        phone: offlineHosp.phone,
        email: offlineHosp.email,
        taxId: offlineHosp.taxId,
        timeZone: 'Asia/Kolkata',
      );
      final canonicalHospitalId = reg['hospitalId'].toString();
      final setupToken = reg['setupToken'].toString();
      expect(RegExp(r'^\d{12}$').hasMatch(canonicalHospitalId), isTrue);
      expect(setupToken, isNotEmpty);

      final saUser = '${code.toLowerCase()}_sa';
      final admUser = '${code.toLowerCase()}_adm';
      final docUser = '${code.toLowerCase()}_doc';
      final nurUser = '${code.toLowerCase()}_nur';
      final stfUser = '${code.toLowerCase()}_stf';

      await api.createInitialSuperAdmin(
        hospitalId: canonicalHospitalId,
        setupToken: setupToken,
        adminUsername: saUser,
        adminPassword: 'SuperAdmin@1234',
        adminFullName: 'E2E Super Admin',
        roleAccounts: [
          {
            'role': 'HOSPITAL_ADMIN',
            'username': admUser,
            'password': 'Admin@123456'
          },
          {'role': 'DOCTOR', 'username': docUser, 'password': 'Doctor@12345'},
          {'role': 'NURSE', 'username': nurUser, 'password': 'Nurse@123456'},
          {'role': 'STAFF', 'username': stfUser, 'password': 'Staff@123456'},
        ],
      );

      // Login as Hospital Super Admin to fetch canonical hospitalUuid.
      final loggedInUser = await api.hospitalIdLogin(
        hospitalId: canonicalHospitalId,
        username: saUser,
        password: 'SuperAdmin@1234',
        loginType: 'USER',
      );
      final hospitalInfo = await api.currentHospital();
      final canonicalUuid =
          (hospitalInfo['hospitalUuid'] ?? loggedInUser['hospitalUuid'])
              .toString();
      expect(canonicalUuid, isNotEmpty);

      // 2. Reconcile local hospital & ALL offline records from local_id:<id> -> uuid:<canonicalUuid>.
      await db.hmsDao.reconcileHospitalProvisioning(
        localHospitalId: localHospId,
        canonicalHospitalId: canonicalHospitalId,
        canonicalHospitalUuid: canonicalUuid,
      );
      final canonicalKey = 'uuid:${canonicalUuid.toLowerCase()}';
      expect(
          (await db.hmsDao.getHospitalById(localHospId))?.status, 'APPROVED');
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: canonicalKey), 3);
      expect(
          await db.patientSyncDao.countPendingOutbox(hospitalKey: canonicalKey),
          1);

      // 3. Sync offline patient first (mirrors PatientSyncCoordinator order).
      final pendingPatients =
          await db.patientSyncDao.pending(hospitalKey: canonicalKey);
      expect(pendingPatients.length, 1);
      final pEntry = pendingPatients.single;
      final pResp = await api.post(
        '/api/v1/patients',
        body: jsonDecode(pEntry.payload),
        idempotencyKey: pEntry.operationId,
      ) as Map<String, dynamic>;
      await db.patientSyncDao.acknowledge(
        operationId: pEntry.operationId,
        patientUuid: pEntry.patientUuid,
        serverPatientId: (pResp['id'] as num).toInt(),
        canonicalUhid: pResp['uhid'].toString(),
        serverVersion: (pResp['version'] as num?)?.toInt() ?? 0,
        serverStatus: pResp['status']?.toString() ?? 'ACTIVE',
        updatedAt: DateTime.now().toIso8601String(),
        hospitalKey: canonicalKey,
      );
      expect(
          await db.patientSyncDao.countPendingOutbox(hospitalKey: canonicalKey),
          0);

      // 4. Sync offline Ward -> Room -> Bed to LIVE PostgreSQL.
      final sync = HmsSyncService(
        db,
        api,
        isAuthenticated: true,
        isHospitalScoped: true,
        hospitalKey: canonicalKey,
        activeHospitalKeyResolver: () => canonicalKey,
      );
      final syncErrors = await sync.syncPending();
      expect(syncErrors, isEmpty, reason: 'Errors: $syncErrors');
      expect(await db.hmsDao.getPendingSyncCount(hospitalKey: canonicalKey), 0);
      expect(await db.hmsDao.getFailedSyncCount(hospitalKey: canonicalKey), 0);

      // Verify server IDs reconciled locally.
      final syncedWards =
          await db.hmsDao.getAllWards(hospitalKey: canonicalKey);
      final syncedRooms =
          await db.hmsDao.getAllRooms(hospitalKey: canonicalKey);
      final syncedBeds = await db.hmsDao.getAllBeds(hospitalKey: canonicalKey);
      expect(syncedWards.single.serverId, greaterThan(0));
      expect(syncedRooms.single.serverId, greaterThan(0));
      expect(syncedRooms.single.serverWardId, syncedWards.single.serverId);
      expect(syncedBeds.single.serverId, greaterThan(0));

      // Re-run syncPending() to prove idempotency (no duplicates).
      final replayErrors = await sync.syncPending();
      expect(replayErrors, isEmpty);

      // 5. Verify live online role-based Ward/Room/Bed visibility against PostgreSQL.
      Future<void> checkRole(String username, String password,
          {required bool canRead, required bool canWrite}) async {
        final roleApi = BackendApiClient(
            baseUrl: 'http://127.0.0.1:12223', client: http.Client());
        await roleApi.hospitalIdLogin(
          hospitalId: canonicalHospitalId,
          username: username,
          password: password,
          loginType: 'USER',
        );
        if (canRead) {
          final wards = await roleApi.get('/api/v1/facilities/wards') as List;
          final rooms = await roleApi.get('/api/v1/facilities/rooms') as List;
          final beds = await roleApi.get('/api/v1/facilities/beds') as List;
          expect(wards.length, 1);
          expect(rooms.length, 1);
          expect(beds.length, 1);
        } else {
          await expectLater(
            () => roleApi.get('/api/v1/facilities/wards'),
            throwsA(isA<BackendApiException>()
                .having((e) => e.statusCode, 'statusCode', 403)),
          );
        }
        if (!canWrite) {
          await expectLater(
            () => roleApi.post('/api/v1/facilities/wards', body: {
              'name': 'Unauthorized Ward',
              'wardCode': 'UNAUTH-01',
              'description': '',
            }),
            throwsA(isA<BackendApiException>()
                .having((e) => e.statusCode, 'statusCode', 403)),
          );
        }
      }

      await checkRole(admUser, 'Admin@123456', canRead: true, canWrite: true);
      await checkRole(docUser, 'Doctor@12345', canRead: true, canWrite: false);
      await checkRole(nurUser, 'Nurse@123456', canRead: true, canWrite: false);
      // Generic STAFF role is intentionally excluded from operational /api/v1/** endpoints.
      await checkRole(stfUser, 'Staff@123456', canRead: false, canWrite: false);

      await db.close();
      stdout.writeln(
        'ONLINE_PHASE_OK canonicalHospitalId=$canonicalHospitalId canonicalUuid=$canonicalUuid '
        'wardServerId=${syncedWards.single.serverId} roomServerId=${syncedRooms.single.serverId} bedServerId=${syncedBeds.single.serverId}',
      );
    },
  );
}
