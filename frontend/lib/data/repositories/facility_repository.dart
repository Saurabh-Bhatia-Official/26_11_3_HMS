import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/facility_room_api.dart';
import 'package:hospital_management/data/remote/facility_ward_api.dart';

/// Unified online/offline repository for Ward & Room facility management.
///
/// Both online (Spring Boot + PostgreSQL + SQLite cache) and offline (SQLite
/// primary + durable sync outbox) flows share this single abstraction so UI
/// screens never depend directly on remote HTTP adapters.
class FacilityRepository {
  FacilityRepository({
    required AppDatabase db,
    required BackendApiClient api,
    required FacilityWardApi wardApi,
    required FacilityRoomApi roomApi,
    required String? Function() activeHospitalKeyReader,
    required bool Function() isRemoteHospitalSession,
  })  : _db = db,
        _api = api,
        _wardApi = wardApi,
        _roomApi = roomApi,
        _activeHospitalKeyReader = activeHospitalKeyReader,
        _isRemoteHospitalSession = isRemoteHospitalSession;

  final AppDatabase _db;
  final BackendApiClient _api;
  final FacilityWardApi _wardApi;
  final FacilityRoomApi _roomApi;
  final String? Function() _activeHospitalKeyReader;
  final bool Function() _isRemoteHospitalSession;

  String _requireHospitalKey() =>
      TenantScope.requireScopedHospitalKey(_activeHospitalKeyReader());

  bool _canTryRemote(String hospitalKey) =>
      _api.isConfigured &&
      _isRemoteHospitalSession() &&
      !hospitalKey.startsWith('local_id:');

  Future<List<WardModel>> listWards() async {
    final key = _requireHospitalKey();
    if (_canTryRemote(key)) {
      try {
        final remote = await _wardApi.list();
        await _db.hmsDao.upsertRemoteWardsCache(remote, hospitalKey: key);
        return await _db.hmsDao.getAllWards(hospitalKey: key);
      } on BackendConnectionException {
        return _db.hmsDao.getAllWards(hospitalKey: key);
      } on BackendApiException catch (e) {
        // Non-admin clinical roles may read locally cached wards when 403.
        if (e.statusCode == 403) {
          final cached = await _db.hmsDao.getAllWards(hospitalKey: key);
          if (cached.isNotEmpty) return cached;
        }
        rethrow;
      }
    }
    return _db.hmsDao.getAllWards(hospitalKey: key);
  }

  Future<WardModel> createWard({
    required String name,
    required String wardCode,
    String description = '',
  }) async {
    final key = _requireHospitalKey();
    if (_canTryRemote(key)) {
      try {
        final created = await _wardApi.create(
          name: name,
          wardCode: wardCode,
          description: description,
        );
        await _db.hmsDao.upsertRemoteWardsCache([created], hospitalKey: key);
        return created;
      } on BackendConnectionException {
        return _db.hmsDao.insertWard(
          name: name,
          wardCode: wardCode,
          description: description,
          hospitalKey: key,
          enqueueSync: true,
        );
      }
    }
    return _db.hmsDao.insertWard(
      name: name,
      wardCode: wardCode,
      description: description,
      hospitalKey: key,
      enqueueSync: false,
    );
  }

  Future<WardModel> updateWard({
    required WardModel ward,
    required String name,
    required String wardCode,
    String description = '',
  }) async {
    final key = _requireHospitalKey();
    final serverId = ward.serverId;
    if (_canTryRemote(key) && serverId != null && serverId > 0) {
      try {
        final updated = await _wardApi.update(
          wardId: serverId,
          name: name,
          wardCode: wardCode,
          description: description,
        );
        await _db.hmsDao.upsertRemoteWardsCache([updated], hospitalKey: key);
        return updated;
      } on BackendConnectionException {
        return _db.hmsDao.updateWard(
          wardId: ward.id,
          name: name,
          wardCode: wardCode,
          description: description,
          hospitalKey: key,
          enqueueSync: true,
        );
      }
    }
    return _db.hmsDao.updateWard(
      wardId: ward.id,
      name: name,
      wardCode: wardCode,
      description: description,
      hospitalKey: key,
      enqueueSync: _canTryRemote(key),
    );
  }

  Future<WardModel> setWardActive({
    required WardModel ward,
    required bool active,
  }) async {
    final key = _requireHospitalKey();
    final serverId = ward.serverId;
    if (_canTryRemote(key) && serverId != null && serverId > 0) {
      try {
        final updated = await _wardApi.setActive(
          wardId: serverId,
          active: active,
        );
        await _db.hmsDao.upsertRemoteWardsCache([updated], hospitalKey: key);
        return updated;
      } on BackendConnectionException {
        return _db.hmsDao.setWardActive(
          wardId: ward.id,
          active: active,
          hospitalKey: key,
          enqueueSync: true,
        );
      }
    }
    return _db.hmsDao.setWardActive(
      wardId: ward.id,
      active: active,
      hospitalKey: key,
      enqueueSync: _canTryRemote(key),
    );
  }

