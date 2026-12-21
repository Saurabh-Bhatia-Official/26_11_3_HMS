import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

/// OPD API facade. All calls delegate to the shared client, which attaches the
/// current bearer token and performs the established refresh-and-retry flow,
/// while enforcing active-hospital and response-tenant guards when configured.
class OpdRemoteApiClient {
  OpdRemoteApiClient(
    this._client, {
    this.expectedHospitalKey,
    this.activeHospitalKeyReader,
  });

  final BackendApiClient _client;
  final String? expectedHospitalKey;
  final String? Function()? activeHospitalKeyReader;

  Future<dynamic> _guardedGet(String path, {Map<String, String>? query}) async {
    final activeReader = activeHospitalKeyReader;
    final key = expectedHospitalKey ?? activeReader?.call();
    String? capturedKey;
    if (key != null || activeReader != null) {
      capturedKey = TenantScope.requireScopedHospitalKey(key);
      if (activeReader != null && activeReader() != capturedKey) {
        throw const TenantContextException(
          'Active hospital changed before OPD remote request started.',
        );
      }
    }

    final result = await _client.get(path, query: query);
    if (capturedKey != null) {
      if (activeReader != null && activeReader() != capturedKey) {
        throw const TenantContextException(
          'Discarded stale OPD response after hospital switch.',
        );
      }
      _validatePayload(result, capturedKey);
    }
    return result;
  }

  void _validatePayload(dynamic payload, String expectedKey) {
    if (payload is Map) {
      final map = Map<String, dynamic>.from(payload);
      if (!TenantScope.snapshotMatchesHospitalKey(map, expectedKey)) {
        throw const TenantContextException(
          'Rejected OPD payload belonging to a different hospital.',
        );
      }
    } else if (payload is List) {
      for (final item in payload) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          if (!TenantScope.snapshotMatchesHospitalKey(map, expectedKey)) {
            throw const TenantContextException(
              'Rejected OPD list item belonging to a different hospital.',
            );
          }
        }
      }
    }
  }

  Future<dynamic> queue({String? date}) => _guardedGet(
        '/api/v1/opd/visits/queue',
        query: {if (date != null) 'date': date},
      );
  Future<dynamic> visit(int serverId) =>
      _guardedGet('/api/v1/opd/visits/$serverId');
  Future<dynamic> consultation(int serverId) =>
      _guardedGet('/api/v1/opd/visits/$serverId/consultation');
  Future<dynamic> consultationByUuid(String visitUuid) =>
      _guardedGet('/api/v1/opd/visits/by-uuid/$visitUuid/consultation');
  Future<dynamic> vitals(int serverId) =>
      _guardedGet('/api/v1/opd/visits/$serverId/vitals');
  Future<dynamic> vitalsByUuid(String visitUuid) =>
      _guardedGet('/api/v1/opd/visits/by-uuid/$visitUuid/vitals');
  Future<dynamic> doctors() => _guardedGet('/api/v1/doctors', query: {
        'active': 'true',
        'page': '0',
        'size': '100',
      });
  Future<dynamic> appointments(String patientUuid, String doctorUuid) =>
      _guardedGet('/api/v1/appointments', query: {
        'patientUuid': patientUuid,
        'doctorUuid': doctorUuid,
        'page': '0',
        'size': '100',
      });

  static double? fahrenheitToCelsius(String value) {
    final f = double.tryParse(value.trim());
    return f == null
        ? null
        : double.parse(((f - 32) * 5 / 9).toStringAsFixed(1));
  }
}
