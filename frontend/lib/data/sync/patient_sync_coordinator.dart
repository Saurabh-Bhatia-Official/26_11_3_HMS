import 'dart:convert';

import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/daos/patient_sync_dao.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/patient_api_client.dart';

class PatientSyncResult {
  const PatientSyncResult(
      {this.acknowledged = 0, this.blocked = false, this.error});
  final int acknowledged;
  final bool blocked;
  final String? error;
}

class PatientSyncBlockedException implements Exception {
  const PatientSyncBlockedException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _StaleTenantSyncAbort implements Exception {
  const _StaleTenantSyncAbort();
}

/// Drains the durable local outbox only when an authenticated online session exists
/// with a verified hospital identity. The local patient row is retained until
/// a matching-hospital server acknowledgement arrives while the same tenant is active.
class PatientSyncCoordinator {
  PatientSyncCoordinator(this._db, this._api, this._session);

  final AppDatabase _db;
  final PatientApiClient _api;
  final OnlineHospitalSessionNotifier _session;
  bool _running = false;
  String? _runningHospitalKey;
  int _syncGeneration = 0;

  PatientSyncDao get _sync => _db.patientSyncDao;

  //ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  OnlineHospitalSessionState get _sessionState => _session.state;

  String? _resolveSessionHospitalKey() {
    final state = _sessionState;
    if (!state.isAuthenticated || state.isRestoring) return null;
    final ctx = TenantHospitalContext.fromOnlineIdentifiers(
      hospitalId: state.hospital?.hospitalId ?? state.user?.hospitalId,
      hospitalUuid: state.hospital?.hospitalUuid ?? state.user?.hospitalUuid,
      hospitalName: state.hospital?.name,
    );
    return ctx?.hospitalKey;
  }

  void _assertStillActive(String expectedHospitalKey, int generation) {
    if (generation != _syncGeneration ||
        _resolveSessionHospitalKey() != expectedHospitalKey) {
      throw const _StaleTenantSyncAbort();
    }
  }

