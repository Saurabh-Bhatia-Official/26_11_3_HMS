import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';
import 'package:hospital_management/data/sync/patient_sync_coordinator.dart';
import 'package:hospital_management/features/patients/patients_provider.dart';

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
  bool get isClean => pendingCount == 0 && failedCount == 0 && !hasIssues;
}

class HmsSyncService {
  HmsSyncService(
    this._database,
    this._api, {
    this.isAuthenticated = false,
    this.isHospitalScoped = false,
    String? hospitalKey,
    String? Function()? activeHospitalKeyResolver,
    Future<void> Function()? beforeSyncPending,
    Future<PatientSyncResult> Function()? syncPatients,
  })  : _explicitHospitalKey = hospitalKey,
        _activeHospitalKeyResolver = activeHospitalKeyResolver,
        _beforeSyncPending = beforeSyncPending,
        _syncPatients = syncPatients;

  static final Set<String> _activeSyncHospitalKeys = <String>{};
  static final Set<String> _activeSyncAllHospitalKeys = <String>{};
  final Map<String, int> _consecutiveFailuresByHospital = <String, int>{};
  final Map<String, DateTime> _nextRetryAtByHospital = <String, DateTime>{};

  final AppDatabase _database;
  final BackendApiClient _api;
  final String? _explicitHospitalKey;
  final String? Function()? _activeHospitalKeyResolver;
  final Future<void> Function()? _beforeSyncPending;
  final Future<PatientSyncResult> Function()? _syncPatients;
  VoidCallback? onSyncFinished;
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
    if (key != null) {
      return _activeSyncHospitalKeys.contains(key) ||
          _activeSyncAllHospitalKeys.contains(key);
    }
    return _activeSyncHospitalKeys.isNotEmpty ||
        _activeSyncAllHospitalKeys.isNotEmpty;
  }

  bool _isInBackoff(String hospitalKey) {
    final retryAt = _nextRetryAtByHospital[hospitalKey];
    if (retryAt == null) return false;
    return DateTime.now().isBefore(retryAt);
  }

  void _recordSyncOutcome(String hospitalKey, List<String> errors) {
    if (errors.isEmpty) {
      _consecutiveFailuresByHospital.remove(hospitalKey);
      _nextRetryAtByHospital.remove(hospitalKey);
      return;
    }
    final nextCount = (_consecutiveFailuresByHospital[hospitalKey] ?? 0) + 1;
    _consecutiveFailuresByHospital[hospitalKey] = nextCount;
    final delaySeconds =
        (15 * (1 << (nextCount - 1).clamp(0, 3))).clamp(15, 120);
    _nextRetryAtByHospital[hospitalKey] =
        DateTime.now().add(Duration(seconds: delaySeconds));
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

    // The sync badge represents both durable outboxes. A green status must
    // never hide patient operations waiting in patient_sync_outbox.
    final hmsPending = await _database.hmsDao.getPendingSyncCount(
      hospitalKey: hospitalKey,
    );
    final hmsFailed = await _database.hmsDao.getFailedSyncCount(
      hospitalKey: hospitalKey,
    );
    final patientPending = await _database.patientSyncDao
        .countPendingOutbox(hospitalKey: hospitalKey);
    final patientFailed = await _database.patientSyncDao
        .countFailedOutbox(hospitalKey: hospitalKey);
    final lastSync = await _database.getSetting(
      'last_synced_at',
      hospitalKey: hospitalKey,
    );
    final lastErr = await _database.getSetting(
      'last_sync_error',
      hospitalKey: hospitalKey,
    );

    if (!_isStillActiveHospital(hospitalKey)) {
      throw const TenantContextException(
        'Hospital changed while reading synchronization status.',
      );
    }

    final pending = hmsPending + patientPending;
    final failed = hmsFailed + patientFailed;

    String? backendPrimaryDb;
    String? backendPeerDb;
    bool backendPeerConnected = false;
    if (_api.isConfigured && isAuthenticated) {
      try {
        final remoteStatus = await _api.syncStatus();
        if (!_isStillActiveHospital(hospitalKey)) {
          throw const TenantContextException(
            'Hospital changed while fetching backend synchronization status.',
          );
        }
        if (remoteStatus != null) {
          backendPrimaryDb = remoteStatus['primaryDatabase']?.toString();
          backendPeerDb = remoteStatus['peerDatabase']?.toString();
          backendPeerConnected = remoteStatus['peerConnected'] == true;
        }
      } on TenantContextException {
        rethrow;
      } catch (_) {
        // Keep local sync status readable even when backend status probe fails.
      }
    }

    return SyncStatusInfo(
      isSyncing: _activeSyncHospitalKeys.contains(hospitalKey) ||
          _activeSyncAllHospitalKeys.contains(hospitalKey),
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
    // An explicit sync run should probe connectivity fresh rather than
    // inheriting an earlier short-lived offline cooldown.
    _api.resetReachability();
    try {
      final errors = <String>[];
      final syncPatients = _syncPatients;
      if (syncPatients != null) {
        try {
          final result = await syncPatients();
          if (result.error != null && result.error!.trim().isNotEmpty) {
            errors.add(result.error!.trim());
          }
        } catch (e) {
          errors.add(e.toString());
        }
        if (!_isStillActiveHospital(hospitalKey)) return const [];
      }
      final beforeSyncPending = _beforeSyncPending;
      if (beforeSyncPending != null) {
        try {
          await beforeSyncPending();
        } catch (e) {
          errors.add(e.toString());
        }
        if (!_isStillActiveHospital(hospitalKey)) return const [];
      }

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
      for (final operation in operations) {
        if (!_isStillActiveHospital(hospitalKey)) break;
        final operationId = operation['operation_id'] as String;
        try {
          final method = (operation['method'] as String).toUpperCase();
          var path = operation['path'] as String;
          Object? payload =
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
          // An OPD visit linked to an appointment must not reach the backend
          // until the latest locally queued appointment-status mutation has
          // been acknowledged. A failed/pending status update remains a hard
          // dependency; the visit stays pending for a later retry.
          if (resourceType == 'visit' && payload is Map) {
            final appointmentUuid = payload['appointmentUuid']?.toString();
            if (appointmentUuid != null && appointmentUuid.isNotEmpty) {
              final hasUncompletedStatusSync =
                  await _database.hmsDao.hasUncompletedAppointmentStatusSync(
                appointmentUuid,
                hospitalKey: hospitalKey,
              );
              if (hasUncompletedStatusSync) continue;
            }
          }

          if (resourceType == 'admission' && payload is Map) {
            final visitUuid = payload['visitUuid']?.toString();
            if (visitUuid != null) {
              final dependency = await _database.hmsDao.getSyncOperationStatus(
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
            if (dependency != null && dependency != 'completed') continue;
          }
          if (const {'ipd-nursing-note', 'ipd-treatment', 'ipd-discharge'}
              .contains(resourceType)) {
            final admissionUuid = _admissionUuidFromPath(path);
            if (admissionUuid != null) {
              final dependency = await _database.hmsDao.getSyncOperationStatus(
                admissionUuid,
                hospitalKey: hospitalKey,
              );
              if (dependency != null && dependency != 'completed') continue;
            }
          }

          // Resource-specific pre-send ID resolution and payload normalization.
          int? localWardIdForCreate;
          int? localRoomIdForCreate;
          int? localBedIdForCreate;
          int? localAppointmentIdForCreate;
          String? localLabOrderNoForCreate;
          String? localInvoiceNoForCreate;
          int? initialPaidPaiseForInvoice;
          String? initialPaymentModeForInvoice;
          String? paymentIdempotencyKeyForInvoice;
          List<Map<String, dynamic>>? pendingLabParams;

          if (resourceType == 'ward-create' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            localWardIdForCreate = (map.remove('localWardId') as num?)?.toInt();
            map.remove('uuid');
            payload = map;
          } else if ((resourceType == 'ward-update' ||
                  resourceType == 'ward-status') &&
              payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            var serverWardId = (map['serverWardId'] as num?)?.toInt();
            final localWardId = (map['localWardId'] as num?)?.toInt();
            if ((serverWardId == null || serverWardId <= 0) &&
                localWardId != null &&
                localWardId > 0) {
              final w = await _database.hmsDao
                  .getWardById(localWardId, hospitalKey: hospitalKey);
              serverWardId = w?.serverId;
            }
            if (serverWardId == null || serverWardId <= 0) {
              // Parent ward creation has not synced yet; keep pending.
              continue;
            }
            if (resourceType == 'ward-update') {
              path = '/api/v1/facilities/wards/$serverWardId';
              payload = {
                'name': map['name'],
                'wardCode': map['wardCode'],
                'description': map['description'],
              };
            } else {
              path = '/api/v1/facilities/wards/$serverWardId/status';
              payload = {'active': map['active'] == true};
            }
          } else if (resourceType == 'room-create' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            localRoomIdForCreate = (map['localRoomId'] as num?)?.toInt();
            var serverWardId = (map['serverWardId'] as num?)?.toInt();
            final localWardId = (map['localWardId'] as num?)?.toInt();
            if ((serverWardId == null || serverWardId <= 0) &&
                localWardId != null &&
                localWardId > 0) {
              final w = await _database.hmsDao
                  .getWardById(localWardId, hospitalKey: hospitalKey);
              serverWardId = w?.serverId;
            }
            if (serverWardId == null || serverWardId <= 0) {
              // Wait for parent ward to sync first.
              continue;
            }
            payload = {
              'wardId': serverWardId,
              'roomNumber': map['roomNumber'],
              'roomType': map['roomType'],
              'floor': map['floor'],
              'description': map['description'],
            };
          } else if ((resourceType == 'room-update' ||
                  resourceType == 'room-status') &&
              payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            var serverRoomId = (map['serverRoomId'] as num?)?.toInt();
            final localRoomId = (map['localRoomId'] as num?)?.toInt();
            if ((serverRoomId == null || serverRoomId <= 0) &&
                localRoomId != null &&
                localRoomId > 0) {
              final r = await _database.hmsDao
                  .getRoomById(localRoomId, hospitalKey: hospitalKey);
              serverRoomId = r?.serverId;
            }
            if (serverRoomId == null || serverRoomId <= 0) {
              continue;
            }
            if (resourceType == 'room-update') {
              var serverWardId = (map['serverWardId'] as num?)?.toInt();
              final localWardId = (map['localWardId'] as num?)?.toInt();
              if ((serverWardId == null || serverWardId <= 0) &&
                  localWardId != null &&
                  localWardId > 0) {
                final w = await _database.hmsDao
                    .getWardById(localWardId, hospitalKey: hospitalKey);
                serverWardId = w?.serverId;
              }
              if (serverWardId == null || serverWardId <= 0) {
                continue;
              }
              path = '/api/v1/facilities/rooms/$serverRoomId';
              payload = {
                'wardId': serverWardId,
                'roomNumber': map['roomNumber'],
                'roomType': map['roomType'],
                'floor': map['floor'],
                'description': map['description'],
              };
            } else {
              path = '/api/v1/facilities/rooms/$serverRoomId/status';
              payload = {'active': map['active'] == true};
            }
          } else if (resourceType == 'bed-create' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            localBedIdForCreate = (map.remove('localBedId') as num?)?.toInt();
            final localRoomId = (map.remove('localRoomId') as num?)?.toInt();
            map.remove('localWardId');
            map.remove('roomNo');
            if (localRoomId != null && localRoomId > 0) {
              final room = await _database.hmsDao
                  .getRoomById(localRoomId, hospitalKey: hospitalKey);
              if (room != null) {
                final serverRoomId = room.serverId;
                if (serverRoomId == null || serverRoomId <= 0) {
                  // Parent room has not synced yet; keep bed pending.
                  continue;
                }
                map['roomId'] = serverRoomId;
              }
            }
            payload = map;
          } else if (resourceType == 'bed-update' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            final localRoomId = (map.remove('localRoomId') as num?)?.toInt();
            map.remove('localWardId');
            map.remove('roomNo');
            if (localRoomId != null && localRoomId > 0) {
              final room = await _database.hmsDao
                  .getRoomById(localRoomId, hospitalKey: hospitalKey);
              if (room != null) {
                final serverRoomId = room.serverId;
                if (serverRoomId == null || serverRoomId <= 0) {
                  continue;
                }
                map['roomId'] = serverRoomId;
              }
            }
            payload = map;
          } else if (resourceType == 'bed-status' &&
              path == '/api/v1/facilities/beds/resolve/status' &&
              payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            final bedId = await _resolveServerBedId(
              hospitalKey: hospitalKey,
              bedId: (map['bedId'] as num?)?.toInt(),
              roomId: (map['roomId'] as num?)?.toInt(),
              roomNo: map['roomNo']?.toString(),
              bedNo: map['bedNo']?.toString() ?? '',
            );
            path = '/api/v1/facilities/beds/$bedId/status';
            payload = {'status': map['status']};
          } else if (resourceType == 'bed-status' && payload is Map) {
            payload = {'status': payload['status']};
          } else if (resourceType == 'appointment' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            localAppointmentIdForCreate =
                (map['localAppointmentId'] as num?)?.toInt();
            var patientUuid = map['patientUuid']?.toString() ?? '';
            final uhid = map['uhid']?.toString() ?? '';
            if (patientUuid.isEmpty && uhid.isNotEmpty) {
              final p = await _database.patientsDao
                  .findPatientByUhid(uhid, hospitalKey: hospitalKey);
              patientUuid = p?.uuid ?? '';
            }
            if (patientUuid.isEmpty) {
              throw const BackendApiException(
                'Patient must be registered before synchronizing this appointment.',
              );
            }
            var doctorUuid = map['doctorUuid']?.toString() ?? '';
            final doctorName = map['doctorName']?.toString() ?? '';
            if (doctorUuid.isEmpty && doctorName.isNotEmpty) {
              doctorUuid = await _resolveDoctorUuid(
                    hospitalKey: hospitalKey,
                    doctorName: doctorName,
                    department: map['department']?.toString() ?? '',
                  ) ??
                  '';
            }
            if (doctorUuid.isEmpty) {
              throw const BackendApiException(
                'Assigned doctor profile could not be resolved on the server.',
              );
            }
            payload = {
              'doctorUuid': doctorUuid,
              'patientUuid': patientUuid,
              'startsAt': map['startsAt'],
              'appointmentType': map['appointmentType'],
              'reason': map['reason'],
              'notes': map['notes'],
            };
          } else if (resourceType == 'lab-order' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            localLabOrderNoForCreate = map['orderNo']?.toString();
            final serverPatientId = await _resolveServerPatientId(
              hospitalKey: hospitalKey,
              fallbackId: (map['patientId'] as num?)?.toInt(),
              patientUuid: map['patientUuid']?.toString(),
              uhid: map['uhid']?.toString(),
            );
            if (serverPatientId == null) {
              // Patient is still pending sync; defer this lab order instead of failing.
              continue;
            }
            var testId = (map['testId'] as num?)?.toInt() ?? 0;
            if (testId <= 0) {
              testId = await _resolveLabTestId(
                    hospitalKey: hospitalKey,
                    testName: map['testName']?.toString() ?? '',
                  ) ??
                  0;
            }
            if (testId <= 0) {
              throw BackendApiException(
                'Lab test "${map['testName']}" is not configured on the backend.',
              );
            }
            payload = {
              'uuid': map['uuid'],
              'patientId': serverPatientId,
              'patientName': map['patientName'],
              'uhid': map['uhid'],
              'testId': testId,
              'priority': map['priority'] ?? 'routine',
              'notes': map['notes'] ?? '',
            };
          } else if (const {'lab-collect', 'lab-start', 'lab-results'}
                  .contains(resourceType) &&
              payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            var serverId = (map['serverId'] as num?)?.toInt() ?? 0;
            final orderNo = map['orderNo']?.toString() ?? '';
            if (serverId <= 0 && orderNo.isNotEmpty) {
              final rows = await _database.customSelect(
                'SELECT server_id FROM lab_orders WHERE order_no = ? AND hospital_key = ? LIMIT 1',
                variables: [
                  Variable<String>(orderNo),
                  Variable<String>(hospitalKey),
                ],
              ).get();
              if (rows.isNotEmpty) {
                serverId = (rows.first.data['server_id'] as num?)?.toInt() ?? 0;
              }
            }
            if (serverId <= 0) {
              throw const BackendApiException(
                'Lab order must be synced with the server before updating status/results.',
              );
            }
            if (resourceType == 'lab-collect') {
              path = '/api/lab/orders/$serverId/collect';
              payload = null;
            } else if (resourceType == 'lab-start') {
              path = '/api/lab/orders/$serverId/start';
              payload = null;
            } else {
              path = '/api/lab/orders/$serverId/results';
              final rawParams = (map['parameters'] as List?)
                      ?.whereType<Map>()
                      .map((e) => Map<String, dynamic>.from(e))
                      .toList() ??
                  const <Map<String, dynamic>>[];
              pendingLabParams = rawParams;
              await _ensureLabOrderReadyForResults(serverId);
              payload = {
                'results': rawParams
                    .map((p) => {
                          'parameterName': p['param']?.toString() ?? '',
                          'value': p['val']?.toString() ?? '',
                          'unit': p['unit']?.toString() ?? '',
                          'referenceRange':
                              (p['refLow'] != null && p['refHigh'] != null)
                                  ? '${p['refLow']} - ${p['refHigh']}'
                                  : (p['ref']?.toString() ?? ''),
                          'abnormalFlag': _labAbnormalFlag(p),
                        })
                    .toList(),
              };
            }
          } else if (resourceType == 'invoice' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            localInvoiceNoForCreate = map['invoiceNo']?.toString();
            initialPaidPaiseForInvoice =
                (map['initialPaidPaise'] as num?)?.toInt();
            initialPaymentModeForInvoice =
                map['initialPaymentMode']?.toString() ?? 'Cash';
            paymentIdempotencyKeyForInvoice =
                map['paymentIdempotencyKey']?.toString();
            final serverPatientId = await _resolveServerPatientId(
              hospitalKey: hospitalKey,
              fallbackId: (map['patientId'] as num?)?.toInt(),
              patientUuid: map['patientUuid']?.toString(),
              uhid: map['uhid']?.toString(),
            );
            if (serverPatientId == null) {
              // Patient is still pending sync; defer this invoice instead of failing.
              continue;
            }
            payload = {
              'uuid': map['uuid'],
              'patientId': serverPatientId,
              'patientName': map['patientName'],
              'uhid': map['uhid'],
              'invoiceType': map['invoiceType'] ?? 'opd',
              'discountPaise': map['discountPaise'] ?? 0,
              'discountReason': map['discountReason'],
              'notes': map['notes'],
              'items': map['items'],
            };
          } else if (resourceType == 'payment' && payload is Map) {
            final map = Map<String, dynamic>.from(payload);
            var serverId = (map['serverId'] as num?)?.toInt() ?? 0;
            final invoiceNo = map['invoiceNo']?.toString() ?? '';
            if (serverId <= 0 && invoiceNo.isNotEmpty) {
              final rows = await _database.customSelect(
                'SELECT server_id FROM invoices WHERE invoice_no = ? AND hospital_key = ? LIMIT 1',
                variables: [
                  Variable<String>(invoiceNo),
                  Variable<String>(hospitalKey),
                ],
              ).get();
              if (rows.isNotEmpty) {
                serverId = (rows.first.data['server_id'] as num?)?.toInt() ?? 0;
              }
            }
            if (serverId <= 0) {
              throw const BackendApiException(
                'Invoice must be synced before recording remote payments.',
              );
            }
            path = '/api/billing/invoices/$serverId/payments';
            payload = {
              'paymentMode': map['paymentMode'] ?? 'Cash',
              'amountPaise': map['amountPaise'],
              'idempotencyKey': map['idempotencyKey'] ?? operationId,
            };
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
              resourceType == 'ward-create' &&
              localWardIdForCreate != null &&
              response is Map &&
              response['id'] is num) {
            await _database.hmsDao.saveWardServerMapping(
              localWardId: localWardIdForCreate,
              serverWardId: (response['id'] as num).toInt(),
              uuid: response['uuid']?.toString(),
              hospitalKey: hospitalKey,
            );
          }
          if (method == 'POST' &&
              resourceType == 'room-create' &&
              localRoomIdForCreate != null &&
              response is Map &&
              response['id'] is num) {
            await _database.hmsDao.saveRoomServerMapping(
              localRoomId: localRoomIdForCreate,
              serverRoomId: (response['id'] as num).toInt(),
              serverWardId: (response['wardId'] as num?)?.toInt(),
              uuid: response['uuid']?.toString(),
              hospitalKey: hospitalKey,
            );
          }
          if (method == 'POST' &&
              resourceType == 'bed-create' &&
              localBedIdForCreate != null &&
              response is Map &&
              response['id'] is num) {
            await _database.customUpdate(
              'UPDATE beds SET server_id = ? WHERE id = ? AND hospital_key = ?',
              variables: [
                Variable<int>((response['id'] as num).toInt()),
                Variable<int>(localBedIdForCreate),
                Variable<String>(hospitalKey),
              ],
            );
          }
          if (method == 'POST' &&
              resourceType == 'appointment' &&
              localAppointmentIdForCreate != null &&
              response is Map &&
              response['appointmentUuid'] is String) {
            await _database.hmsDao.saveAppointmentUuid(
              localAppointmentIdForCreate,
              response['appointmentUuid'] as String,
              hospitalKey: hospitalKey,
            );
          }
          if (method == 'POST' &&
              resourceType == 'lab-order' &&
              localLabOrderNoForCreate != null &&
              response is Map &&
              response['id'] is num) {
            await _database.hmsDao.saveLabOrderServerMapping(
              localOrderNo: localLabOrderNoForCreate,
              serverId: (response['id'] as num).toInt(),
              serverOrderNo:
                  response['orderNo']?.toString() ?? localLabOrderNoForCreate,
              serverUuid: response['uuid']?.toString(),
              hospitalKey: hospitalKey,
            );
          }
          if (method == 'POST' &&
              resourceType == 'invoice' &&
              localInvoiceNoForCreate != null &&
              response is Map &&
              response['id'] is num) {
            final serverInvoiceId = (response['id'] as num).toInt();
            await _database.hmsDao.saveInvoiceServerMapping(
              localInvoiceNo: localInvoiceNoForCreate,
              serverId: serverInvoiceId,
              serverInvoiceNo:
                  response['invoiceNo']?.toString() ?? localInvoiceNoForCreate,
              hospitalKey: hospitalKey,
            );
            if ((initialPaidPaiseForInvoice ?? 0) > 0 &&
                paymentIdempotencyKeyForInvoice != null) {
              await _api.post(
                '/api/billing/invoices/$serverInvoiceId/payments',
                idempotencyKey: paymentIdempotencyKeyForInvoice,
                body: {
                  'paymentMode': initialPaymentModeForInvoice ?? 'Cash',
                  'amountPaise': initialPaidPaiseForInvoice,
                  'idempotencyKey': paymentIdempotencyKeyForInvoice,
                },
              );
            }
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
          if (resourceType == 'lab-results' && pendingLabParams != null) {
            // Best-effort confirmation only; response was 2xx.
            pendingLabParams.clear();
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
          // A conflict is not proof that this queued mutation was applied.
          // Keep it visible as failed until a resource-specific reconciliation
          // confirms that the server record matches this operation.
          final failureMessage = error.statusCode == 409
              ? 'Sync conflict for $operationId: ${error.message}. '
                  'The operation was not marked complete; reconcile it before retrying.'
              : error.message;
          await _database.hmsDao.markSyncOperationFailed(
            operationId,
            failureMessage,
            hospitalKey: hospitalKey,
          );
          errors.add(failureMessage);
          await _database.saveSetting(
            'last_sync_error',
            failureMessage,
            hospitalKey: hospitalKey,
          );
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

      if (_isStillActiveHospital(hospitalKey)) {
        final remainingPatientPending = await _database.patientSyncDao
            .countPendingOutbox(hospitalKey: hospitalKey);
        final remainingPatientFailed = await _database.patientSyncDao
            .countFailedOutbox(hospitalKey: hospitalKey);
        final remainingHmsPending = await _database.hmsDao
            .getPendingSyncCount(hospitalKey: hospitalKey);
        final remainingHmsFailed =
            await _database.hmsDao.getFailedSyncCount(hospitalKey: hospitalKey);

        if (errors.isEmpty &&
            (remainingPatientPending > 0 ||
                remainingPatientFailed > 0 ||
                remainingHmsPending > 0 ||
                remainingHmsFailed > 0)) {
          errors.add(
            'Pending local mutations remain unsynchronized '
            '(pending: ${remainingPatientPending + remainingHmsPending}, '
            'failed: ${remainingPatientFailed + remainingHmsFailed}).',
          );
        }

        if (errors.isEmpty) {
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
        } else {
          await _database.saveSetting(
            'last_sync_error',
            errors.join('\n'),
            hospitalKey: hospitalKey,
          );
        }
      }
      return errors;
    } finally {
      _activeSyncHospitalKeys.remove(hospitalKey);
    }
  }

  static int _syncPriority(String resourceType) => switch (resourceType) {
        'patient' => 0,
        'staff' || 'staff-update' || 'staff-delete' => 1,
        'ward-create' || 'ward-update' || 'ward-status' => 2,
        'room-create' || 'room-update' || 'room-status' => 3,
        'bed-create' || 'bed-update' || 'bed-status' => 4,
        'appointment' ||
        'appointment-reschedule' ||
        // Status mutations must follow appointment creation/rescheduling.
        'appointment-status' =>
          5,
        'visit' => 6,
        'consultation' || 'vitals' => 7,
        'visit-status' => 8,
        'admission' => 9,
        'ipd-cancel' => 10,
        'ipd-nursing-note' || 'ipd-treatment' || 'ipd-discharge' => 11,
        'lab-order' || 'lab-collect' || 'lab-start' || 'lab-results' => 12,
        'pharmacy-medicine' ||
        'pharmacy-receive' ||
        'pharmacy-adjust' ||
        'pharmacy-dispense' =>
          13,
        'invoice' => 14,
        'payment' => 15,
        _ => 16,
      };

  static String? _admissionUuidFromPath(String path) {
    final match = RegExp(r'^/api/ipd/admissions/([^/]+)/').firstMatch(path);
    return match?.group(1);
  }

  Future<int> _resolveServerBedId({
    required String hospitalKey,
    int? bedId,
    int? roomId,
    String? roomNo,
    required String bedNo,
  }) async {
    if (bedId != null && bedId > 0) return bedId;
    final rows = await _database.customSelect(
      'SELECT server_id FROM beds WHERE hospital_key = ? AND bed_no = ? '
      'AND ((? IS NOT NULL AND room_id = ?) OR (? IS NOT NULL AND room_no = ?)) LIMIT 1',
      variables: [
        Variable<String>(hospitalKey),
        Variable<String>(bedNo),
        roomId != null ? Variable<int>(roomId) : const Variable<int>(null),
        roomId != null ? Variable<int>(roomId) : const Variable<int>(null),
        roomNo != null
            ? Variable<String>(roomNo)
            : const Variable<String>(null),
        roomNo != null
            ? Variable<String>(roomNo)
            : const Variable<String>(null),
      ],
    ).get();
    if (rows.isNotEmpty) {
      final cached = (rows.first.data['server_id'] as num?)?.toInt();
      if (cached != null && cached > 0) return cached;
    }
    final res = await _api.get('/api/v1/facilities/beds');
    if (res is List) {
      final matches = <int>[];
      for (final raw in res.whereType<Map>()) {
        final m = Map<String, dynamic>.from(raw);
        if (!TenantScope.snapshotMatchesHospitalKey(m, hospitalKey)) continue;
        final remoteBedNo = (m['bedNo'] ?? m['bedNumber'])?.toString() ?? '';
        if (remoteBedNo != bedNo) continue;
        final remoteRoomId = (m['roomId'] as num?)?.toInt();
        final remoteRoomNo = m['roomNumber']?.toString() ?? '';
        if (roomId != null && roomId > 0 && remoteRoomId != roomId) continue;
        if ((roomId == null || roomId <= 0) &&
            roomNo != null &&
            roomNo.isNotEmpty &&
            remoteRoomNo != roomNo) {
          continue;
        }
        final id = (m['id'] as num?)?.toInt();
        if (id != null && id > 0) matches.add(id);
      }
      if (matches.length == 1) return matches.single;
    }
    throw BackendApiException(
      'Bed $bedNo could not be uniquely matched on the server.',
    );
  }

  Future<String?> _resolveDoctorUuid({
    required String hospitalKey,
    required String doctorName,
    String department = '',
  }) async {
    final res = await _api.get('/api/v1/doctors', query: {
      'active': 'true',
      'page': '0',
      'size': '100',
    });
    if (res is! Map || res['items'] is! List) return null;
    final root = Map<String, dynamic>.from(res);
    if (!TenantScope.snapshotMatchesHospitalKey(root, hospitalKey)) return null;
    final matches = (root['items'] as List).whereType<Map>().where((item) {
      final m = Map<String, dynamic>.from(item);
      if (!TenantScope.snapshotMatchesHospitalKey(m, hospitalKey)) return false;
      final nameOk = m['displayName']?.toString().trim().toLowerCase() ==
          doctorName.trim().toLowerCase();
      if (!nameOk) return false;
      if (department.trim().isEmpty) return true;
      final d = (m['departmentName']?.toString().trim().isNotEmpty == true
              ? m['departmentName']
              : m['specialization'])
          ?.toString()
          .trim()
          .toLowerCase();
      return d == department.trim().toLowerCase();
    }).toList();
    if (matches.length == 1) {
      return matches.single['id']?.toString();
    }
    return null;
  }

  Future<int?> _resolveServerPatientId({
    required String hospitalKey,
    int? fallbackId,
    String? patientUuid,
    String? uhid,
  }) async {
    var resolvedUuid = patientUuid?.trim() ?? '';
    if (resolvedUuid.isEmpty && uhid != null && uhid.trim().isNotEmpty) {
      final p = await _database.patientsDao
          .findPatientByUhid(uhid.trim(), hospitalKey: hospitalKey);
      resolvedUuid = p?.uuid ?? '';
    }
    if (resolvedUuid.isNotEmpty) {
      final syncedId = await _database.patientSyncDao.serverPatientId(
        resolvedUuid,
        hospitalKey: hospitalKey,
      );
      if (syncedId != null && syncedId > 0) return syncedId;
      final syncState = await _database.patientSyncDao.syncState(
        resolvedUuid,
        hospitalKey: hospitalKey,
      );
      // If the patient is actively waiting to sync (not conflicted/blocked),
      // return null so the caller defers this dependent mutation safely.
      if (syncState == 'PENDING') {
        return null;
      }
      if (syncState != null && syncState != 'SYNCED') {
        throw BackendApiException(
          'Patient record has sync state "$syncState" and must be reconciled before syncing dependent records.',
        );
      }
    }
    if (fallbackId != null && fallbackId > 0) return fallbackId;
    return null;
  }

  Future<int?> _resolveLabTestId({
    required String hospitalKey,
    required String testName,
  }) async {
    final res = await _api.get('/api/lab/tests');
    if (res is! List) return null;
    for (final raw in res.whereType<Map>()) {
      final m = Map<String, dynamic>.from(raw);
      if (!TenantScope.snapshotMatchesHospitalKey(m, hospitalKey)) continue;
      if ((m['name']?.toString().trim().toLowerCase() ?? '') ==
          testName.trim().toLowerCase()) {
        return (m['id'] as num?)?.toInt();
      }
    }
    return null;
  }

  Future<void> _ensureLabOrderReadyForResults(int orderId) async {
    final order = await _api.get('/api/lab/orders/$orderId');
    if (order is! Map) return;
    final status = (order['status']?.toString() ?? '').toLowerCase();
    if (status == 'pending') {
      await _api.post('/api/lab/orders/$orderId/collect');
      await _api.post('/api/lab/orders/$orderId/start');
    } else if (status == 'collected') {
      await _api.post('/api/lab/orders/$orderId/start');
    }
  }

  static String _labAbnormalFlag(Map<String, dynamic> p) {
    final rawVal = double.tryParse(p['val']?.toString().trim() ?? '');
    final low = (p['refLow'] as num?)?.toDouble();
    final high = (p['refHigh'] as num?)?.toDouble();
    if (rawVal == null) return 'normal';
    if (low != null && rawVal < low) return 'low';
    if (high != null && rawVal > high) return 'high';
    return 'normal';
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

  Future<List<String>> syncAll({bool force = false}) async {
    final hospitalKey = _resolveScopedHospitalKey();
    if (!_api.isConfigured ||
        !isAuthenticated ||
        !isHospitalScoped ||
        hospitalKey == null ||
        !_isStillActiveHospital(hospitalKey)) {
      return const [];
    }
    if (_activeSyncAllHospitalKeys.contains(hospitalKey)) {
      return const [];
    }
    _activeSyncAllHospitalKeys.add(hospitalKey);
    List<String> errors = const [];
    try {
      // Automatically re-queue only transient failures in background sync.
      // Conflicts (409), permission errors (403), and invalid transitions stay
      // visibly failed until explicitly reconciled or manually retried.
      await _database.hmsDao.retryTransientFailedSyncOperations(
        hospitalKey: hospitalKey,
      );
      // Always copy into a growable list: syncPending() may return const [].
      errors = List<String>.of(await syncPending());
      if (_api.isConfigured &&
          isHospitalScoped &&
          _isStillActiveHospital(hospitalKey)) {
        final pullErrors = await pullLatestChanges();
        errors.addAll(pullErrors);
      }
      _recordSyncOutcome(hospitalKey, errors);
      return errors;
    } catch (e) {
      errors = ['Synchronization interrupted: $e'];
      _recordSyncOutcome(hospitalKey, errors);
      return errors;
    } finally {
      _activeSyncAllHospitalKeys.remove(hospitalKey);
      // Fire onSyncFinished AFTER releasing the lock so refresh() immediately
      // observes isSyncing == false and transitions cleanly to Synced.
      onSyncFinished?.call();
    }
  }

  Future<List<String>> pullLatestChanges() async {
    final hospitalKey = _resolveScopedHospitalKey();
    if (!_api.isConfigured ||
        !isAuthenticated ||
        !isHospitalScoped ||
        hospitalKey == null ||
        !_isStillActiveHospital(hospitalKey)) {
      return const [];
    }
    try {
      // 0. Pull Wards -> Rooms before Beds to preserve FK hierarchy.
      try {
        final wardsRes = await _api.get('/api/v1/facilities/wards');
        if (!_isStillActiveHospital(hospitalKey)) return const [];
        if (wardsRes is List) {
          final wards = wardsRes
              .whereType<Map>()
              .map((raw) => Map<String, dynamic>.from(raw))
              .where(
                  (m) => TenantScope.snapshotMatchesHospitalKey(m, hospitalKey))
              .map(WardModel.fromMap)
              .toList(growable: false);
          if (wards.isNotEmpty) {
            await _database.hmsDao
                .upsertRemoteWardsCache(wards, hospitalKey: hospitalKey);
          }
        }
      } on BackendApiException catch (e) {
        debugPrint('Optional wards pull unavailable: ${e.message}');
      }
      if (!_isStillActiveHospital(hospitalKey)) return const [];
      try {
        final roomsRes = await _api.get('/api/v1/facilities/rooms');
        if (!_isStillActiveHospital(hospitalKey)) return const [];
        if (roomsRes is List) {
          final rooms = roomsRes
              .whereType<Map>()
              .map((raw) => Map<String, dynamic>.from(raw))
              .where(
                  (m) => TenantScope.snapshotMatchesHospitalKey(m, hospitalKey))
              .map(RoomModel.fromMap)
              .toList(growable: false);
          if (rooms.isNotEmpty) {
            await _database.hmsDao
                .upsertRemoteRoomsCache(rooms, hospitalKey: hospitalKey);
          }
        }
      } on BackendApiException catch (e) {
        debugPrint('Optional rooms pull unavailable: ${e.message}');
      }
      if (!_isStillActiveHospital(hospitalKey)) return const [];

      // 1. Pull latest bed states from facility endpoint
      final bedsRes = await _api.get('/api/v1/facilities/beds');
      if (!_isStillActiveHospital(hospitalKey)) return const [];
      if (bedsRes is List) {
        for (final item in bedsRes) {
          if (!_isStillActiveHospital(hospitalKey)) return const [];
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            if (!TenantScope.snapshotMatchesHospitalKey(map, hospitalKey)) {
              continue;
            }
            final bedNo = (map['bedNo'] ?? map['bedNumber'])?.toString();
            final roomId = (map['roomId'] as num?)?.toInt();
            final roomNo = map['roomNumber']?.toString();
            final status = map['status']?.toString();
            if (bedNo == null || bedNo.isEmpty || status == null) continue;

            // Preserve the backend's actual state. In particular MAINTENANCE
            // must never be collapsed into CLEANING, and unknown values must
            // not silently turn a bed AVAILABLE.
            final normalized = switch (status.trim().toUpperCase()) {
              'OCCUPIED' => 'Occupied',
              'CLEANING' => 'Cleaning',
              'MAINTENANCE' => 'Maintenance',
              'AVAILABLE' => 'Available',
              _ => null,
            };
            if (normalized == null) continue;

            // Bed numbers are unique only within a room. Match using the
            // backend room identity when present, otherwise the room number;
            // never update every bed with the same bed number in a hospital.
            final serverBedId = (map['id'] as num?)?.toInt();
            var updated = 0;
            if (roomId != null) {
              updated = await _database.customUpdate(
                'UPDATE beds SET status = ?, server_id = COALESCE(?, server_id), '
                'patient_name = ?, uhid = ? '
                'WHERE hospital_key = ? AND bed_no = ? AND room_id = ?',
                variables: [
                  Variable<String>(normalized),
                  serverBedId != null
                      ? Variable<int>(serverBedId)
                      : const Variable<int>(null),
                  map['patientName'] != null
                      ? Variable<String>(map['patientName'].toString())
                      : const Variable<String>(null),
                  map['uhid'] != null
                      ? Variable<String>(map['uhid'].toString())
                      : const Variable<String>(null),
                  Variable<String>(hospitalKey),
                  Variable<String>(bedNo),
                  Variable<int>(roomId),
                ],
              );
            } else if (roomNo != null && roomNo.isNotEmpty) {
              updated = await _database.customUpdate(
                'UPDATE beds SET status = ?, server_id = COALESCE(?, server_id), '
                'patient_name = ?, uhid = ? '
                'WHERE hospital_key = ? AND bed_no = ? AND room_no = ?',
                variables: [
                  Variable<String>(normalized),
                  serverBedId != null
                      ? Variable<int>(serverBedId)
                      : const Variable<int>(null),
                  map['patientName'] != null
                      ? Variable<String>(map['patientName'].toString())
                      : const Variable<String>(null),
                  map['uhid'] != null
                      ? Variable<String>(map['uhid'].toString())
                      : const Variable<String>(null),
                  Variable<String>(hospitalKey),
                  Variable<String>(bedNo),
                  Variable<String>(roomNo),
                ],
              );
            }
            if (updated == 0 &&
                (roomId != null || (roomNo != null && roomNo.isNotEmpty)) &&
                (map['wardName']?.toString().isNotEmpty == true)) {
              await _database.hmsDao.upsertRemoteBedsCache(
                [
                  BedModel.fromMap({
                    'id': serverBedId ?? 0,
                    'server_id': serverBedId,
                    'bed_no': bedNo,
                    'ward': map['wardName'] ?? '',
                    'ward_id': map['wardId'] ?? 0,
                    'room_id': roomId ?? 0,
                    'room_no': roomNo ?? '',
                    'bed_type': map['bedType'] ?? 'general',
                    'tariff_paise': map['dailyTariffPaise'] ?? 0,
                    'status': normalized,
                    'patient_name': map['patientName'],
                    'uhid': map['uhid'],
                  }),
                ],
                hospitalKey: hospitalKey,
              );
            }
          }
        }
      }

      // 2. Pull latest IPD admissions into local SQLite
      if (!_isStillActiveHospital(hospitalKey)) return const [];
      try {
        final ipdRes = await _api.get('/api/ipd/admissions');
        if (!_isStillActiveHospital(hospitalKey)) return const [];
        if (ipdRes is List) {
          for (final item in ipdRes.whereType<Map>()) {
            if (!_isStillActiveHospital(hospitalKey)) return const [];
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
      } on BackendApiException catch (e) {
        debugPrint('Optional IPD pull unavailable: ${e.message}');
      }

      // 3. Pull staff/doctors, appointments, lab orders, medicines, and invoices
      final remoteRepo = HmsRemoteRepository(
        _api,
        expectedHospitalKey: hospitalKey,
        activeHospitalKeyReader:
            _activeHospitalKeyResolver ?? () => _database.activeHospitalKey,
      );
      Future<void> safePull(Future<void> Function() run) async {
        if (!_isStillActiveHospital(hospitalKey)) return;
        try {
          await run();
        } on BackendApiException catch (e) {
          debugPrint('Optional pull unavailable: ${e.message}');
        }
      }

      await safePull(() async {
        final staff = await remoteRepo.staff();
        if (_isStillActiveHospital(hospitalKey)) {
          await _database.hmsDao
              .syncRemoteStaffCache(staff, hospitalKey: hospitalKey);
        }
      });
      await safePull(() async {
        final appointments = await remoteRepo.appointments();
        if (_isStillActiveHospital(hospitalKey)) {
          await _database.hmsDao.upsertRemoteAppointmentsCache(
            appointments,
            hospitalKey: hospitalKey,
          );
        }
      });
      await safePull(() async {
        final orders = await remoteRepo.labOrders();
        if (_isStillActiveHospital(hospitalKey)) {
          await _database.hmsDao
              .upsertRemoteLabOrdersCache(orders, hospitalKey: hospitalKey);
        }
      });
      await safePull(() async {
        final meds = await remoteRepo.medicines();
        if (_isStillActiveHospital(hospitalKey)) {
          await _database.hmsDao
              .upsertRemoteMedicinesCache(meds, hospitalKey: hospitalKey);
        }
      });
      await safePull(() async {
        final invoices = await remoteRepo.invoices();
        if (_isStillActiveHospital(hospitalKey)) {
          await _database.hmsDao
              .upsertRemoteInvoicesCache(invoices, hospitalKey: hospitalKey);
        }
      });
      return const [];
    } on BackendConnectionException {
      // Offline, ignore — local SQLite remains authoritative until reconnected.
      return const [];
    } on BackendApiException catch (e) {
      // Some roles are not authorized to read both facility and IPD resources.
      // These optional pulls do not make the mutation outbox unsafe.
      debugPrint('Optional pull unavailable: ${e.message}');
      return const [];
    } catch (e) {
      final message = 'Pull synchronization failed: $e';
      debugPrint(message);
      if (_isStillActiveHospital(hospitalKey)) {
        await _database.saveSetting(
          'last_sync_error',
          message,
          hospitalKey: hospitalKey,
        );
      }
      return [message];
    }
  }

  Timer? _autoSyncTimer;
  Timer? _debounceTimer;

  void startAutoSync({Duration interval = const Duration(seconds: 30)}) {
    _autoSyncTimer?.cancel();
    _database.hmsDao.onSyncEnqueued = _scheduleImmediateSync;
    if (_api.isConfigured &&
        isAuthenticated &&
        isHospitalScoped &&
        _resolveScopedHospitalKey() != null) {
      unawaited(syncAll(force: true));
    }
    _autoSyncTimer = Timer.periodic(interval, (_) async {
      final key = _resolveScopedHospitalKey();
      if (_api.isConfigured &&
          isAuthenticated &&
          isHospitalScoped &&
          key != null &&
          _isStillActiveHospital(key) &&
          !_activeSyncHospitalKeys.contains(key) &&
          !_activeSyncAllHospitalKeys.contains(key) &&
          !_isInBackoff(key)) {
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
          !_activeSyncHospitalKeys.contains(currentKey) &&
          !_activeSyncAllHospitalKeys.contains(currentKey)) {
        unawaited(syncAll(force: true));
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
    _syncService.onSyncFinished = () {
      if (mounted) {
        unawaited(refresh());
      }
    };
    refresh();
    _syncService.startAutoSync();
  }

  @override
  void dispose() {
    _syncService.onSyncFinished = null;
    _syncService.stopAutoSync();
    super.dispose();
  }

  final HmsSyncService _syncService;

  Future<void> refresh() async {
    try {
      final status = await _syncService.getStatus();
      if (mounted) state = AsyncData(status);
    } on TenantContextException {
      // Ignore stale refreshes triggered right as the active hospital changed.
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
    final errors = await _syncService.syncAll(force: true);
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
    syncPatients: () => ref.read(patientSyncCoordinatorProvider).synchronize(),
  );
  ref.onDispose(service.stopAutoSync);
  return service;
});

final syncStatusNotifierProvider =
    StateNotifierProvider<SyncStatusNotifier, AsyncValue<SyncStatusInfo>>(
        (ref) {
  return SyncStatusNotifier(ref.watch(hmsSyncServiceProvider));
});
