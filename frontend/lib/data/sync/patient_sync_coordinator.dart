import 'dart:convert';

import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/daos/patient_sync_dao.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/patient_api_client.dart';

class PatientSyncResult {
  const PatientSyncResult({
    this.acknowledged = 0,
    this.blocked = false,
    this.networkUnavailable = false,
    this.error,
  });
  final int acknowledged;
  final bool blocked;
  final bool networkUnavailable;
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
  PatientSyncCoordinator(
    this._db,
    this._api,
    this._session, {
    SessionState Function()? sessionReader,
    BackendApiClient? backendApi,
  })  : _sessionReader = sessionReader,
        _backendApi = backendApi;

  final AppDatabase _db;
  final PatientApiClient _api;
  final OnlineHospitalSessionNotifier _session;
  final SessionState Function()? _sessionReader;
  final BackendApiClient? _backendApi;
  bool _running = false;
  String? _runningHospitalKey;
  Future<PatientSyncResult>? _activeSync;
  int _syncGeneration = 0;

  PatientSyncDao get _sync => _db.patientSyncDao;

  //ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  OnlineHospitalSessionState get _sessionState => _session.state;

  bool get _hasOnlineHospitalSession {
    final state = _sessionState;
    return state.isAuthenticated && !state.isRestoring;
  }

  bool get _hasStandardRemoteSession {
    if (_sessionState.isRestoring) return false;
    final session = _sessionReader?.call();
    final user = session?.user;
    return session != null &&
        session.isAuthenticated &&
        !session.isLoading &&
        user != null &&
        user.isHospitalScopedRemote &&
        (_backendApi?.isConfigured ?? false);
  }

