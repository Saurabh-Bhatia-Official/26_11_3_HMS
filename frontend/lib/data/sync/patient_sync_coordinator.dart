import 'dart:convert';

import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/database/daos/patient_sync_dao.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';
import 'package:hospital_management/data/remote/patient_api_client.dart';

class PatientSyncResult {
  const PatientSyncResult({
    this.acknowledged = 0,
    this.blocked = false,
    this.error,
  });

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

/// Drains only the active hospital's durable local outbox.
/// Local patient records are retained until server acknowledgement.
class PatientSyncCoordinator {
  PatientSyncCoordinator(this._db, this._api, this._session);

  final AppDatabase _db;
  final PatientApiClient _api;
  final OnlineHospitalSessionNotifier _session;

  bool _running = false;

  PatientSyncDao get _sync => _db.patientSyncDao;

  int? _activeHospitalId() {
    final session = _session.currentState;

    if (!session.isAuthenticated) return null;

    final profile = session.hospital;
    final user = session.user;

    final profileUuid = profile?.hospitalUuid;
    final userUuid = user?.hospitalUuid;

    if (profileUuid != null && userUuid != null && profileUuid != userUuid) {
      return null;
    }

    final profileId = int.tryParse(profile?.hospitalId ?? '');
    final userId = int.tryParse(user?.hospitalId ?? '');

    if (profileId != null && userId != null && profileId != userId) {
      return null;
    }

    final hospitalId = profileId ?? userId;
    if (hospitalId == null || hospitalId <= 0) return null;

    return hospitalId;
  }

  void _ensureHospitalSession(int expectedHospitalId) {
    if (!_session.currentState.isAuthenticated) {
      throw const PatientSyncBlockedException(
        'An authenticated Hospital session is required to sync.',
      );
    }

    final currentHospitalId = _activeHospitalId();

    if (currentHospitalId == null) {
      throw const PatientSyncBlockedException(
        'The active Hospital ID is missing or invalid. Sync has been stopped.',
      );
    }

    if (currentHospitalId != expectedHospitalId) {
      throw const PatientSyncBlockedException(
        'The active Hospital changed. Sync has been stopped to protect patient data.',
      );
    }
  }

  Future<PatientSyncResult> synchronize() async {
    if (_running) return const PatientSyncResult();

    final hospitalId = _activeHospitalId();

    if (hospitalId == null) {
      return const PatientSyncResult(
        blocked: true,
        error:
            'A valid authenticated Hospital ID is required before patient sync.',
      );
    }

    if (!_session.currentState.isAuthenticated) {
      return const PatientSyncResult(
        blocked: true,
        error: 'An active Hospital session is required.',
      );
    }

    _running = true;
    var acknowledged = 0;

    try {
      _ensureHospitalSession(hospitalId);

      await _sync.requeueAuthorizationBlocked(
        hospitalId: hospitalId,
      );

      _ensureHospitalSession(hospitalId);

      final entries = await _sync.pending(
        hospitalId: hospitalId,
      );

      _ensureHospitalSession(hospitalId);

      for (final entry in entries) {
        _ensureHospitalSession(hospitalId);

        if (entry.hospitalId != hospitalId) {
          return PatientSyncResult(
            acknowledged: acknowledged,
            blocked: true,
            error: 'A patient sync entry belongs to another Hospital.',
          );
        }

        if (await _sync.hasDuplicateLocalUuid(
          entry.patientUuid,
          hospitalId: hospitalId,
        )) {
          _ensureHospitalSession(hospitalId);

          await _sync.markFailure(
            entry: entry,
            state: 'CONFLICT',
            errorCode: 'DUPLICATE_LOCAL_UUID',
            updatedAt: DateTime.now().toIso8601String(),
          );
          continue;
        }

        try {
          if (await _send(entry, hospitalId)) {
            acknowledged++;
          }
        } on PatientSyncBlockedException catch (error) {
          return PatientSyncResult(
            acknowledged: acknowledged,
            blocked: true,
            error: error.message,
          );
        } on HospitalApiException catch (error) {
          _ensureHospitalSession(hospitalId);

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
          _ensureHospitalSession(hospitalId);

          await _sync.markFailure(
            entry: entry,
            state: 'PENDING',
            errorCode: 'NETWORK_UNAVAILABLE',
            updatedAt: DateTime.now().toIso8601String(),
          );

          return PatientSyncResult(
            acknowledged: acknowledged,
            error:
                'Patient data remains saved on this device and will retry when online.',
          );
        }
      }

      _ensureHospitalSession(hospitalId);

      try {
        await _pullServerPatients(hospitalId: hospitalId);
      } on PatientSyncBlockedException catch (error) {
        return PatientSyncResult(
          acknowledged: acknowledged,
          blocked: true,
          error: error.message,
        );
      } catch (_) {
        _ensureHospitalSession(hospitalId);
        return PatientSyncResult(
          acknowledged: acknowledged,
          error:
              'Patient uploads completed, but downloading server updates failed.',
        );
      }

      _ensureHospitalSession(hospitalId);
      return PatientSyncResult(acknowledged: acknowledged);
    } on PatientSyncBlockedException catch (error) {
      return PatientSyncResult(
        acknowledged: acknowledged,
        blocked: true,
        error: error.message,
      );
    } finally {
      _running = false;
    }
  }

