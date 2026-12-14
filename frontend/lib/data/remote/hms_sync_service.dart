import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

class SyncStatusInfo {
  const SyncStatusInfo({
    required this.isSyncing,
    required this.isConfigured,
    required this.pendingCount,
    required this.failedCount,
    this.lastSyncedAt,
    this.lastError,
    this.backendPrimaryDb,
    this.backendPeerDb,
    this.backendPeerConnected = false,
  });

  final bool isSyncing;
  final bool isConfigured;
  final int pendingCount;
  final int failedCount;
  final String? lastSyncedAt;
  final String? lastError;
  final String? backendPrimaryDb;
  final String? backendPeerDb;
  final bool backendPeerConnected;

  bool get hasIssues =>
      failedCount > 0 || (lastError != null && lastError!.isNotEmpty);
  bool get isClean => pendingCount == 0 && failedCount == 0;
}

class HmsSyncService {
  HmsSyncService(
    this._database,
    this._api, {
    this.isAuthenticated = false,
    this.isHospitalScoped = false,
    String? hospitalKey,
    String? Function()? activeHospitalKeyResolver,
  })  : _explicitHospitalKey = hospitalKey,
        _activeHospitalKeyResolver = activeHospitalKeyResolver;

  static final Set<String> _activeSyncHospitalKeys = <String>{};

  final AppDatabase _database;
  final BackendApiClient _api;
  final String? _explicitHospitalKey;
  final String? Function()? _activeHospitalKeyResolver;
  bool isAuthenticated;
  bool isHospitalScoped;

  String? _resolveScopedHospitalKey() {
    final candidate = _explicitHospitalKey ??
        _activeHospitalKeyResolver?.call() ??
        _database.activeHospitalKey;
    if (!TenantScope.isScopedHospitalKey(candidate)) return null;
    return candidate!.trim();
  }

  bool _isStillActiveHospital(String expectedHospitalKey) {
    final activeResolver = _activeHospitalKeyResolver;
    if (activeResolver != null) {
      return activeResolver() == expectedHospitalKey;
    }
    final dbActive = _database.activeHospitalKey;
    if (_explicitHospitalKey != null) {
      return dbActive == null || dbActive == expectedHospitalKey;
    }
    return dbActive == expectedHospitalKey;
  }

  bool get isSyncing {
    final key = _resolveScopedHospitalKey();
    if (key != null) return _activeSyncHospitalKeys.contains(key);
    return _activeSyncHospitalKeys.isNotEmpty;
  }

  Future<SyncStatusInfo> getStatus() async {
    final hospitalKey = _resolveScopedHospitalKey();
    if (hospitalKey == null) {
      return SyncStatusInfo(
        isSyncing: false,
        isConfigured: _api.isConfigured,
        pendingCount: 0,
        failedCount: 0,
      );
    }

    final pending = await _database.hmsDao.getPendingSyncCount(
      hospitalKey: hospitalKey,
    );
    final failed = await _database.hmsDao.getFailedSyncCount(
      hospitalKey: hospitalKey,
    );
    final lastSync = await _database.getSetting(
      'last_synced_at',
      hospitalKey: hospitalKey,
    );
    final lastErr = await _database.getSetting(
      'last_sync_error',
      hospitalKey: hospitalKey,
    );

    String? backendPrimaryDb;
    String? backendPeerDb;
    bool backendPeerConnected = false;
    if (_api.isConfigured && isAuthenticated) {
      final remoteStatus = await _api.syncStatus();
      if (remoteStatus != null && _isStillActiveHospital(hospitalKey)) {
        backendPrimaryDb = remoteStatus['primaryDatabase']?.toString();
        backendPeerDb = remoteStatus['peerDatabase']?.toString();
        backendPeerConnected = remoteStatus['peerConnected'] == true;
      }
    }

    return SyncStatusInfo(
      isSyncing: _activeSyncHospitalKeys.contains(hospitalKey),
      isConfigured: _api.isConfigured,
      pendingCount: pending,
      failedCount: failed,
      lastSyncedAt: lastSync,
      lastError: lastErr,
      backendPrimaryDb: backendPrimaryDb,
      backendPeerDb: backendPeerDb,
      backendPeerConnected: backendPeerConnected,
    );
  }