  Future<List<RoomModel>> listRooms({int? wardId}) async {
    final key = _requireHospitalKey();
    if (_canTryRemote(key)) {
      try {
        int? remoteWardId;
        if (wardId != null) {
          final localWard =
              await _db.hmsDao.getWardById(wardId, hospitalKey: key);
          remoteWardId = localWard?.serverId;
          // If the ward exists only locally (pending sync), do not query server.
          if (localWard != null &&
              (remoteWardId == null || remoteWardId <= 0)) {
            return await _db.hmsDao
                .getAllRooms(wardId: localWard.id, hospitalKey: key);
          }
        }
        final remote = await _roomApi.list(wardId: remoteWardId);
        await _db.hmsDao.upsertRemoteRoomsCache(remote, hospitalKey: key);
        return await _db.hmsDao.getAllRooms(wardId: wardId, hospitalKey: key);
      } on BackendConnectionException {
        return _db.hmsDao.getAllRooms(wardId: wardId, hospitalKey: key);
      } on BackendApiException catch (e) {
        if (e.statusCode == 403) {
          final cached =
              await _db.hmsDao.getAllRooms(wardId: wardId, hospitalKey: key);
          if (cached.isNotEmpty) return cached;
        }
        rethrow;
      }
    }
    return _db.hmsDao.getAllRooms(wardId: wardId, hospitalKey: key);
  }

  Future<RoomModel> createRoom({
    required WardModel ward,
    required String roomNumber,
    required String roomType,
    String floor = '',
    String description = '',
  }) async {
    final key = _requireHospitalKey();
    final serverWardId = ward.serverId;
    if (_canTryRemote(key) && serverWardId != null && serverWardId > 0) {
      try {
        final created = await _roomApi.create(
          wardId: serverWardId,
          roomNumber: roomNumber,
          roomType: roomType,
          floor: floor,
          description: description,
        );
        await _db.hmsDao.upsertRemoteRoomsCache([created], hospitalKey: key);
        return created;
      } on BackendConnectionException {
        return _db.hmsDao.insertRoom(
          wardId: ward.id,
          serverWardId: serverWardId,
          roomNumber: roomNumber,
          roomType: roomType,
          floor: floor,
          description: description,
          hospitalKey: key,
          enqueueSync: true,
        );
      }
    }
    return _db.hmsDao.insertRoom(
      wardId: ward.id,
      serverWardId: serverWardId,
      roomNumber: roomNumber,
      roomType: roomType,
      floor: floor,
      description: description,
      hospitalKey: key,
      enqueueSync: _canTryRemote(key),
    );
  }

  Future<RoomModel> updateRoom({
    required RoomModel room,
    required WardModel ward,
    required String roomNumber,
    required String roomType,
    String floor = '',
    String description = '',
  }) async {
    final key = _requireHospitalKey();
    final serverRoomId = room.serverId;
    final serverWardId = ward.serverId;
    if (_canTryRemote(key) &&
        serverRoomId != null &&
        serverRoomId > 0 &&
        serverWardId != null &&
        serverWardId > 0) {
      try {
        final updated = await _roomApi.update(
          roomId: serverRoomId,
          wardId: serverWardId,
          roomNumber: roomNumber,
          roomType: roomType,
          floor: floor,
          description: description,
        );
        await _db.hmsDao.upsertRemoteRoomsCache([updated], hospitalKey: key);
        return updated;
      } on BackendConnectionException {
        return _db.hmsDao.updateRoom(
          roomId: room.id,
          wardId: ward.id,
          roomNumber: roomNumber,
          roomType: roomType,
          floor: floor,
          description: description,
          hospitalKey: key,
          enqueueSync: true,
        );
      }
    }
    return _db.hmsDao.updateRoom(
      roomId: room.id,
      wardId: ward.id,
      roomNumber: roomNumber,
      roomType: roomType,
      floor: floor,
      description: description,
      hospitalKey: key,
      enqueueSync: _canTryRemote(key),
    );
  }

  Future<RoomModel> setRoomActive({
    required RoomModel room,
    required bool active,
  }) async {
    final key = _requireHospitalKey();
    final serverRoomId = room.serverId;
    if (_canTryRemote(key) && serverRoomId != null && serverRoomId > 0) {
      try {
        final updated = await _roomApi.setActive(
          roomId: serverRoomId,
          active: active,
        );
        await _db.hmsDao.upsertRemoteRoomsCache([updated], hospitalKey: key);
        return updated;
      } on BackendConnectionException {
        return _db.hmsDao.setRoomActive(
          roomId: room.id,
          active: active,
          hospitalKey: key,
          enqueueSync: true,
        );
      }
    }
    return _db.hmsDao.setRoomActive(
      roomId: room.id,
      active: active,
      hospitalKey: key,
      enqueueSync: _canTryRemote(key),
    );
  }
}

final facilityRepositoryProvider = Provider<FacilityRepository>((ref) {
  final activeHospitalKey = ref.watch(activeHospitalKeyProvider);
  final user = ref.watch(sessionProvider).user;
  return FacilityRepository(
    db: ref.watch(appDatabaseProvider),
    api: ref.watch(backendApiClientProvider),
    wardApi: ref.watch(facilityWardApiProvider),
    roomApi: ref.watch(facilityRoomApiProvider),
    activeHospitalKeyReader: createActiveHospitalKeyReader(
      ref,
      initialHospitalKey: activeHospitalKey,
    ),
    isRemoteHospitalSession: () => user?.isHospitalScopedRemote ?? false,
  );
});
