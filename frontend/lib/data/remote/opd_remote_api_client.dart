import 'package:hospital_management/data/remote/backend_api_client.dart';

/// OPD API facade. All calls delegate to the shared client, which attaches the
/// current bearer token and performs the established refresh-and-retry flow.
class OpdRemoteApiClient {
  OpdRemoteApiClient(this._client);
  final BackendApiClient _client;

  Future<dynamic> queue({String? date}) => _client.get(
        '/api/v1/opd/visits/queue',
        query: {if (date != null) 'date': date},
      );
  Future<dynamic> visit(int serverId) =>
      _client.get('/api/v1/opd/visits/$serverId');
  Future<dynamic> consultation(int serverId) =>
      _client.get('/api/v1/opd/visits/$serverId/consultation');
  Future<dynamic> consultationByUuid(String visitUuid) =>
      _client.get('/api/v1/opd/visits/by-uuid/$visitUuid/consultation');
  Future<dynamic> vitals(int serverId) =>
      _client.get('/api/v1/opd/visits/$serverId/vitals');
  Future<dynamic> vitalsByUuid(String visitUuid) =>
      _client.get('/api/v1/opd/visits/by-uuid/$visitUuid/vitals');
  Future<dynamic> doctors() => _client.get('/api/v1/doctors', query: {
        'active': 'true', 'page': '0', 'size': '100',
      });
  Future<dynamic> appointments(String patientUuid, String doctorUuid) =>
      _client.get('/api/v1/appointments', query: {
        'patientUuid': patientUuid,
        'doctorUuid': doctorUuid,
        'page': '0',
        'size': '100',
      });

  static double? fahrenheitToCelsius(String value) {
    final f = double.tryParse(value.trim());
    return f == null ? null : double.parse(((f - 32) * 5 / 9).toStringAsFixed(1));
  }
}