  Future<List<String>> syncPending() async {
    final hospitalKey = _resolveScopedHospitalKey();
    if (!_api.isConfigured ||
        hospitalKey == null ||
        !_isStillActiveHospital(hospitalKey) ||
        _activeSyncHospitalKeys.contains(hospitalKey)) {
      return const [];
    }
    _activeSyncHospitalKeys.add(hospitalKey);
    try {
      final queued = await _database.hmsDao.getPendingSyncOperations(
        hospitalKey: hospitalKey,
      );
      final indexed = queued.indexed.toList()
        ..sort((a, b) {
          final priority = _syncPriority(a.$2['resource_type'] as String)
              .compareTo(_syncPriority(b.$2['resource_type'] as String));
          return priority != 0 ? priority : a.$1.compareTo(b.$1);
        });
      final operations = indexed.map((entry) => entry.$2).toList();
      final errors = <String>[];
      for (final operation in operations) {
        if (!_isStillActiveHospital(hospitalKey)) break;
        final operationId = operation['operation_id'] as String;
        try {
          final method = (operation['method'] as String).toUpperCase();
          final path = operation['path'] as String;
          final payload =
              jsonDecode(operation['payload_json'] as String) as Object?;
          if (payload is Map &&
              !TenantScope.snapshotMatchesHospitalKey(
                Map<String, dynamic>.from(payload),
                hospitalKey,
              )) {
            await _database.hmsDao.markSyncOperationFailed(
              operationId,
              'Blocked cross-hospital sync payload.',
              hospitalKey: hospitalKey,
            );
            errors.add('Blocked cross-hospital sync payload.');
            continue;
          }

          final resourceType = operation['resource_type'] as String;
          if (resourceType == 'admission' && payload is Map) {
            final visitUuid = payload['visitUuid']?.toString();
            if (visitUuid != null) {
              final dependency =
                  await _database.hmsDao.getSyncOperationStatus(
                visitUuid,
                hospitalKey: hospitalKey,
              );
              if (dependency != null && dependency != 'completed') continue;
            }
          }
          if (resourceType == 'ipd-cancel') {
            final admissionUuid = _admissionUuidFromPath(path);
            if (admissionUuid == null) {
              throw const BackendApiException(
                  'Cancellation operation has no admission UUID.');
            }
            final dependency = await _database.hmsDao.getSyncOperationStatus(
              admissionUuid,
              hospitalKey: hospitalKey,
            );
            // A missing create outbox row means this admission was imported from
            // the server or its create operation was already compacted. Pending,
            // failed, or otherwise nonterminal creates still block cancellation.
            if (dependency != null && dependency != 'completed') continue;
          }
          if (const {'ipd-nursing-note', 'ipd-treatment', 'ipd-discharge'}
              .contains(resourceType)) {
            final admissionUuid = _admissionUuidFromPath(path);
            if (admissionUuid != null) {
              final dependency =
                  await _database.hmsDao.getSyncOperationStatus(
                admissionUuid,
                hospitalKey: hospitalKey,
              );
              if (dependency != null && dependency != 'completed') continue;
            }
          }

          if (!_isStillActiveHospital(hospitalKey)) break;
          dynamic response;
          if (method == 'POST') {
            response = await _api.post(path,
                body: payload, idempotencyKey: operationId);
          } else if (method == 'PUT') {
            response = await _api.put(path, body: payload);
          } else if (method == 'PATCH') {
            response = await _api.patch(path, body: payload);
          } else if (method == 'DELETE') {
            response = await _api.delete(path);
          } else {
            throw BackendApiException('Unsupported sync method: $method');
          }
          if (!_isStillActiveHospital(hospitalKey)) break;

          if (response is Map &&
              !TenantScope.snapshotMatchesHospitalKey(
                Map<String, dynamic>.from(response),
                hospitalKey,
              )) {
            throw const TenantContextException(
              'Rejected sync acknowledgement belonging to another hospital.',
            );
          }

          if (method == 'POST' &&
              operation['resource_type'] == 'visit' &&
              response is Map &&
              response['id'] is num &&
              response['uuid'] is String) {
            await _database.hmsDao.saveOpdServerMapping(
              localVisitUuid: operationId,
              localVisitId: (payload is Map && payload['localVisitId'] is num)
                  ? (payload['localVisitId'] as num).toInt()
                  : 0,
              serverVisitId: (response['id'] as num).toInt(),
              serverVisitUuid: response['uuid'] as String,
              hospitalKey: hospitalKey,
            );
          }
          if (method == 'POST' &&
              resourceType == 'admission' &&
              path == '/api/ipd/admissions') {
            final expectedUuid = payload is Map ? payload['uuid'] : null;
            if (response is! Map ||
                response['uuid'] != expectedUuid ||
                response['admissionNumber'] is! String) {
              throw const BackendApiException(
                  'Backend acknowledgement did not match the queued admission.');
            }
          }
          if (method == 'POST' && resourceType == 'ipd-cancel') {
            final expectedUuid = _admissionUuidFromPath(path);
            if (response is! Map ||
                response['uuid'] != expectedUuid ||
                response['status'] != 'CANCELLED') {
              throw const BackendApiException(
                  'Backend acknowledgement did not confirm admission cancellation.');
            }
          }
          if (!_isStillActiveHospital(hospitalKey)) break;
          await _database.hmsDao.markSyncOperationComplete(
            operationId,
            hospitalKey: hospitalKey,
          );
        } on BackendConnectionException {
          if (!_isStillActiveHospital(hospitalKey)) break;
          errors.add('Saved locally; waiting for online connection.');
          await _database.saveSetting(
            'last_sync_error',
            'Connection unavailable',
            hospitalKey: hospitalKey,
          );
          break;
        } on TenantContextException catch (error) {
          if (!_isStillActiveHospital(hospitalKey)) break;
          await _database.hmsDao.markSyncOperationFailed(
            operationId,
            error.message,
            hospitalKey: hospitalKey,
          );
          errors.add(error.message);
          await _database.saveSetting(
            'last_sync_error',
            error.message,
            hospitalKey: hospitalKey,
          );
        } on BackendApiException catch (error) {
          if (!_isStillActiveHospital(hospitalKey)) break;
          // If conflict/already exists (e.g. 409), treat as completed to avoid blocking the queue
          final isOpd = const {
            'visit',
            'consultation',
            'vitals',
            'visit-status',
            'admission',
            'ipd-nursing-note',
            'ipd-treatment',
            'ipd-discharge',
            'ipd-cancel'
          }.contains(operation['resource_type']);
          if (!isOpd &&
              (error.statusCode == 409 ||
                  error.message.toLowerCase().contains('already exists'))) {
            await _database.hmsDao.markSyncOperationComplete(
              operationId,
              hospitalKey: hospitalKey,
            );
          } else {
            await _database.hmsDao.markSyncOperationFailed(
              operationId,
              error.message,
              hospitalKey: hospitalKey,
            );
            errors.add(error.message);
            await _database.saveSetting(
              'last_sync_error',
              error.message,
              hospitalKey: hospitalKey,
            );
          }
        } on FormatException catch (error) {
          if (!_isStillActiveHospital(hospitalKey)) break;
          await _database.hmsDao.markSyncOperationFailed(
            operationId,
            error.message,
            hospitalKey: hospitalKey,
          );
          errors.add('Invalid queued request: ${error.message}');
          await _database.saveSetting(
            'last_sync_error',
            error.message,
            hospitalKey: hospitalKey,
          );
        } catch (e) {
          if (!_isStillActiveHospital(hospitalKey)) break;
          await _database.hmsDao.markSyncOperationFailed(
            operationId,
            e.toString(),
            hospitalKey: hospitalKey,
          );
          errors.add(e.toString());
          await _database.saveSetting(
            'last_sync_error',
            e.toString(),
            hospitalKey: hospitalKey,
          );
        }
      }

      if (errors.isEmpty && _isStillActiveHospital(hospitalKey)) {
        final nowIso = DateTime.now().toLocal().toIso8601String();
        await _database.saveSetting(
          'last_synced_at',
          nowIso,
          hospitalKey: hospitalKey,
        );
        await _database.saveSetting(
          'last_sync_error',
          '',
          hospitalKey: hospitalKey,
        );
      }
      return errors;
    } finally {
      _activeSyncHospitalKeys.remove(hospitalKey);
    }
  }

