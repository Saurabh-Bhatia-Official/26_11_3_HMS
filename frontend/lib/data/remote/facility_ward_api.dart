import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

/// Authenticated API adapter for hospital-scoped Ward management.
/// The backend derives hospital ownership from the authenticated membership;
/// the client deliberately never sends a hospitalId supplied by the UI.
class FacilityWardApi {
  FacilityWardApi(this._api);

  final BackendApiClient _api;
  static const _basePath = '/api/v1/facilities/wards';

  Future<List<WardModel>> list() async {
    final response = await _api.get(_basePath);
    if (response is! List) {
      throw const BackendApiException(
          'Backend returned an invalid wards list.');
    }
    return response
        .whereType<Map>()
        .map((item) => WardModel.fromMap(Map<String, dynamic>.from(item)))
        .toList(growable: false);
  }

  Future<WardModel> create({
    required String name,
    required String wardCode,
    String? description,
  }) async {
    final response = await _api.post(_basePath, body: {
      'name': name.trim(),
      'wardCode': wardCode.trim().toUpperCase(),
      'description': _optionalDescription(description),
    });
    return _toWard(response);
  }

  Future<WardModel> update({
    required int wardId,
    required String name,
    required String wardCode,
    String? description,
  }) async {
    final response = await _api.put('$_basePath/$wardId', body: {
      'name': name.trim(),
      'wardCode': wardCode.trim().toUpperCase(),
      'description': _optionalDescription(description),
    });
    return _toWard(response);
  }

  Future<WardModel> setActive({
    required int wardId,
    required bool active,
  }) async {
    final response = await _api.patch('$_basePath/$wardId/status', body: {
      'active': active,
    });
    return _toWard(response);
  }

  static String? _optionalDescription(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  static WardModel _toWard(dynamic response) {
    if (response is! Map) {
      throw const BackendApiException('Backend returned an invalid ward.');
    }
    return WardModel.fromMap(Map<String, dynamic>.from(response));
  }
}

final facilityWardApiProvider = Provider<FacilityWardApi>((ref) {
  return FacilityWardApi(ref.watch(backendApiClientProvider));
});