  String? _resolveSessionHospitalKey() {
    final state = _sessionState;
    if (state.isAuthenticated && !state.isRestoring) {
      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: state.hospital?.hospitalId ?? state.user?.hospitalId,
        hospitalUuid: state.hospital?.hospitalUuid ?? state.user?.hospitalUuid,
        hospitalName: state.hospital?.name,
      );
      return ctx?.hospitalKey;
    }
    if (!state.isRestoring && _sessionReader != null && _backendApi != null) {
      final localSession = _sessionReader();
      final user = localSession.user;
      if (!localSession.isAuthenticated ||
          localSession.isLoading ||
          user == null ||
          !user.isHospitalScopedRemote ||
          !_backendApi.isConfigured) {
        return null;
      }
      final ctx = TenantHospitalContext.fromOnlineIdentifiers(
        hospitalId: user.hospitalId?.toString(),
        hospitalUuid: user.hospitalUuid,
        hospitalName: user.hospitalName,
      );
      return ctx?.hospitalKey;
    }
    return null;
  }

  void _assertStillActive(String expectedHospitalKey, int generation) {
    if (generation != _syncGeneration ||
        _resolveSessionHospitalKey() != expectedHospitalKey) {
      throw const _StaleTenantSyncAbort();
    }
  }

  Future<PatientSyncResult> synchronize() {
    final sessionState = _sessionState;
    if (sessionState.isRestoring) {
      return Future.value(const PatientSyncResult());
    }
    if (!_hasOnlineHospitalSession && !_hasStandardRemoteSession) {
      return Future.value(const PatientSyncResult());
    }
    final expectedHospitalKey = _resolveSessionHospitalKey();
    if (expectedHospitalKey == null ||
        !TenantScope.isScopedHospitalKey(expectedHospitalKey)) {
      return Future.value(const PatientSyncResult(
        blocked: true,
        error: 'A valid Hospital identity is required for Patient sync.',
      ));
    }

    // Patient list loading and receipt creation can request synchronization at
    // the same time. Reuse the in-flight run for this hospital instead of
    // returning an empty result that makes billing think the patient is still
    // pending while the first request is actually syncing it.
    final activeSync = _activeSync;
    if (activeSync != null && _runningHospitalKey == expectedHospitalKey) {
      return activeSync;
    }

    final future = _synchronizeForHospital(expectedHospitalKey);
    _activeSync = future;
    return future;
  }

  Future<PatientSyncResult> _synchronizeForHospital(
    String expectedHospitalKey,
  ) async {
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
          return PatientSyncResult(
            acknowledged: acknowledged,
            error:
                'Patient synchronization conflict: a duplicate local patient UUID was found. The local record has been retained and needs attention.',
          );
        }
        try {
          if (await _send(entry, expectedHospitalKey, generation)) {
            acknowledged++;
          } else {
            final state = await _sync.syncState(
              entry.patientUuid,
              hospitalKey: expectedHospitalKey,
            );
            return PatientSyncResult(
              acknowledged: acknowledged,
              error: state == 'CONFLICT'
                  ? 'Patient synchronization conflict: the server record or base version could not be matched. The local record has been retained and needs attention.'
                  : 'Patient synchronization did not complete. The local record has been retained.',
            );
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
          return await _handleHttpFailure(
            entry: entry,
            statusCode: error.statusCode,
            expectedHospitalKey: expectedHospitalKey,
            generation: generation,
            acknowledged: acknowledged,
          );
        } on BackendApiException catch (error) {
          return await _handleHttpFailure(
            entry: entry,
            statusCode: error.statusCode,
            message: error.message,
            expectedHospitalKey: expectedHospitalKey,
            generation: generation,
            acknowledged: acknowledged,
          );
        } on BackendConnectionException catch (error) {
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
            networkUnavailable: true,
            error:
                'Patient data remains saved on this device. Synchronization failed: $error',
          );
        } catch (error) {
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
            networkUnavailable: true,
            error:
                'Patient data remains saved on this device. Synchronization failed: $error',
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
    } on BackendConnectionException catch (error) {
      return PatientSyncResult(
        acknowledged: acknowledged,
        networkUnavailable: true,
        error:
            'Patient synchronization could not complete: $error. Local patient data has been retained.',
      );
    } catch (error) {
      return PatientSyncResult(
        acknowledged: acknowledged,
        error:
            'Patient synchronization could not complete: $error. Local patient data has been retained.',
      );
    } finally {
      if (_syncGeneration == generation) {
        _running = false;
        _runningHospitalKey = null;
        _activeSync = null;
      }
    }
  }

  Future<PatientSyncResult> _handleHttpFailure({
    required PatientSyncOutboxEntry entry,
    required int? statusCode,
    String? message,
    required String expectedHospitalKey,
    required int generation,
    required int acknowledged,
  }) async {
    _assertStillActive(expectedHospitalKey, generation);
    final blocked = statusCode == 401 || statusCode == 403;
    final conflict = statusCode == 409;
    await _sync.markFailure(
      entry: entry,
      state: blocked ? 'BLOCKED_AUTH' : (conflict ? 'CONFLICT' : 'PENDING'),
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
    return PatientSyncResult(
      acknowledged: acknowledged,
      error: conflict
          ? 'Patient synchronization conflict. Refresh the patient from the server and resolve the conflicting changes.'
          : (statusCode != null
              ? 'Patient synchronization failed (HTTP $statusCode). The patient remains saved locally and will be retried.'
              : (message ??
                  'Patient synchronization failed. The patient remains saved locally and will be retried.')),
    );
  }

  Future<bool> _send(
    PatientSyncOutboxEntry entry,
    String expectedHospitalKey,
    int generation,
  ) async {
    _assertStillActive(expectedHospitalKey, generation);
    final body = jsonDecode(entry.payload) as Map<String, dynamic>;
    final useOnlineSession = _hasOnlineHospitalSession;
    switch (entry.operation) {
      case 'CREATE':
        final result = useOnlineSession
            ? await _withToken(
                (token) => _api.create(token, body),
                expectedHospitalKey,
                generation,
              )
            : PatientServerRecord(
                _asResponseMap(
                  await _withBackendClient(
                    (api) => api.post(
                      '/api/v1/patients',
                      body: body,
                      idempotencyKey: entry.operationId,
                    ),
                    expectedHospitalKey,
                    generation,
                  ),
                ),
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
        final result = useOnlineSession
            ? await _withToken(
                (token) => _api.update(
                  token,
                  entry.patientUuid,
                  {...body, 'version': version},
                ),
                expectedHospitalKey,
                generation,
              )
            : PatientServerRecord(
                _asResponseMap(
                  await _withBackendClient(
                    (api) => api.put(
                      '/api/v1/patients/${entry.patientUuid}',
                      body: {...body, 'version': version},
                    ),
                    expectedHospitalKey,
                    generation,
                  ),
                ),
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
        final result = useOnlineSession
            ? await _withToken(
                (token) => _api.changeStatus(
                  token,
                  entry.patientUuid,
                  body['status'] as String,
                  version,
                ),
                expectedHospitalKey,
                generation,
              )
            : PatientServerRecord(
                _asResponseMap(
                  await _withBackendClient(
                    (api) => api.patch(
                      '/api/v1/patients/${entry.patientUuid}/status',
                      body: {
                        'status': body['status'] as String,
                        'version': version,
                      },
                    ),
                    expectedHospitalKey,
                    generation,
                  ),
                ),
              );
        _assertMatchingResponse(result.json, expectedHospitalKey);
        await _ack(entry, result, expectedHospitalKey, generation);
        return true;
      case 'ARCHIVE':
        if (useOnlineSession) {
          await _withToken(
            (token) => _api.archive(token, entry.patientUuid),
            expectedHospitalKey,
            generation,
          );
        } else {
          await _withBackendClient(
            (api) => api.delete('/api/v1/patients/${entry.patientUuid}'),
            expectedHospitalKey,
            generation,
          );
        }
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

  Future<T> _withBackendClient<T>(
    Future<T> Function(BackendApiClient api) request,
    String expectedHospitalKey,
    int generation,
  ) async {
    _assertStillActive(expectedHospitalKey, generation);
    final api = _backendApi;
    if (api == null || !api.isConfigured) {
      throw const BackendApiException(
        'Active Hospital session required.',
        statusCode: 401,
      );
    }
    final response = await request(api);
    _assertStillActive(expectedHospitalKey, generation);
    return response;
  }

  Map<String, dynamic> _asResponseMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const BackendApiException(
      'The Patient server returned an invalid response.',
    );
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
    final useOnlineSession = _hasOnlineHospitalSession;
    while (page < totalPages) {
      _assertStillActive(expectedHospitalKey, generation);
      final result = useOnlineSession
          ? await _withToken(
              (token) => _api.list(token, page: page),
              expectedHospitalKey,
              generation,
            )
          : _asResponseMap(
              await _withBackendClient(
                (api) => api.get(
                  '/api/v1/patients',
                  query: {'page': '$page', 'size': '100'},
                ),
                expectedHospitalKey,
                generation,
              ),
            );
      if (!TenantScope.snapshotMatchesHospitalKey(
          result, expectedHospitalKey)) {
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
        } else if (row is Map) {
          await _sync.applyRemoteSnapshot(
            Map<String, dynamic>.from(row),
            hospitalKey: expectedHospitalKey,
          );
        }
      }
      totalPages = (result['totalPages'] as num?)?.toInt() ?? 1;
      page++;
    }
  }
}
