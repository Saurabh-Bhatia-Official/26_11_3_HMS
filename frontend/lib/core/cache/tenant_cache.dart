import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/features/patients/patients_provider.dart';

class _TenantCacheEntry<V> {
  const _TenantCacheEntry(this.value, this.storedAt);

  final V value;
  final DateTime storedAt;
}

/// Hospital-partitioned in-memory cache with optional TTL, single-flight dedup
/// per `(hospitalKey, key)`, and stale-async-response rejection via
/// [TenantRequestGuard].
///
/// Entries for different hospitals are strictly isolated under validated
/// canonical `hospitalKey` buckets so switching hospitals never exposes another
/// hospital's cached records and async responses from an abandoned hospital are
/// never persisted into the active hospital's partition.
class TenantCache<K, V> {
  TenantCache({
    this.defaultTtl,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration? defaultTtl;
  final DateTime Function() _clock;
  final Map<String, Map<K, _TenantCacheEntry<V>>> _partitions =
      <String, Map<K, _TenantCacheEntry<V>>>{};
  final Map<String, Future<V>> _inFlight = <String, Future<V>>{};

  /// Currently cached hospital partition keys (read-only snapshot).
  Set<String> get cachedHospitalKeys =>
      Set<String>.unmodifiable(_partitions.keys);

  /// Returns cached value strictly from [hospitalKey]'s partition, or `null`
  /// if absent or expired. Throws [TenantContextException] if [hospitalKey]
  /// is not a valid canonical hospital key.
  V? get(String? hospitalKey, K key) {
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    final bucket = _partitions[scopedKey];
    if (bucket == null) return null;
    final entry = bucket[key];
    if (entry == null) return null;
    if (defaultTtl != null &&
        _clock().difference(entry.storedAt) > defaultTtl!) {
      bucket.remove(key);
      if (bucket.isEmpty) _partitions.remove(scopedKey);
      return null;
    }
    return entry.value;
  }

  /// Stores [value] directly inside [hospitalKey]'s partition.
  void put({
    required String? hospitalKey,
    required K key,
    required V value,
  }) {
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    final bucket =
        _partitions.putIfAbsent(scopedKey, () => <K, _TenantCacheEntry<V>>{});
    bucket[key] = _TenantCacheEntry<V>(value, _clock());
  }

  /// Stores [value] only if [expectedHospitalKey] is valid and still matches
  /// [currentHospitalKey]. Returns `false` and drops [value] if the hospital
  /// context changed or signed out.
  bool putIfCurrent({
    required String? expectedHospitalKey,
    required String? currentHospitalKey,
    required K key,
    required V value,
  }) {
    final guard = TenantRequestGuard(expectedHospitalKey);
    if (!guard.isStillActive(currentHospitalKey)) {
      return false;
    }
    put(hospitalKey: expectedHospitalKey, key: key, value: value);
    return true;
  }

  /// Resolves [key] from [expectedHospitalKey]'s partition or invokes [loader]
  /// with stale-async-response protection and optional tenant payload validation.
  ///
  /// Throws [TenantContextException] if [expectedHospitalKey] is unscoped, if
  /// `currentHospitalKeyReader()` switches away before completion, or if the
  /// returned payload contains mismatched hospital identifiers.
  Future<V> getOrFetch({
    required String? expectedHospitalKey,
    required String? Function() currentHospitalKeyReader,
    required K key,
    required Future<V> Function() loader,
    bool forceRefresh = false,
    bool Function(V value)? tenantValidator,
  }) {
    final scopedKey = TenantScope.requireScopedHospitalKey(expectedHospitalKey);
    final guard = TenantRequestGuard(scopedKey);
    if (!guard.isStillActive(currentHospitalKeyReader())) {
      throw const TenantContextException(
        'Active hospital changed before cache load started.',
      );
    }

    if (!forceRefresh) {
      final cached = get(scopedKey, key);
      if (cached != null) {
        return Future<V>.value(cached);
      }
    }

    final flightKey = '$scopedKey::${identityHashCode(K)}::$key';
    final existing = _inFlight[flightKey];
    if (existing != null) {
      return existing;
    }

    final future = () async {
      try {
        final result = await loader();
        if (!guard.isStillActive(currentHospitalKeyReader())) {
          throw const TenantContextException(
            'Discarded stale cached response after hospital switch.',
          );
        }
        _validatePayloadTenant(result, scopedKey, tenantValidator);
        put(hospitalKey: scopedKey, key: key, value: result);
        return result;
      } finally {
        unawaited(_inFlight.remove(flightKey));
      }
    }();

    _inFlight[flightKey] = future;
    return future;
  }

  void _validatePayloadTenant(
    V value,
    String expectedHospitalKey,
    bool Function(V value)? tenantValidator,
  ) {
    if (tenantValidator != null && !tenantValidator(value)) {
      throw const TenantContextException(
        'Rejected cached payload belonging to a different hospital.',
      );
    }
    if (value is Map<String, dynamic>) {
      if (!TenantScope.snapshotMatchesHospitalKey(value, expectedHospitalKey)) {
        throw const TenantContextException(
          'Rejected cached map belonging to a different hospital.',
        );
      }
    } else if (value is Iterable) {
      for (final item in value) {
        if (item is Map<String, dynamic> &&
            !TenantScope.snapshotMatchesHospitalKey(
                item, expectedHospitalKey)) {
          throw const TenantContextException(
            'Rejected cached list containing another hospital\'s record.',
          );
        }
      }
    }
  }

  /// Clears cached entries for a single hospital without touching others.
  void invalidateHospital(String? hospitalKey) {
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    _partitions.remove(scopedKey);
    _inFlight.removeWhere((k, _) => k.startsWith('$scopedKey::'));
  }

  /// Clears a single cache entry for a single hospital.
  void invalidateKey(String? hospitalKey, K key) {
    final scopedKey = TenantScope.requireScopedHospitalKey(hospitalKey);
    final bucket = _partitions[scopedKey];
    bucket?.remove(key);
    if (bucket != null && bucket.isEmpty) {
      _partitions.remove(scopedKey);
    }
  }

  /// Clears all cached hospital partitions (e.g. full session wipe).
  void clearAll() {
    _partitions.clear();
    _inFlight.clear();
  }
}

/// Manages hospital-partitioned in-memory caches (including verified hospital
/// identity metadata) and keeps database/UI branding synchronized with the
/// active [TenantHospitalContext] without modifying `core/auth/`.
class TenantCacheCoordinator {
  TenantCacheCoordinator(this._ref) {
    _bindDatabaseResolver();
    _initialSync();
    _subscription = _ref.listen<TenantHospitalContext?>(
      activeTenantContextProvider,
      _onTenantChanged,
    );
  }

  final Ref _ref;
  ProviderSubscription<TenantHospitalContext?>? _subscription;
  String? _lastHospitalKey;
  bool _disposed = false;

  /// Partitioned cache of verified hospital display names keyed by `hospitalKey`.
  final TenantCache<String, String> brandingCache =
      TenantCache<String, String>();

  /// General partitioned response cache for hospital-scoped endpoints/views.
  final TenantCache<String, Object?> dataCache = TenantCache<String, Object?>();

  void _bindDatabaseResolver() {
    final db = _ref.read(appDatabaseProvider);
    // Return the cached reactive hospital key rather than reading
    // activeHospitalKeyProvider inside Riverpod build/notification cycles,
    // which previously caused CircularDependencyError.
    db.activeHospitalKeyResolver = () => _lastHospitalKey;
  }

  void _initialSync() {
    final initial = _ref.read(activeTenantContextProvider);
    _lastHospitalKey = initial?.hospitalKey;
    if (initial != null) {
      Future.microtask(() => _persistBrandingIfPresent(initial));
    }
  }

  void _onTenantChanged(
    TenantHospitalContext? previous,
    TenantHospitalContext? next,
  ) {
    if (_disposed) return;
    _bindDatabaseResolver();
    final prevKey = previous?.hospitalKey ?? _lastHospitalKey;
    final nextKey = next?.hospitalKey;
    final changed = prevKey != nextKey;

    if (changed) {
      _lastHospitalKey = nextKey;
    }

    // Defer provider mutations/reads outside the synchronous notification cycle
    // to prevent Riverpod CircularDependencyError.
    Future.microtask(() async {
      if (_disposed) return;
      if (changed) {
        try {
          _ref.read(patientSearchQueryProvider.notifier).state = '';
          _ref.read(patientListPageProvider.notifier).state = 0;
          _ref.invalidate(hospitalNameProvider);
          _ref.invalidate(hospitalInfoProvider);
        } catch (_) {
          // Ignore teardown/disposed container errors during navigation/logout.
        }
      }
      if (next != null) {
        await _persistBrandingIfPresent(next);
      }
    });
  }

  /// Persists [TenantHospitalContext.hospitalName] under [context.hospitalKey]
  /// once an authenticated session / active hospital switch has updated
  /// `activeTenantContextProvider`. This safely complements `session_service.dart`
  /// without modifying protected auth code or writing to global `''`.
  Future<void> syncHospitalBranding(TenantHospitalContext context) =>
      _persistBrandingIfPresent(context);

  Future<void> _persistBrandingIfPresent(TenantHospitalContext context) async {
    if (_disposed) return;
    final rawName = context.hospitalName?.trim();
    if (rawName == null || rawName.isEmpty) return;

    final hospitalKey = context.hospitalKey;
    if (!TenantScope.isScopedHospitalKey(hospitalKey)) return;

    final guard = TenantRequestGuard(hospitalKey);
    if (!guard.isStillActive(_lastHospitalKey)) return;

    brandingCache.put(
      hospitalKey: hospitalKey,
      key: 'hospital_name',
      value: rawName,
    );

    try {
      final db = _ref.read(appDatabaseProvider);
      await db.settingsDao.upsertHospitalSetting(
        'hospital_name',
        rawName,
        hospitalKey: hospitalKey,
      );

      if (_disposed) return;
      if (guard.isStillActive(_lastHospitalKey)) {
        _ref.invalidate(hospitalNameProvider);
        _ref.invalidate(hospitalInfoProvider);
      }
    } catch (_) {
      // Never leak unhandled async exceptions from background branding sync.
    }
  }

  void dispose() {
    _disposed = true;
    _subscription?.close();
    _subscription = null;
  }
}

/// Singleton coordinator keeping [TenantCache], [AppDatabase.activeHospitalKeyResolver],
/// and hospital-scoped branding persistence synchronized with [activeTenantContextProvider].
final tenantCacheCoordinatorProvider = Provider<TenantCacheCoordinator>((ref) {
  final coordinator = TenantCacheCoordinator(ref);
  ref.onDispose(coordinator.dispose);
  return coordinator;
});
