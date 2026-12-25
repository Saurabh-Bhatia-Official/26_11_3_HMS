import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const caresyncApiBaseUrl = String.fromEnvironment(
  'CARESYNC_API_BASE_URL',
  defaultValue: 'http://localhost:12223',
);

class BackendApiException implements Exception {
  const BackendApiException(this.message, {this.statusCode, this.errorCode});

  final String message;
  final int? statusCode;
  final String? errorCode;

  @override
  String toString() => message;
}

class BackendConnectionException implements Exception {
  const BackendConnectionException();

  @override
  String toString() =>
      'Backend is unavailable. Changes remain saved on this device.';
}

class BackendApiClient {
  BackendApiClient({
    String baseUrl = caresyncApiBaseUrl,
    http.Client? client,
    FlutterSecureStorage? storage,
  })  : _baseUri = _parseBaseUrl(baseUrl),
        _client = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage();

  static const _accessTokenKey = 'caresync_access_token';
  static const _refreshTokenKey = 'caresync_refresh_token';

  Uri? _baseUri;
  final http.Client _client;
  final FlutterSecureStorage _storage;
  DateTime? _unreachableUntil;

  bool get isConfigured => _baseUri != null;
  bool get isLikelyOffline =>
      _unreachableUntil != null && DateTime.now().isBefore(_unreachableUntil!);
  String? get baseUrl => _baseUri?.toString().replaceAll(RegExp(r'/$'), '');

  void resetReachability() => _unreachableUntil = null;

  void setBaseUrl(String? url) {
    _baseUri = _parseBaseUrl(url ?? '');
    _unreachableUntil = null;
  }

  /// Fast health probe so offline-first flows fail over within ~2s instead of
  /// blocking on a 15-second request timeout when Spring Boot is stopped.
  Future<bool> isBackendReachable({
    Duration timeout = const Duration(seconds: 2),
    bool forceProbe = false,
  }) async {
    final baseUri = _baseUri;
    if (baseUri == null) return false;
    if (!forceProbe && isLikelyOffline) return false;
    try {
      final uri = baseUri.resolve('/actuator/health');
      final response = await _client
          .send(
              http.Request('GET', uri)..headers['Accept'] = 'application/json')
          .then(http.Response.fromStream)
          .timeout(timeout);
      final reachable = response.statusCode == 200 ||
          response.statusCode == 401 ||
          response.statusCode == 403 ||
          response.statusCode == 404;
      _unreachableUntil =
          reachable ? null : DateTime.now().add(const Duration(seconds: 5));
      return reachable;
    } on TimeoutException {
      _unreachableUntil = DateTime.now().add(const Duration(seconds: 5));
      return false;
    } on http.ClientException {
      _unreachableUntil = DateTime.now().add(const Duration(seconds: 5));
      return false;
    } catch (_) {
      _unreachableUntil = DateTime.now().add(const Duration(seconds: 5));
      return false;
    }
  }

