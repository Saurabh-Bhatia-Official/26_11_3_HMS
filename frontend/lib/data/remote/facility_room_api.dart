import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

/// Authenticated, hospital-scoped Room API adapter.
/// Hospital ownership is derived by the backend from the current membership.
class FacilityRoomApi {
  FacilityRoomApi(this._api);

  final BackendApiClient _api;
  static const _basePath = '/api/v1/facilities/rooms';

  Future<List<RoomModel>> list({int? wardId}) async {
    final response = await _api.get(
      _basePath,
      query: wardId == null ? null : {'wardId': wardId.toString()},
    );
    if (response is! List) {
      throw const BackendApiException(
          'Backend returned an invalid rooms list.');
    }
    return response
        .whereType<Map>()
        .map((item) => RoomModel.fromMap(Map<String, dynamic>.from(item)))
        .toList(growable: false);
  }

  Future<RoomModel> create({
    required int wardId,
    required String roomNumber,
    required String roomType,
    String? floor,
    String? description,
  }) async {
    final response = await _api.post(_basePath,
        body: _request(
          wardId: wardId,
          roomNumber: roomNumber,
          roomType: roomType,
          floor: floor,
          description: description,
        ));
    return _toRoom(response);
  }

  Future<RoomModel> update({
    required int roomId,
    required int wardId,
    required String roomNumber,
    required String roomType,
    String? floor,
    String? description,
  }) async {
    final response = await _api.put('$_basePath/$roomId',
        body: _request(
          wardId: wardId,
          roomNumber: roomNumber,
          roomType: roomType,
          floor: floor,
          description: description,
        ));
    return _toRoom(response);
  }

  Future<RoomModel> setActive(
      {required int roomId, required bool active}) async {
    final response = await _api.patch('$_basePath/$roomId/status', body: {
      'active': active,
    });
    return _toRoom(response);
  }

  Map<String, dynamic> _request({
    required int wardId,
    required String roomNumber,
    required String roomType,
    String? floor,
    String? description,
  }) =>
      {
        'wardId': wardId,
        'roomNumber': roomNumber.trim().toUpperCase(),
        'roomType': roomType.trim(),
        'floor': _optional(floor),
        'description': _optional(description),
      };

  String? _optional(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  RoomModel _toRoom(dynamic response) {
    if (response is! Map) {
      throw const BackendApiException('Backend returned an invalid room.');
    }
    return RoomModel.fromMap(Map<String, dynamic>.from(response));
  }
}

final facilityRoomApiProvider = Provider<FacilityRoomApi>((ref) {
  return FacilityRoomApi(ref.watch(backendApiClientProvider));
});
