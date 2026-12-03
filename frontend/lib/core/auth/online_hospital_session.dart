import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hospital_management/data/remote/hospital_api_client.dart';

class OnlineHospitalUser {
  factory OnlineHospitalUser.fromJson(Map<String, dynamic> json) {
    final id = int.tryParse(json['id'].toString());
    final hospitalId = json['hospitalId']?.toString();
    final hospitalUuid = json['hospitalUuid']?.toString();
    if (id == null ||
        (hospitalUuid == null && hospitalId == null) ||
        (hospitalUuid != null && !_isUuid(hospitalUuid))) {
      throw const HospitalApiException(
          'The server returned an invalid Hospital account.');
    }
    final role = json['role'] as String?;
    if (role == null || role == 'SUPER_ADMIN') {
      throw const HospitalApiException('A Hospital account is required.');
    }
    return OnlineHospitalUser(
      id: id,
      username: json['username'] as String? ?? '',
      fullName: json['fullName'] as String? ?? '',
      role: role,
      hospitalId: hospitalId,
      hospitalUuid: hospitalUuid,
    );
  }
  const OnlineHospitalUser({
    required this.id,
    required this.username,
    required this.fullName,
    required this.role,
    this.hospitalId,
    this.hospitalUuid,
  });

  final int id;
  final String username;
  final String fullName;
  final String role;
  final String? hospitalId;
  final String? hospitalUuid;
}

class OnlineHospitalProfile {
  factory OnlineHospitalProfile.fromJson(Map<String, dynamic> json) {
    final id = json['hospitalId']?.toString();
    final uuid = json['hospitalUuid']?.toString();
    if ((id == null && uuid == null) || (uuid != null && !_isUuid(uuid))) {
      throw const HospitalApiException(
          'The server returned an invalid Hospital profile.');
    }
    return OnlineHospitalProfile(
      hospitalId: id,
      hospitalUuid: uuid,
      name: json['name'] as String? ?? '',
      code: json['code'] as String? ?? '',
      type: json['type'] as String? ?? '',
      address: json['address'] as String?,
      email: json['email'] as String?,
      phone: json['phone'] as String?,
    );
  }
  const OnlineHospitalProfile({
    this.hospitalId,
    this.hospitalUuid,
    required this.name,
    required this.code,
    required this.type,
    this.address,
    this.email,
    this.phone,
  });

  final String? hospitalId;
  final String? hospitalUuid;
  final String name;
  final String code;
  final String type;
  final String? address;
  final String? email;
  final String? phone;
}

abstract interface class OnlineTokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureOnlineTokenStore implements OnlineTokenStore {
  SecureOnlineTokenStore(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class OnlineHospitalSessionState {
  const OnlineHospitalSessionState({
    this.isRestoring = true,
    this.isLoading = false,
    this.user,
    this.hospital,
    this.error,
  });

  const OnlineHospitalSessionState.signedOutWithError(String message)
      : this(isRestoring: false, error: message);

  final bool isRestoring;
  final bool isLoading;
  final OnlineHospitalUser? user;
  final OnlineHospitalProfile? hospital;
  final String? error;

  bool get isAuthenticated => user != null && hospital != null;

  static const signedOut = OnlineHospitalSessionState(isRestoring: false);
}

class OnlineHospitalSessionNotifier
    extends StateNotifier<OnlineHospitalSessionState> {
  OnlineHospitalSessionNotifier(this._api, this._tokens,
      {bool autoRestore = true})
      : super(const OnlineHospitalSessionState()) {
    if (autoRestore) unawaited(restore());
  }
// Public read-only access to the current session state.
  OnlineHospitalSessionState get currentState => state;
  static const _accessTokenKey = 'caresync.online.access_token';
  static const _refreshTokenKey = 'caresync.online.refresh_token';

  final HospitalApiClient _api;
  final OnlineTokenStore _tokens;

  Future<void> restore() async {
    state = const OnlineHospitalSessionState(isRestoring: true);
    try {
      final access = await _tokens.read(_accessTokenKey);
      final refresh = await _tokens.read(_refreshTokenKey);
      if (!mounted) return;
      if (access == null ||
          refresh == null ||
          access.isEmpty ||
          refresh.isEmpty) {
        await _clearTokens();
        if (!mounted) return;
        state = OnlineHospitalSessionState.signedOut;
        return;
      }
      await _loadSession(access, refresh);
    } catch (_) {
      if (!mounted) return;
      state = const OnlineHospitalSessionState.signedOutWithError(
          'Secure session storage is unavailable. Please try again.');
    }
  }

  Future<String?> login({
    String? hospitalId,
    required String username,
    required String password,
  }) async {
    state =
        const OnlineHospitalSessionState(isRestoring: false, isLoading: true);
    try {
      final response = await _api.hospitalLogin(
        hospitalId: hospitalId,
        username: username,
        password: password,
      );
      final access = response['accessToken'] as String?;
      final refresh = response['refreshToken'] as String?;
      final userJson = response['user'];
      if (access == null ||
          refresh == null ||
          userJson is! Map<String, dynamic>) {
        throw const HospitalApiException(
            'The server returned an invalid login response.');
      }
      OnlineHospitalUser.fromJson(userJson);
      await _writeTokens(access, refresh);
      await _loadSession(access, refresh);
      if (!state.isAuthenticated) {
        throw const HospitalApiException('Hospital access is unavailable.');
      }
      return null;
    } on HospitalApiException catch (error) {
      await _clearTokens();
      state = OnlineHospitalSessionState.signedOutWithError(error.message);
      return error.message;
    } catch (_) {
      await _clearTokens();
      state = const OnlineHospitalSessionState.signedOutWithError(
          'Cannot establish a secure server session.');
      return state.error;
    }
  }

  Future<void> refresh() async {
    final access = await _tokens.read(_accessTokenKey);
    final refreshToken = await _tokens.read(_refreshTokenKey);
    if (access == null || refreshToken == null) {
      await _expireSession();
      return;
    }
    state = OnlineHospitalSessionState(
        isLoading: true, user: state.user, hospital: state.hospital);
    await _loadSession(access, refreshToken);
  }

  /// Returns the current secure access token for an authenticated API client.
  Future<String?> accessTokenForApi() async {
    if (!state.isAuthenticated) return null;
    final token = await _tokens.read(_accessTokenKey);
    return token == null || token.isEmpty ? null : token;
  }

  /// Rotates the stored refresh token after an API reports an expired access token.
  Future<String?> refreshAccessTokenForApi() async {
    final refresh = await _tokens.read(_refreshTokenKey);
    if (refresh == null || refresh.isEmpty) {
      await _expireSession();
      return null;
    }
    try {
      final pair = await _api.refreshSession(refresh);
      final access = pair['accessToken'] as String?;
      final rotatedRefresh = pair['refreshToken'] as String?;
      if (access == null ||
          access.isEmpty ||
          rotatedRefresh == null ||
          rotatedRefresh.isEmpty) {
        await _expireSession();
        return null;
      }
      await _writeTokens(access, rotatedRefresh);
      return access;
    } on HospitalApiException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        await _expireSession();
      }
      rethrow;
    }
  }