  Future<bool> _send(
    PatientSyncOutboxEntry entry,
    int hospitalId,
  ) async {
    if (entry.hospitalId != hospitalId) {
      throw const PatientSyncBlockedException(
        'Hospital mismatch detected. Patient sync was stopped.',
      );
    }

    _ensureHospitalSession(hospitalId);

    final body = jsonDecode(entry.payload) as Map<String, dynamic>;

    switch (entry.operation) {
      case 'CREATE':
        final result = await _withToken(
          hospitalId,
          (token) => _api.create(token, body),
        );

        await _ack(entry, result, hospitalId);
        return true;

      case 'UPDATE':
        final version = await _sync.serverVersion(
              entry.patientUuid,
              hospitalId: hospitalId,
            ) ??
            entry.baseVersion;

        _ensureHospitalSession(hospitalId);

        if (version == null) {
          await _sync.markFailure(
            entry: entry,
            state: 'CONFLICT',
            errorCode: 'SERVER_BASE_MISSING',
            updatedAt: DateTime.now().toIso8601String(),
          );
          return false;
        }

        final result = await _withToken(
          hospitalId,
          (token) => _api.update(
            token,
            entry.patientUuid,
            {...body, 'version': version},
          ),
        );

        await _ack(entry, result, hospitalId);
        return true;

      case 'STATUS':
        final version = await _sync.serverVersion(
              entry.patientUuid,
              hospitalId: hospitalId,
            ) ??
            entry.baseVersion;

        _ensureHospitalSession(hospitalId);

        if (version == null) {
          await _sync.markFailure(
            entry: entry,
            state: 'CONFLICT',
            errorCode: 'SERVER_BASE_MISSING',
            updatedAt: DateTime.now().toIso8601String(),
          );
          return false;
        }

        final result = await _withToken(
          hospitalId,
          (token) => _api.changeStatus(
            token,
            entry.patientUuid,
            body['status'] as String,
            version,
          ),
        );

        await _ack(entry, result, hospitalId);
        return true;

      case 'ARCHIVE':
        await _withToken(
          hospitalId,
          (token) => _api.archive(token, entry.patientUuid),
        );

        _ensureHospitalSession(hospitalId);

        await _sync.acknowledgeArchive(
          operationId: entry.operationId,
          patientUuid: entry.patientUuid,
          hospitalId: hospitalId,
        );

        return true;

      default:
        _ensureHospitalSession(hospitalId);

        await _sync.markFailure(
          entry: entry,
          state: 'CONFLICT',
          errorCode: 'UNSUPPORTED_OPERATION',
          updatedAt: DateTime.now().toIso8601String(),
        );
        return false;
    }
  }

  Future<T> _withToken<T>(
    int hospitalId,
    Future<T> Function(String token) request,
  ) async {
    _ensureHospitalSession(hospitalId);

    final token = await _session.accessTokenForApi();

    _ensureHospitalSession(hospitalId);

    if (token == null) {
      throw const HospitalApiException(
        'Active Hospital session required.',
        statusCode: 401,
      );
    }

    try {
      _ensureHospitalSession(hospitalId);
      final result = await request(token);

      _ensureHospitalSession(hospitalId);
      return result;
    } on HospitalApiException catch (error) {
      if (error.statusCode != 401) rethrow;

      _ensureHospitalSession(hospitalId);

      final refreshedToken = await _session.refreshAccessTokenForApi();

      _ensureHospitalSession(hospitalId);

      if (refreshedToken == null) rethrow;

      final result = await request(refreshedToken);
      _ensureHospitalSession(hospitalId);
      return result;
    }
  }

  Future<void> _ack(
    PatientSyncOutboxEntry entry,
    PatientServerRecord response,
    int hospitalId,
  ) async {
    _ensureHospitalSession(hospitalId);

    if (entry.hospitalId != hospitalId) {
      throw const PatientSyncBlockedException(
        'Hospital mismatch detected before acknowledging patient sync.',
      );
    }

    await _sync.acknowledge(
      operationId: entry.operationId,
      patientUuid: entry.patientUuid,
      serverPatientId: response.id,
      canonicalUhid: response.uhid,
      serverVersion: response.version,
      serverStatus: response.status,
      updatedAt: DateTime.now().toIso8601String(),
      hospitalId: hospitalId,
    );
  }

  Future<void> _pullServerPatients({
    required int hospitalId,
  }) async {
    var page = 0;
    var totalPages = 1;

    while (page < totalPages) {
      _ensureHospitalSession(hospitalId);

      final result = await _withToken(
        hospitalId,
        (token) => _api.list(token, page: page),
      );

      _ensureHospitalSession(hospitalId);

      final rows = result['items'];

      if (rows is! List) {
        throw const FormatException('Invalid Patient page');
      }

      for (final row in rows) {
        _ensureHospitalSession(hospitalId);

        if (row is Map<String, dynamic>) {
          await _sync.applyRemoteSnapshot(
            row,
            hospitalId: hospitalId,
          );
        }
      }

      _ensureHospitalSession(hospitalId);
      totalPages = (result['totalPages'] as num?)?.toInt() ?? 1;
      page++;
    }
  }
}
