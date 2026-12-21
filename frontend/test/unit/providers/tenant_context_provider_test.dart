import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/models/hospital_models.dart';

void main() {
  group('resolveActiveTenantContext', () {
    const hospitalAUuid = '11111111-1111-4111-8111-111111111111';
    const hospitalBUuid = '22222222-2222-4222-8222-222222222222';

    const localHospitalA = HospitalModel(
      id: 1,
      uuid: '00000000-0000-0000-0000-000000000001',
      name: 'CareSync Central Hospital',
      code: 'CS-CENTRAL',
      type: 'Multispeciality Hospital',
    );
    const localHospitalB = HospitalModel(
      id: 2,
      uuid: 'hosp-2',
      name: 'Apollo East Branch',
      code: 'AP-EAST',
      type: 'Clinic',
    );

    test('returns null when unauthenticated or online session is restoring', () {
      expect(
        resolveActiveTenantContext(
          onlineSession: OnlineHospitalSessionState.signedOut,
          localSession: SessionState.initial,
          activeLocalHospital: localHospitalA,
        ),
        isNull,
      );

      expect(
        resolveActiveTenantContext(
          onlineSession: const OnlineHospitalSessionState(isRestoring: true),
          localSession: const SessionState(
            isAuthenticated: true,
            user: SessionUser(
              id: 1,
              uuid: 'u1',
              username: 'admin',
              fullName: 'Admin',
              role: 'Admin',
              email: 'a@test.local',
              hospitalId: 1,
            ),
          ),
          activeLocalHospital: localHospitalA,
        ),
        isNull,
      );
    });

    test('resolves online authenticated session using lowercase uuid key', () {
      final ctx = resolveActiveTenantContext(
        onlineSession: OnlineHospitalSessionState(
          isRestoring: false,
          user: OnlineHospitalUser(
            id: 10,
            username: 'doc_a',
            fullName: 'Dr. A',
            role: 'DOCTOR',
            hospitalId: '1001',
            hospitalUuid: hospitalAUuid.toUpperCase(),
          ),
          hospital: OnlineHospitalProfile(
            hospitalId: '1001',
            hospitalUuid: hospitalAUuid.toUpperCase(),
            name: 'City Care',
            code: 'CITY',
            type: 'General',
          ),
        ),
        localSession: SessionState.initial,
      );

      expect(ctx, isNotNull);
      expect(ctx!.hospitalKey, 'uuid:$hospitalAUuid');
      expect(ctx.hospitalUuid, hospitalAUuid);
      expect(ctx.onlineHospitalId, '1001');
      expect(ctx.hospitalName, 'City Care');
      expect(ctx.isOnline, isTrue);
    });

    test(
      'non-super local user always uses own assigned hospitalId even if activeHospitalProvider holds another hospital',
      () {
        final ctx = resolveActiveTenantContext(
          onlineSession: OnlineHospitalSessionState.signedOut,
          localSession: const SessionState(
            isAuthenticated: true,
            user: SessionUser(
              id: 22,
              uuid: 'u22',
              username: 'doc_b',
              fullName: 'Doctor B',
              role: 'Doctor',
              email: 'docb@b.local',
              hospitalId: 2,
              hospitalName: 'Apollo East Branch',
            ),
          ),
          activeLocalHospital: localHospitalA,
        );

        expect(ctx, isNotNull);
        expect(ctx!.hospitalKey, 'local_id:2');
        expect(ctx.localHospitalId, 2);
        expect(ctx.isOnline, isFalse);
      },
    );

    test('local Super Admin respects activeHospitalProvider switch target', () {
      final ctx = resolveActiveTenantContext(
        onlineSession: OnlineHospitalSessionState.signedOut,
        localSession: const SessionState(
          isAuthenticated: true,
          user: SessionUser(
            id: 0,
            uuid: 'sa-1',
            username: 'superadmin',
            fullName: 'Super Administrator',
            role: 'Super Admin',
            email: 'sa@caresync.health',
            hospitalId: 1,
          ),
        ),
        activeLocalHospital: localHospitalB,
      );

      expect(ctx, isNotNull);
      expect(ctx!.hospitalKey, 'local_id:2');
      expect(ctx.localHospitalId, 2);
      expect(ctx.hospitalName, 'Apollo East Branch');
    });

    test('remote SessionUser resolves uuid or online_id scope', () {
      final uuidCtx = resolveActiveTenantContext(
        onlineSession: OnlineHospitalSessionState.signedOut,
        localSession: const SessionState(
          isAuthenticated: true,
          user: SessionUser(
            id: 7,
            uuid: 'backend-7',
            username: 'remote_admin',
            fullName: 'Remote Admin',
            role: 'Admin',
            email: '',
            hospitalId: 42,
            hospitalUuid: hospitalBUuid,
            hospitalName: 'Metro Hospital',
            isRemote: true,
          ),
        ),
      );
      expect(uuidCtx?.hospitalKey, 'uuid:$hospitalBUuid');
      expect(uuidCtx?.isOnline, isTrue);

      final numericCtx = resolveActiveTenantContext(
        onlineSession: OnlineHospitalSessionState.signedOut,
        localSession: const SessionState(
          isAuthenticated: true,
          user: SessionUser(
            id: 8,
            uuid: 'backend-8',
            username: 'remote_admin2',
            fullName: 'Remote Admin 2',
            role: 'Admin',
            email: '',
            hospitalId: 99,
            isRemote: true,
          ),
        ),
      );
      expect(numericCtx?.hospitalKey, 'online_id:99');
    });

    test('snapshotMatchesHospitalKey rejects cross-hospital payloads', () {
      expect(
        TenantHospitalContext.snapshotMatchesHospitalKey(
          {'uuid': 'p1', 'hospitalUuid': hospitalAUuid},
          'uuid:$hospitalAUuid',
        ),
        isTrue,
      );
      expect(
        TenantHospitalContext.snapshotMatchesHospitalKey(
          {'uuid': 'p1', 'hospitalUuid': hospitalBUuid},
          'uuid:$hospitalAUuid',
        ),
        isFalse,
      );
      expect(
        TenantHospitalContext.snapshotMatchesHospitalKey(
          {'uuid': 'p1', 'hospitalId': 55},
          'local_id:1',
        ),
        isFalse,
      );
      expect(
        TenantHospitalContext.snapshotMatchesHospitalKey(
          {'uuid': 'p1', 'name': 'No explicit tenant field'},
          'uuid:$hospitalAUuid',
        ),
        isTrue,
      );
      expect(
        TenantHospitalContext.snapshotMatchesHospitalKey(
          {'uuid': 'p1'},
          '',
        ),
        isFalse,
      );
    });

    test('TenantRequestGuard detects active hospital changes and logout', () {
      final guard = TenantRequestGuard('local_id:1');
      expect(guard.hasValidScope, isTrue);
      expect(guard.isStillActive('local_id:1'), isTrue);
      expect(guard.isStillActive('local_id:2'), isFalse);
      expect(guard.isStillActive(null), isFalse);

      final emptyGuard = TenantRequestGuard(null);
      expect(emptyGuard.hasValidScope, isFalse);
      expect(emptyGuard.isStillActive(null), isFalse);
    });

    test('activeHospitalKeyProvider exposes active key via Riverpod override', () {
      final container = ProviderContainer(
        overrides: [
          activeTenantContextProvider.overrideWithValue(
            TenantHospitalContext.local(3, hospitalName: 'Hospital C'),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(activeHospitalKeyProvider), 'local_id:3');
    });
  });
}