  Future<bool> logout() async {
    var serverRevoked = false;
    try {
      final refresh = await _tokens.read(_refreshTokenKey);
      if (refresh != null && refresh.isNotEmpty) {
        await _api.logout(refresh);
        serverRevoked = true;
      } else {
        serverRevoked = true;
      }
    } catch (_) {
      serverRevoked = false;
    } finally {
      await _clearTokens();
      state = OnlineHospitalSessionState.signedOut;
    }
    return serverRevoked;
  }

  Future<void> _loadSession(String access, String refresh) async {
    try {
      var currentAccess = access;
      Map<String, dynamic> userJson;
      Map<String, dynamic> hospitalJson;
      try {
        userJson = await _api.currentUser(currentAccess);
        hospitalJson = await _api.currentHospital(currentAccess);
      } on HospitalApiException catch (error) {
        if (error.statusCode != 401) rethrow;
        final pair = await _api.refreshSession(refresh);
        final refreshedAccess = pair['accessToken'] as String?;
        final refreshedToken = pair['refreshToken'] as String?;
        if (refreshedAccess == null || refreshedToken == null) rethrow;
        currentAccess = refreshedAccess;
        await _writeTokens(refreshedAccess, refreshedToken);
        userJson = await _api.currentUser(currentAccess);
        hospitalJson = await _api.currentHospital(currentAccess);
      }
      final user = OnlineHospitalUser.fromJson(userJson);
      final hospital = OnlineHospitalProfile.fromJson(hospitalJson);
      if (user.hospitalUuid != null &&
          hospital.hospitalUuid != null &&
          user.hospitalUuid != hospital.hospitalUuid) {
        throw const HospitalApiException(
            'The server returned mismatched Hospital context.');
      }
      if (user.hospitalUuid == null &&
          hospital.hospitalUuid == null &&
          user.hospitalId != null &&
          hospital.hospitalId != null &&
          user.hospitalId != hospital.hospitalId) {
        throw const HospitalApiException(
            'The server returned mismatched Hospital context.');
      }
      if (!mounted) return;
      state = OnlineHospitalSessionState(
          isRestoring: false, user: user, hospital: hospital);
    } on HospitalApiException catch (error) {
      final invalidSession = error.statusCode == 401 || error.statusCode == 403;
      if (invalidSession) await _clearTokens();
      if (!mounted) return;
      state = OnlineHospitalSessionState.signedOutWithError(invalidSession
          ? 'Your server session has expired.'
          : 'The Hospital server is temporarily unavailable. Retry to restore your session.');
    } catch (_) {
      if (!mounted) return;
      state = const OnlineHospitalSessionState.signedOutWithError(
          'The Hospital server is temporarily unavailable. Retry to restore your session.');
    }
  }

  Future<void> _writeTokens(String access, String refresh) async {
    await _tokens.write(_accessTokenKey, access);
    await _tokens.write(_refreshTokenKey, refresh);
  }

  Future<void> _clearTokens() async {
    try {
      await _tokens.delete(_accessTokenKey);
    } catch (_) {}
    try {
      await _tokens.delete(_refreshTokenKey);
    } catch (_) {}
  }

  Future<void> _expireSession() async {
    await _clearTokens();
    state = const OnlineHospitalSessionState.signedOutWithError(
        'Your server session has expired. Please sign in again.');
  }
}

bool _isUuid(String value) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$')
    .hasMatch(value);

final onlineHospitalSessionProvider = StateNotifierProvider<
    OnlineHospitalSessionNotifier, OnlineHospitalSessionState>((ref) {
  return OnlineHospitalSessionNotifier(
    ref.read(hospitalApiClientProvider),
    SecureOnlineTokenStore(const FlutterSecureStorage()),
  );
});