  Future<PatientSyncResult> synchronize() async {
    final sessionState = _sessionState;
    if (!sessionState.isAuthenticated || sessionState.isRestoring) {
      return const PatientSyncResult();
    }
    final expectedHospitalKey = _resolveSessionHospitalKey();
    if (expectedHospitalKey == null ||
        !TenantScope.isScopedHospitalKey(expectedHospitalKey)) {
      return const PatientSyncResult(
        blocked: true,
        error: 'A valid Hospital identity is required for Patient sync.',
      );
    }
    if (_running && _runningHospitalKey == expectedHospitalKey) {
      return const PatientSyncResult();
    }
    final generation = ++_syncGeneration;
    _running = true;
    _runningHospitalKey = expectedHospitalKey;
    var acknowledged = 0;
    try {
      _assertStillActive(expectedHospitalKey, generation);
      await _sync.requeueAuthorizationBlocked(
        hospitalKey: expectedHospitalKey,
      );
      _assertStillActive(expectedHospitalKey, generation);
      final pendingEntries = await _sync.pending(
        hospitalKey: expectedHospitalKey,
      );
      for (final entry in pendingEntries) {
        _assertStillActive(expectedHospitalKey, generation);
        if (await _sync.hasDuplicateLocalUuid(
          entry.patientUuid,
          hospitalKey: expectedHospitalKey,
        )) {
          _assertStillActive(expectedHospitalKey, generation);
          await _sync.markFailure(
            entry: entry,
            state: 'CONFLICT',
            errorCode: 'DUPLICATE_LOCAL_UUID',
            updatedAt: DateTime.now().toIso8601String(),
            hospitalKey: expectedHospitalKey,
          );
          continue;
        }
        try {
          if (await _send(entry, expectedHospitalKey, generation)) {
            acknowledged++;
          }
        } on _StaleTenantSyncAbort {
          rethrow;
        } on TenantContextException catch (error) {
          return PatientSyncResult(
            acknowledged: acknowledged,
            blocked: true,
            error: error.message,
          );
        } on HospitalApiException catch (error) {
          _assertStillActive(expectedHospitalKey, generation);
          final blocked = error.statusCode == 401 || error.statusCode == 403;
          final conflict = error.statusCode == 409;
          await _sync.markFailure(
            entry: entry,
            state:
                blocked ? 'BLOCKED_AUTH' : (conflict ? 'CONFLICT' : 'PENDING'),
            errorCode: blocked
                ? 'MEMBERSHIP_OR_SESSION_REQUIRED'
                : (conflict ? 'SERVER_VERSION_CONFLICT' : 'SERVER_UNAVAILABLE'),
            updatedAt: DateTime.now().toIso8601String(),
            hospitalKey: expectedHospitalKey,
          );
          if (blocked) {
            return PatientSyncResult(
              acknowledged: acknowledged,
              blocked: true,
              error:
                  'Saved on this device. Sync requires an active Hospital membership.',
            );
          }
        } catch (_) {
          _assertStillActive(expectedHospitalKey, generation);
          await _sync.markFailure(
            entry: entry,
            state: 'PENDING',
            errorCode: 'NETWORK_UNAVAILABLE',
            updatedAt: DateTime.now().toIso8601String(),
            hospitalKey: expectedHospitalKey,
          );
          return PatientSyncResult(
            acknowledged: acknowledged,
            error:
                'Patient data remains saved on this device and will retry when online.',
          );
        }
      }
      await _pullServerPatients(expectedHospitalKey, generation);
      return PatientSyncResult(acknowledged: acknowledged);
    } on _StaleTenantSyncAbort {
      return PatientSyncResult(
        acknowledged: acknowledged,
        blocked: true,
        error: 'Hospital session changed during Patient synchronization.',
      );
    } on TenantContextException catch (error) {
      return PatientSyncResult(
        acknowledged: acknowledged,
        blocked: true,
        error: error.message,
      );
    } finally {
      if (_syncGeneration == generation) {
        _running = false;
        _runningHospitalKey = null;
      }
    }
  }

  Future<bool> _send(
    PatientSyncOutboxEntry entry,
    String expectedHospitalKey,
    int generation,
  ) async {
    _assertStillActive(expectedHospitalKey, generation);
    final body = jsonDecode(entry.payload) as Map<String, dynamic>;
    switch (entry.operation) {
      case 'CREATE':
        final result = await _withToken(
          (token) => _api.create(token, body),
          expectedHospitalKey,
          generation,
        );
        _assertMatchingResponse(result.json, expectedHospitalKey);
        await _ack(entry, result, expectedHospitalKey, generation);
        return true;
      case 'UPDATE':
        final version = await _sync.serverVersion(
              entry.patientUuid,
              hospitalKey: expectedHospitalKey,
            ) ??
            entry.baseVersion;
        if (version == null) {
          _assertStillActive(expectedHospitalKey, generation);
          await _sync.markFailure(
            entry: entry,
            state: 'CONFLICT',
            errorCode: 'SERVER_BASE_MISSING',
            updatedAt: DateTime.now().toIso8601String(),
            hospitalKey: expectedHospitalKey,
          );
          return false;
        }
        final result = await _withToken(
          (token) => _api.update(
            token,
            entry.patientUuid,
            {...body, 'version': version},
          ),
          expectedHospitalKey,
          generation,
        );
        _assertMatchingResponse(result.json, expectedHospitalKey);
        await _ack(entry, result, expectedHospitalKey, generation);
        return true;
      case 'STATUS':
        final version = await _sync.serverVersion(
              entry.patientUuid,
              hospitalKey: expectedHospitalKey,
            ) ??
            entry.baseVersion;
        if (version == null) {
          _assertStillActive(expectedHospitalKey, generation);
          await _sync.markFailure(
            entry: entry,
            state: 'CONFLICT',
            errorCode: 'SERVER_BASE_MISSING',
            updatedAt: DateTime.now().toIso8601String(),
            hospitalKey: expectedHospitalKey,
          );
          return false;
        }
        final result = await _withToken(
          (token) => _api.changeStatus(
            token,
            entry.patientUuid,
            body['status'] as String,
            version,
          ),
          expectedHospitalKey,
          generation,
        );
        _assertMatchingResponse(result.json, expectedHospitalKey);
        await _ack(entry, result, expectedHospitalKey, generation);
        return true;
      case 'ARCHIVE':
        await _withToken(
          (token) => _api.archive(token, entry.patientUuid),
          expectedHospitalKey,
          generation,
        );
        _assertStillActive(expectedHospitalKey, generation);
        await _sync.acknowledgeArchive(
          entry.operationId,
          entry.patientUuid,
          hospitalKey: expectedHospitalKey,
        );
        return true;
      default:
        _assertStillActive(expectedHospitalKey, generation);
        await _sync.markFailure(
          entry: entry,
          state: 'CONFLICT',
          errorCode: 'UNSUPPORTED_OPERATION',
          updatedAt: DateTime.now().toIso8601String(),
          hospitalKey: expectedHospitalKey,
        );
        return false;
    }
  }

