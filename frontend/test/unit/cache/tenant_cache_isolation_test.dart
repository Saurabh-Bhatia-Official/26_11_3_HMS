import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/cache/tenant_cache.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hospital_models.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _hospAUuid = '11111111-1111-4111-8111-111111111111';
const _hospBUuid = '22222222-2222-4222-8222-222222222222';
const _hospAKey = 'uuid:$_hospAUuid';
const _hospBKey = 'uuid:$_hospBUuid';

class _MemoryOnlineTokenStore implements OnlineTokenStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

OnlineHospitalSessionNotifier _createMockOnlineSession({
  required Map<String, ({String uuid, String name})> hospitals,
}) {
  final tokenStore = _MemoryOnlineTokenStore();
  String? currentTokenHospital;
  final api = HospitalApiClient(
    baseUri: Uri.parse('https://auth.test'),
    client: MockClient((request) async {
      if (request.url.path == '/api/auth/hospital-login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final hospitalId = body['hospitalId'] as String;
        final spec = hospitals[hospitalId]!;
        currentTokenHospital = hospitalId;
        return http.Response(
          jsonEncode({
            'accessToken': 'token-$hospitalId',
            'refreshToken': 'refresh-$hospitalId',
            'tokenType': 'Bearer',
            'expiresIn': 900,
            'user': {
              'id': 1,
              'username': body['username'],
              'fullName': '${spec.name} Admin',
              'role': 'HOSPITAL_SUPER_ADMIN',
              'hospitalId': hospitalId,
              'hospitalUuid': spec.uuid,
            },
          }),
          200,
        );
      }
      if (request.url.path == '/api/auth/me') {
        final spec = hospitals[currentTokenHospital]!;
        return http.Response(
          jsonEncode({
            'id': 1,
            'username': 'admin',
            'fullName': '${spec.name} Admin',
            'role': 'HOSPITAL_SUPER_ADMIN',
            'hospitalId': currentTokenHospital,
            'hospitalUuid': spec.uuid,
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/hospitals/me') {
        final spec = hospitals[currentTokenHospital]!;
        return http.Response(
          jsonEncode({
            'hospitalId': currentTokenHospital,
            'hospitalUuid': spec.uuid,
            'name': spec.name,
            'code': currentTokenHospital,
            'type': 'General',
          }),
          200,
        );
      }
      if (request.url.path == '/api/auth/logout') {
        currentTokenHospital = null;
        return http.Response('', 204);
      }
      return http.Response('{"error":"unexpected"}', 404);
    }),
  );
  return OnlineHospitalSessionNotifier(api, tokenStore, autoRestore: false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TenantCache partitioning and async safety', () {
    test('isolates entries by hospitalKey and rejects unscoped keys', () {
      final cache = TenantCache<String, String>();
      cache.put(hospitalKey: _hospAKey, key: 'summary', value: 'Hospital A Data');
      cache.put(hospitalKey: _hospBKey, key: 'summary', value: 'Hospital B Data');

      expect(cache.get(_hospAKey, 'summary'), 'Hospital A Data');
      expect(cache.get(_hospBKey, 'summary'), 'Hospital B Data');

      expect(() => cache.get(null, 'summary'), throwsA(isA<TenantContextException>()));
      expect(() => cache.get('', 'summary'), throwsA(isA<TenantContextException>()));
      expect(
        () => cache.put(hospitalKey: '', key: 'k', value: 'v'),
        throwsA(isA<TenantContextException>()),
      );

      // Invalidating Hospital A leaves Hospital B cached partition intact
      cache.invalidateHospital(_hospAKey);
      expect(cache.get(_hospAKey, 'summary'), isNull);
      expect(cache.get(_hospBKey, 'summary'), 'Hospital B Data');
    });

    test('getOrFetch drops stale async response after hospital switch',
        () async {
      final cache = TenantCache<String, Map<String, dynamic>>();
      String? activeKey = _hospAKey;
      final started = Completer<void>();
      final release = Completer<void>();

      final fetchFuture = cache.getOrFetch(
        expectedHospitalKey: _hospAKey,
        currentHospitalKeyReader: () => activeKey,
        key: 'stats',
        loader: () async {
          started.complete();
          await release.future;
          return {'hospitalUuid': _hospAUuid, 'count': 42};
        },
      );

      await started.future;
      activeKey = _hospBKey;
      release.complete();

      await expectLater(fetchFuture, throwsA(isA<TenantContextException>()));
      expect(cache.get(_hospAKey, 'stats'), isNull);
      expect(cache.get(_hospBKey, 'stats'), isNull);
    });

    test('getOrFetch rejects response carrying mismatched hospitalUuid',
        () async {
      final cache = TenantCache<String, Map<String, dynamic>>();
      const activeKey = _hospAKey;

      await expectLater(
        cache.getOrFetch(
          expectedHospitalKey: _hospAKey,
          currentHospitalKeyReader: () => activeKey,
          key: 'stats',
          loader: () async => {'hospitalUuid': _hospBUuid, 'count': 99},
        ),
        throwsA(isA<TenantContextException>()),
      );
      expect(cache.get(_hospAKey, 'stats'), isNull);
    });

    test('putIfCurrent rejects stale writes when active key changed or cleared',
        () {
      final cache = TenantCache<String, String>();
      expect(
        cache.putIfCurrent(
          expectedHospitalKey: _hospAKey,
          currentHospitalKey: _hospBKey,
          key: 'k',
          value: 'stale',
        ),
        isFalse,
      );
      expect(cache.get(_hospAKey, 'k'), isNull);

      expect(
        cache.putIfCurrent(
          expectedHospitalKey: _hospAKey,
          currentHospitalKey: _hospAKey,
          key: 'k',
          value: 'fresh',
        ),
        isTrue,
      );
      expect(cache.get(_hospAKey, 'k'), 'fresh');
    });
  });

  group('TenantCacheCoordinator & Hospital branding provider isolation', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.open();
    });

    tearDown(() async {
      await db.close();
    });

    test(
        'persists hospital_name per hospitalKey outside core/auth and prevents stale leakage across switches/logout',
        () async {
      final onlineSession = _createMockOnlineSession(
        hospitals: {
          '1001': (uuid: _hospAUuid, name: 'Sunrise Medical Center'),
          '2002': (uuid: _hospBUuid, name: 'Harbor Care Hospital'),
        },
      );
      await onlineSession.restore();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          onlineHospitalSessionProvider.overrideWith((_) => onlineSession),
        ],
      );
      addTearDown(container.dispose);

      db.activeHospitalKeyResolver =
          () => container.read(activeHospitalKeyProvider);
      final coordinator = container.read(tenantCacheCoordinatorProvider);

      // Wait until initial async notifier settles as unauthenticated
      expect(container.read(hospitalNameNotifierProvider), 'CareSync');
      expect(await container.read(hospitalNameProvider.future), 'CareSync');

      // 1. Login Hospital A -> persists branding under _hospAKey (never global '')
      expect(
        await onlineSession.login(
          hospitalId: '1001',
          username: 'admin_a',
          password: 'PasswordA9!',
        ),
        isNull,
      );
      // Allow reactive listener microtask to complete DB upsert
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(container.read(activeHospitalKeyProvider), _hospAKey);
      expect(
        await container.read(hospitalNameProvider.future),
        'Sunrise Medical Center',
      );
      expect(
        container.read(hospitalNameNotifierProvider),
        'Sunrise Medical Center',
      );
      expect(
        coordinator.brandingCache.get(_hospAKey, 'hospital_name'),
        'Sunrise Medical Center',
      );
      final persistedA = await db.settingsDao.getHospitalSetting(
        'hospital_name',
        hospitalKey: _hospAKey,
      );
      expect(persistedA?.value, 'Sunrise Medical Center');

      // Global settings must never contain hospital_name
      final unscopedNameRows = await db.customSelect(
        "SELECT COUNT(*) AS c FROM settings WHERE key = 'hospital_name' AND (hospital_key IS NULL OR hospital_key = '')",
      ).getSingle();
      expect(unscopedNameRows.read<int>('c'), 0);

      // 2. Logout -> resets in-memory active name immediately without leaking A
      await onlineSession.logout();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(activeHospitalKeyProvider), isNull);
      expect(container.read(hospitalNameNotifierProvider), 'CareSync');
      expect(await container.read(hospitalNameProvider.future), 'CareSync');

      // 3. Login Hospital B -> displays ONLY Hospital B and stores under _hospBKey
      expect(
        await onlineSession.login(
          hospitalId: '2002',
          username: 'admin_b',
          password: 'PasswordB9!',
        ),
        isNull,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(container.read(activeHospitalKeyProvider), _hospBKey);
      expect(
        await container.read(hospitalNameProvider.future),
        'Harbor Care Hospital',
      );
      expect(
        container.read(hospitalNameNotifierProvider),
        'Harbor Care Hospital',
      );
      final infoB = await container.read(hospitalInfoProvider.future);
      expect(infoB['name'], 'Harbor Care Hospital');

      // Updating Hospital B name does not overwrite Hospital A's persisted setting
      await container
          .read(hospitalNameNotifierProvider.notifier)
          .update('Harbor Care Renamed');
      final persistedAAfter = await db.settingsDao.getHospitalSetting(
        'hospital_name',
        hospitalKey: _hospAKey,
      );
      final persistedBAfter = await db.settingsDao.getHospitalSetting(
        'hospital_name',
        hospitalKey: _hospBKey,
      );
      expect(persistedAAfter?.value, 'Sunrise Medical Center');
      expect(persistedBAfter?.value, 'Harbor Care Renamed');
    });

    test('switchHospital isolates local hospital_name settings cleanly',
        () async {
      final onlineSession = _createMockOnlineSession(hospitals: const {});
      await onlineSession.restore();

      const hosp1 = HospitalModel(
        id: 1,
        uuid: 'h-1',
        name: 'Local Branch One',
        code: 'LB1',
        type: 'Hospital',
      );
      const hosp2 = HospitalModel(
        id: 2,
        uuid: 'h-2',
        name: 'Local Branch Two',
        code: 'LB2',
        type: 'Clinic',
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          onlineHospitalSessionProvider.overrideWith((_) => onlineSession),
        ],
      );
      addTearDown(container.dispose);

      await container.read(activeHospitalProvider.notifier).switchHospital(hosp1);
      await container.read(activeHospitalProvider.notifier).switchHospital(hosp2);

      final row1 = await db.settingsDao.getHospitalSetting(
        'hospital_name',
        hospitalKey: 'local_id:1',
      );
      final row2 = await db.settingsDao.getHospitalSetting(
        'hospital_name',
        hospitalKey: 'local_id:2',
      );
      expect(row1?.value, 'Local Branch One');
      expect(row2?.value, 'Local Branch Two');
      expect(await db.getSetting('active_hospital_id'), '2');
    });
  });
}