  Future<Map<String, dynamic>?> restoreAuthenticatedUser() async {
    if (!isConfigured) return null;
    final accessToken = await _storage.read(key: _accessTokenKey);
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if ((accessToken == null || accessToken.isEmpty) &&
        (refreshToken == null || refreshToken.isEmpty)) {
      return null;
    }
    try {
      final response = await _send('GET', '/api/auth/me');
      return _asObject(response);
    } on BackendApiException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        await clearCredentials();
        return null;
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> currentHospital() async =>
      _asObject(await get('/api/v1/hospitals/me'));

  Future<List<Map<String, dynamic>>> organizations() async {
    final response =
        await _send('GET', '/api/v1/organizations', authenticated: false);
    if (response is List) {
      return response.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>> organization(String organizationId) async =>
      _asObject(await _send('GET', '/api/v1/organizations/$organizationId',
          authenticated: false));

  Future<Map<String, dynamic>> createOrganization(
          {required String organizationName}) async =>
      _asObject(await post('/api/v1/organizations', body: {
        'organizationName': organizationName,
      }));

  /// Creates one account and its active membership in the authenticated
  /// hospital. The server enforces administrator role-grant policy.
  Future<Map<String, dynamic>> createHospitalAccount({
    required String username,
    required String password,
    required String fullName,
    required String role,
  }) async =>
      _asObject(await post('/api/v1/memberships/accounts', body: {
        'username': username,
        'password': password,
        'fullName': fullName,
        'role': role,
      }));

  Future<Map<String, dynamic>> registerHospital({
    required String name,
    required String code,
    required String type,
    required String address,
    required String phone,
    required String email,
    required String taxId,
    required String adminUsername,
    required String adminPassword,
    required String adminFullName,
    String? organizationId,
    String? organizationName,
  }) async {
    final response = await _send(
      'POST',
      '/api/v1/hospital-registrations',
      authenticated: false,
      body: {
        'name': name,
        'code': code,
        'type': type,
        'address': address,
        'phone': phone,
        'email': email,
        'taxId': taxId,
        'adminUsername': adminUsername,
        'adminPassword': adminPassword,
        'adminFullName': adminFullName,
        if (organizationId != null && organizationId.isNotEmpty)
          'organizationId': organizationId,
        if (organizationName != null && organizationName.isNotEmpty)
          'organizationName': organizationName,
      },
    );
    return _asObject(response);
  }

  /// BUG-009: Single atomic registration that creates organization, hospital,
  /// Hospital Super Admin, and starter role accounts only after all validations pass.
  Future<Map<String, dynamic>> registerHospitalComplete({
    required String name,
    required String code,
    required String type,
    required String address,
    required String phone,
    required String email,
    required String taxId,
    required String timeZone,
    required String adminUsername,
    required String adminPassword,
    required String adminFullName,
    required List<Map<String, String>> roleAccounts,
    String? organizationId,
    String? organizationName,
  }) async {
    final response = await _send(
      'POST',
      '/api/v1/hospital-registrations/complete',
      authenticated: false,
      body: {
        if (organizationId != null && organizationId.isNotEmpty)
          'organizationId': organizationId,
        if (organizationName != null && organizationName.isNotEmpty)
          'organizationName': organizationName,
        'name': name,
        'code': code,
        'type': type,
        'address': address,
        'phone': phone,
        'email': email,
        'taxId': taxId,
        'timeZone': timeZone,
        'adminUsername': adminUsername,
        'adminPassword': adminPassword,
        'adminFullName': adminFullName,
        'roleAccounts': roleAccounts,
      },
    );
    return _asObject(response);
  }

  /// Step 1: Registers a hospital and returns its backend-generated 12-digit Hospital ID and one-time setup token.
  Future<Map<String, dynamic>> registerHospitalOnly({
    required String name,
    required String code,
    required String type,
    required String address,
    required String phone,
    required String email,
    required String taxId,
    required String timeZone,
    String? organizationId,
    String? organizationName,
  }) async {
    final response = await _send(
      'POST',
      '/api/v1/hospital-registrations/hospital',
      authenticated: false,
      body: {
        'name': name,
        'code': code,
        'type': type,
        'address': address,
        'phone': phone,
        'email': email,
        'taxId': taxId,
        'timeZone': timeZone,
        if (organizationId != null && organizationId.isNotEmpty)
          'organizationId': organizationId,
        if (organizationName != null && organizationName.isNotEmpty)
          'organizationName': organizationName,
      },
    );
    return _asObject(response);
  }

  /// Step 2: Provisions the initial Hospital Super Admin for the registered 12-digit Hospital ID.
  Future<Map<String, dynamic>> createInitialSuperAdmin({
    required String hospitalId,
    required String setupToken,
    required String adminUsername,
    required String adminPassword,
    required String adminFullName,
    required List<Map<String, String>> roleAccounts,
  }) async {
    final response = await _send(
      'POST',
      '/api/v1/hospital-registrations/$hospitalId/super-admin',
      authenticated: false,
      body: {
        'setupToken': setupToken,
        'adminUsername': adminUsername,
        'adminPassword': adminPassword,
        'adminFullName': adminFullName,
        'roleAccounts': roleAccounts,
      },
    );
    return _asObject(response);
  }

  Future<Map<String, dynamic>> lookupHospital(String hospitalId) async {
    final trimmed = hospitalId.trim();
    if (!RegExp(r'^\d{12}$').hasMatch(trimmed)) {
      throw const BackendApiException('Enter a valid 12-digit Hospital ID.');
    }
    final response = await _send(
      'GET',
      '/api/v1/hospitals/lookup/$trimmed',
      authenticated: false,
    );
    return _asObject(response);
  }

  Future<List<Map<String, dynamic>>> pendingHospitalRegistrations() async {
    final response = await get('/api/v1/platform/hospital-registrations');
    if (response is List) {
      return response.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>> approveHospitalRegistration(
          String registrationId) async =>
      _asObject(await post(
          '/api/v1/platform/hospital-registrations/$registrationId/approve'));

  Future<void> rejectHospitalRegistration(
    String registrationId, {
    required String reason,
  }) async {
    await post(
      '/api/v1/platform/hospital-registrations/$registrationId/reject',
      body: {'reason': reason.trim()},
    );
  }

  Future<Map<String, dynamic>> platformHospitals(
      {String? status, int page = 0, int size = 50}) async {
    final query = <String, String>{
      'page': '$page',
      'size': '$size',
      if (status != null && status.isNotEmpty) 'status': status,
    };
    return _asObject(await get('/api/v1/platform/hospitals', query: query));
  }

  /// Stage 1 Developer Access Verification — does NOT authenticate a user.
  Future<Map<String, dynamic>> verifyDeveloperAccess({
    required String username,
    required String pin,
  }) async {
    final response = await _send(
      'POST',
      '/api/v1/platform-access/verify',
      authenticated: false,
      body: {'username': username, 'pin': pin},
    );
    return _asObject(response);
  }

  Future<Map<String, dynamic>> platformDashboard() async =>
      _asObject(await get('/api/v1/platform/dashboard'));

  Future<Map<String, dynamic>> searchPlatformHospitals({
    String? query,
    String? status,
    int page = 0,
    int size = 20,
  }) async {
    final params = <String, String>{
      'page': '$page',
      'size': '$size',
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      if (status != null && status.isNotEmpty) 'status': status,
    };
    return _asObject(
        await get('/api/v1/platform/hospitals/search', query: params));
  }

  Future<Map<String, dynamic>> updatePlatformHospitalProfile(
    String hospitalUuid,
    Map<String, dynamic> body,
  ) async =>
      _asObject(
          await patch('/api/v1/platform/hospitals/$hospitalUuid', body: body));

  Future<Map<String, dynamic>> updatePlatformHospitalStatus(
    String hospitalUuid, {
    required String status,
    String? reason,
  }) async =>
      _asObject(
          await post('/api/v1/platform/hospitals/$hospitalUuid/status', body: {
        'status': status,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      }));

  Future<Map<String, dynamic>> platformSettings() async =>
      _asObject(await get('/api/v1/platform/settings'));

  Future<Map<String, dynamic>> updatePlatformSettings(
          Map<String, dynamic> body) async =>
      _asObject(await put('/api/v1/platform/settings', body: body));

  Future<List<Map<String, dynamic>>> platformAdmins() async {
    final res = await get('/api/v1/platform/admins');
    if (res is List) return res.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  Future<Map<String, dynamic>> createPlatformAdmin({
    required String username,
    required String password,
    required String fullName,
  }) async =>
      _asObject(await post('/api/v1/platform/admins', body: {
        'username': username,
        'password': password,
        'fullName': fullName,
      }));

  Future<Map<String, dynamic>> deactivatePlatformAdmin(int accountId) async =>
      _asObject(await post('/api/v1/platform/admins/$accountId/deactivate'));

  Future<void> revokePlatformAdminSessions(int accountId) async {
    await post('/api/v1/platform/admins/$accountId/revoke-sessions');
  }

  Future<Map<String, dynamic>> platformAuditLogs({
    String? query,
    String? action,
    String? result,
    int page = 0,
    int size = 20,
  }) async {
    final params = <String, String>{
      'page': '$page',
      'size': '$size',
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      if (action != null && action.isNotEmpty) 'action': action,
      if (result != null && result.isNotEmpty) 'result': result,
    };
    return _asObject(await get('/api/v1/platform/audit-logs', query: params));
  }

  Future<Map<String, dynamic>> platformMonitoring() async =>
      _asObject(await get('/api/v1/platform/monitoring'));

  Future<Map<String, dynamic>> developerAccessStatus() async =>
      _asObject(await get('/api/v1/platform/developer-access/status'));

  Future<Map<String, dynamic>> updateDeveloperCredentials({
    required String currentPin,
    String? newUsername,
    String? newPin,
  }) async =>
      _asObject(
          await put('/api/v1/platform/developer-access/credentials', body: {
        'currentPin': currentPin,
        if (newUsername != null && newUsername.trim().isNotEmpty)
          'newUsername': newUsername.trim(),
        if (newPin != null && newPin.isNotEmpty) 'newPin': newPin,
      }));

  Future<Map<String, dynamic>?> syncStatus() async {
    if (!isConfigured) return null;
    try {
      return _asObject(await get('/api/sync/status'));
    } on BackendConnectionException {
      return null;
    } on BackendApiException {
      return null;
    }
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    final response = await _send(
      'POST',
      '/api/auth/login',
      body: {'username': username, 'password': password},
      authenticated: false,
    );
    final token = _asObject(response);
    final accessToken = token['accessToken'];
    final refreshToken = token['refreshToken'];
    if (accessToken is! String || refreshToken is! String) {
      throw const BackendApiException(
          'Backend returned an invalid sign-in response.');
    }
    await _storage.write(key: _accessTokenKey, value: accessToken);
    await _storage.write(key: _refreshTokenKey, value: refreshToken);
    return _asObject(token['user']);
  }

  /// Authenticates through the strict endpoint that enforces the selected
  /// platform-versus-hospital login mode and validates the hospital ID.
  Future<Map<String, dynamic>> hospitalIdLogin({
    String? hospitalId,
    required String username,
    required String password,
    required String loginType,
  }) async {
    final response = await _send(
      'POST',
      '/api/auth/hospital-id-login',
      body: {
        'hospitalId': hospitalId,
        'username': username,
        'password': password,
        'loginType': loginType,
      },
      authenticated: false,
    );
    final token = _asObject(response);
    final accessToken = token['accessToken'];
    final refreshToken = token['refreshToken'];
    if (accessToken is! String || refreshToken is! String) {
      throw const BackendApiException(
          'Backend returned an invalid sign-in response.');
    }
    await _storage.write(key: _accessTokenKey, value: accessToken);
    await _storage.write(key: _refreshTokenKey, value: refreshToken);
    return _asObject(token['user']);
  }

  Future<void> logout() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    try {
      if (refreshToken != null && isConfigured) {
        await _send('POST', '/api/auth/logout',
            body: {'refreshToken': refreshToken}, authenticated: false);
      }
    } on BackendConnectionException {
      await clearCredentials();
    } on BackendApiException {
      await clearCredentials();
    } finally {
      await clearCredentials();
    }
  }

  Future<void> clearCredentials() async {
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<dynamic> getWithBearer(String path, String bearerToken) async {
    final baseUri = _baseUri;
    if (baseUri == null) {
      throw const BackendApiException('Backend URL is not configured.');
    }
    final uri = baseUri.resolve(path);
    try {
      final response = await _client
          .send(http.Request('GET', uri)
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer $bearerToken',
            }))
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw BackendApiException(
          'Backend request failed (${response.statusCode}).',
          statusCode: response.statusCode,
        );
      }
      return response.body.isEmpty ? null : jsonDecode(response.body);
    } on TimeoutException {
      throw const BackendConnectionException();
    } on http.ClientException {
      throw const BackendConnectionException();
    }
  }

  Future<dynamic> postNoAuth(String path, Object? body) =>
      _send('POST', path, body: body, authenticated: false);

  Future<dynamic> post(String path, {Object? body, String? idempotencyKey}) =>
      _send('POST', path, body: body, idempotencyKey: idempotencyKey);

  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<dynamic> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authenticated = true,
    String? idempotencyKey,
    bool retryUnauthorized = true,
    Duration? timeout,
    bool respectOfflineCooldown = true,
  }) async {
    final baseUri = _baseUri;
    if (baseUri == null) {
      throw const BackendApiException(
          'Backend URL is not configured. Set CARESYNC_API_BASE_URL when building the app.');
    }
    if (respectOfflineCooldown && isLikelyOffline) {
      throw const BackendConnectionException();
    }

    final accessToken =
        authenticated ? await _storage.read(key: _accessTokenKey) : null;
    final uri = baseUri.resolve(path).replace(queryParameters: query);
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (accessToken != null && authenticated) {
      headers['Authorization'] = 'Bearer $accessToken';
    }
    if (idempotencyKey != null) headers['Idempotency-Key'] = idempotencyKey;

    http.Response response;
    try {
      response = await _client
          .send(http.Request(method, uri)
            ..headers.addAll(headers)
            ..body = body == null ? '' : jsonEncode(body))
          .then(http.Response.fromStream)
          .timeout(timeout ?? const Duration(seconds: 15));
      _unreachableUntil = null;
    } on TimeoutException {
      _unreachableUntil = DateTime.now().add(const Duration(seconds: 5));
      throw const BackendConnectionException();
    } on http.ClientException {
      _unreachableUntil = DateTime.now().add(const Duration(seconds: 5));
      throw const BackendConnectionException();
    }

    if (response.statusCode == 401 &&
        authenticated &&
        retryUnauthorized &&
        await _refreshAccessToken()) {
      return _send(method, path,
          body: body,
          query: query,
          authenticated: authenticated,
          idempotencyKey: idempotencyKey,
          retryUnauthorized: false);
    }
    if (response.statusCode == 401 && authenticated) {
      await clearCredentials();
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Backend request failed (${response.statusCode}).';
      String? errorCode;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['error'] is String) {
            message = decoded['error'] as String;
          }
          if (decoded['errorCode'] is String) {
            errorCode = decoded['errorCode'] as String;
          }
        }
      } on FormatException {
        // Keep the generic HTTP error if the response is not JSON.
      }
      throw BackendApiException(
        message,
        statusCode: response.statusCode,
        errorCode: errorCode,
      );
    }
    if (response.statusCode == 204 || response.body.isEmpty) return null;
    try {
      return jsonDecode(response.body);
    } on FormatException {
      throw const BackendApiException('Backend returned an invalid response.');
    }
  }

  Future<bool> _refreshAccessToken() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if (refreshToken == null || _baseUri == null) return false;
    try {
      final response = await _send('POST', '/api/auth/refresh',
          body: {'refreshToken': refreshToken},
          authenticated: false,
          retryUnauthorized: false);
      final tokens = _asObject(response);
      final accessToken = tokens['accessToken'];
      final newRefreshToken = tokens['refreshToken'];
      if (accessToken is! String || newRefreshToken is! String) {
        await clearCredentials();
        return false;
      }
      await _storage.write(key: _accessTokenKey, value: accessToken);
      await _storage.write(key: _refreshTokenKey, value: newRefreshToken);
      return true;
    } on BackendApiException {
      await clearCredentials();
      return false;
    }
  }

  static Uri? _parseBaseUrl(String value) {
    if (value.trim().isEmpty) return null;
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasScheme ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.path.isNotEmpty && uri.path != '/') {
      throw ArgumentError.value(
          value, 'baseUrl', 'Must be an HTTP(S) origin without a path.');
    }
    return uri.replace(path: '/');
  }

  static Map<String, dynamic> _asObject(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    throw const BackendApiException('Backend returned an invalid response.');
  }
}

final backendApiClientProvider = Provider<BackendApiClient>((ref) {
  final client = BackendApiClient();
  ref.onDispose(client._client.close);
  return client;
});