  static int _syncPriority(String resourceType) => switch (resourceType) {
        'patient' => 0,
        'visit' => 1,
        'admission' => 2,
        'ipd-cancel' => 3,
        'ipd-nursing-note' || 'ipd-treatment' || 'ipd-discharge' => 4,
        _ => 10,
      };

  static String? _admissionUuidFromPath(String path) {
    final match = RegExp(r'^/api/ipd/admissions/([^/]+)/').firstMatch(path);
    return match?.group(1);
  }

  Future<void> retryFailedOperations() async {
    if (!_api.isConfigured || !isAuthenticated || !isHospitalScoped) return;
    final hospitalKey = _resolveScopedHospitalKey();
    if (hospitalKey == null || !_isStillActiveHospital(hospitalKey)) return;
    await _database.hmsDao.retryAllFailedSyncOperations(
      hospitalKey: hospitalKey,
    );
    await syncPending();
  }

  Future<List<String>> syncAll() async {
    final hospitalKey = _resolveScopedHospitalKey();
    if (!_api.isConfigured ||
        !isAuthenticated ||
        !isHospitalScoped ||
        hospitalKey == null ||
        !_isStillActiveHospital(hospitalKey)) {
      return const [];
    }
    // Automatically re-queue previously failed mutations when retrying in background
    await _database.hmsDao.retryAllFailedSyncOperations(
      hospitalKey: hospitalKey,
    );
    final errors = await syncPending();
    if (_api.isConfigured &&
        isHospitalScoped &&
        _isStillActiveHospital(hospitalKey)) {
      try {
        await pullLatestChanges();
      } catch (e) {
        debugPrint('Pull sync notice: $e');
      }
    }
    return errors;
  }