  void _assertMatchingResponse(
    Map<String, dynamic> payload,
    String expectedHospitalKey,
  ) {
    if (!TenantScope.snapshotMatchesHospitalKey(payload, expectedHospitalKey)) {
      throw const HospitalApiException(
        'Server response belonged to a different hospital.',
        statusCode: 403,
      );
    }
  }

  Future<T> _withToken<T>(
    Future<T> Function(String token) request,
    String expectedHospitalKey,
    int generation,
  ) async {
    _assertStillActive(expectedHospitalKey, generation);
    var token = await _session.accessTokenForApi();
    _assertStillActive(expectedHospitalKey, generation);
    if (token == null) {
      throw const HospitalApiException('Active Hospital session required.',
          statusCode: 401);
    }
    try {
      final response = await request(token);
      _assertStillActive(expectedHospitalKey, generation);
      return response;
    } on HospitalApiException catch (error) {
      _assertStillActive(expectedHospitalKey, generation);
      if (error.statusCode != 401) rethrow;
      token = await _session.refreshAccessTokenForApi();
      _assertStillActive(expectedHospitalKey, generation);
      if (token == null) rethrow;
      final retried = await request(token);
      _assertStillActive(expectedHospitalKey, generation);
      return retried;
    }
  }

  Future<void> _ack(
    PatientSyncOutboxEntry entry,
    PatientServerRecord response,
    String expectedHospitalKey,
    int generation,
  ) {
    _assertStillActive(expectedHospitalKey, generation);
    return _sync.acknowledge(
      operationId: entry.operationId,
      patientUuid: entry.patientUuid,
      serverPatientId: response.id,
      canonicalUhid: response.uhid,
      serverVersion: response.version,
      serverStatus: response.status,
      updatedAt: DateTime.now().toIso8601String(),
      hospitalKey: expectedHospitalKey,
    );
  }

  Future<void> _pullServerPatients(
    String expectedHospitalKey,
    int generation,
  ) async {
    var page = 0;
    var totalPages = 1;
    while (page < totalPages) {
      _assertStillActive(expectedHospitalKey, generation);
      final result = await _withToken(
        (token) => _api.list(token, page: page),
        expectedHospitalKey,
        generation,
      );
      if (!TenantScope.snapshotMatchesHospitalKey(result, expectedHospitalKey)) {
        throw const TenantContextException(
          'Rejected remote patient page belonging to a different hospital.',
        );
      }
      final rows = result['items'];
      if (rows is! List) throw const FormatException('Invalid Patient page');
      for (final row in rows) {
        _assertStillActive(expectedHospitalKey, generation);
        if (row is Map<String, dynamic>) {
          await _sync.applyRemoteSnapshot(
            row,
            hospitalKey: expectedHospitalKey,
          );
        }
      }
      totalPages = (result['totalPages'] as num?)?.toInt() ?? 1;
      page++;
    }
  }
}