  Future<void> pullLatestChanges() async {
    final hospitalKey = _resolveScopedHospitalKey();
    if (!_api.isConfigured ||
        !isAuthenticated ||
        !isHospitalScoped ||
        hospitalKey == null ||
        !_isStillActiveHospital(hospitalKey)) {
      return;
    }
    try {
      // 1. Pull latest bed states from facility endpoint
      final bedsRes = await _api.get('/api/v1/facilities/beds');
      if (!_isStillActiveHospital(hospitalKey)) return;
      if (bedsRes is List) {
        for (final item in bedsRes) {
          if (!_isStillActiveHospital(hospitalKey)) return;
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            if (!TenantScope.snapshotMatchesHospitalKey(map, hospitalKey)) {
              continue;
            }
            final bedNo = (map['bedNumber'] ?? map['bedNo'])?.toString();
            final status = map['status']?.toString();
            if (bedNo != null && status != null) {
              final normalized = switch (status.trim().toLowerCase()) {
                'occupied' => 'Occupied',
                'cleaning' || 'maintenance' => 'Cleaning',
                _ => 'Available',
              };
              await _database.customStatement(
                'UPDATE beds SET status = ? WHERE hospital_key = ? AND bed_no = ?',
                [normalized, hospitalKey, bedNo],
              );
            }
          }
        }
      }

      // 2. Pull latest IPD admissions into local SQLite
      if (!_isStillActiveHospital(hospitalKey)) return;
      final ipdRes = await _api.get('/api/ipd/admissions');
      if (!_isStillActiveHospital(hospitalKey)) return;
      if (ipdRes is List) {
        for (final item in ipdRes.whereType<Map>()) {
          if (!_isStillActiveHospital(hospitalKey)) return;
          final map = Map<String, dynamic>.from(item);
          if (!TenantScope.snapshotMatchesHospitalKey(map, hospitalKey)) {
            continue;
          }
          await _database.hmsDao.insertRemoteIpdAdmission(
            map,
            hospitalKey: hospitalKey,
          );
        }
      }
    } on BackendConnectionException {
      // Offline, ignore — local SQLite remains authoritative until reconnected
    } on BackendApiException {
      // Ignore permission/not-found for roles without bed/IPD scope
    } catch (e) {
      debugPrint('Background pull notice: $e');
    }
  }

  Timer? _autoSyncTimer;
  Timer? _debounceTimer;

  void startAutoSync({Duration interval = const Duration(seconds: 12)}) {
    _autoSyncTimer?.cancel();
    _database.hmsDao.onSyncEnqueued = _scheduleImmediateSync;
    if (_api.isConfigured &&
        isAuthenticated &&
        isHospitalScoped &&
        _resolveScopedHospitalKey() != null) {
      unawaited(syncAll());
    }
    _autoSyncTimer = Timer.periodic(interval, (_) async {
      final key = _resolveScopedHospitalKey();
      if (_api.isConfigured &&
          isAuthenticated &&
          isHospitalScoped &&
          key != null &&
          _isStillActiveHospital(key) &&
          !_activeSyncHospitalKeys.contains(key)) {
        try {
          await syncAll();
        } catch (_) {}
      }
    });
  }

  void _scheduleImmediateSync() {
    final key = _resolveScopedHospitalKey();
    if (!_api.isConfigured ||
        !isAuthenticated ||
        !isHospitalScoped ||
        key == null ||
        !_isStillActiveHospital(key)) {
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      final currentKey = _resolveScopedHospitalKey();
      if (_api.isConfigured &&
          isAuthenticated &&
          isHospitalScoped &&
          currentKey != null &&
          _isStillActiveHospital(currentKey) &&
          !_activeSyncHospitalKeys.contains(currentKey)) {
        unawaited(syncAll());
      }
    });
  }

  void stopAutoSync() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (identical(_database.hmsDao.onSyncEnqueued, _scheduleImmediateSync)) {
      _database.hmsDao.onSyncEnqueued = null;
    }
  }
}

class SyncStatusNotifier extends StateNotifier<AsyncValue<SyncStatusInfo>> {
  SyncStatusNotifier(this._syncService) : super(const AsyncLoading()) {
    refresh();
    _syncService.startAutoSync();
  }

  @override
  void dispose() {
    _syncService.stopAutoSync();
    super.dispose();
  }

  final HmsSyncService _syncService;

  Future<void> refresh() async {
    try {
      final status = await _syncService.getStatus();
      if (mounted) state = AsyncData(status);
    } catch (e, st) {
      if (mounted) state = AsyncError(e, st);
    }
  }

  Future<List<String>> triggerSync() async {
    final current = state.value;
    if (current != null && mounted) {
      state = AsyncData(SyncStatusInfo(
        isSyncing: true,
        isConfigured: current.isConfigured,
        pendingCount: current.pendingCount,
        failedCount: current.failedCount,
        lastSyncedAt: current.lastSyncedAt,
        lastError: current.lastError,
        backendPrimaryDb: current.backendPrimaryDb,
        backendPeerDb: current.backendPeerDb,
        backendPeerConnected: current.backendPeerConnected,
      ));
    }
    final errors = await _syncService.syncAll();
    await refresh();
    return errors;
  }

  Future<void> retryFailed() async {
    await _syncService.retryFailedOperations();
    await refresh();
  }
}

final hmsSyncServiceProvider = Provider<HmsSyncService>((ref) {
  final session = ref.watch(sessionProvider);
  final activeHospitalKey = ref.watch(activeHospitalKeyProvider);
  final user = session.user;
  final service = HmsSyncService(
    ref.watch(appDatabaseProvider),
    ref.watch(backendApiClientProvider),
    isAuthenticated: session.isAuthenticated && (user?.isRemote ?? false),
    isHospitalScoped:
        (user?.isHospitalScopedRemote ?? false) && user?.backendRole != 'STAFF',
    hospitalKey: activeHospitalKey,
    activeHospitalKeyResolver: createActiveHospitalKeyReader(
      ref,
      initialHospitalKey: activeHospitalKey,
    ),
  );
  ref.onDispose(service.stopAutoSync);
  return service;
});

final syncStatusNotifierProvider =
    StateNotifierProvider<SyncStatusNotifier, AsyncValue<SyncStatusInfo>>(
        (ref) {
  return SyncStatusNotifier(ref.watch(hmsSyncServiceProvider));
});
