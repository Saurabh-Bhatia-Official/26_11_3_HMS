import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';

// ---------------------------------------------------------------------------
// Domain model
// ---------------------------------------------------------------------------

/// Lightweight in-memory representation of the logged-in user.
class SessionUser {
  const SessionUser({
    required this.id,
    required this.uuid,
    required this.username,
    required this.fullName,
    required this.role,
    required this.email,
    this.avatarPath,
    this.hospitalId,
    this.publicHospitalId,
    this.hospitalUuid,
    this.hospitalName,
    this.hospitalStatus,
    this.backendRole,
    this.isRemote = false,
  });

  final int id;
  final String uuid;
  final String username;
  final String fullName;
  final String role;
  final String email;
  final String? avatarPath;
  final int? hospitalId;
  final String? publicHospitalId;
  final String? hospitalUuid;
  final String? hospitalName;
  final String? hospitalStatus;
  final String? backendRole;
  final bool isRemote;

  bool get isPlatformSuperAdmin =>
      isRemote && hospitalId == null && role.toLowerCase().contains('super');

  bool get isHospitalScopedRemote => isRemote && hospitalId != null;

  SessionUser copyWith({
    int? id,
    String? uuid,
    String? username,
    String? fullName,
    String? role,
    String? email,
    String? avatarPath,
    int? hospitalId,
    String? publicHospitalId,
    String? hospitalUuid,
    String? hospitalName,
    String? hospitalStatus,
    String? backendRole,
    bool? isRemote,
  }) {
    return SessionUser(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      username: username ?? this.username,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      email: email ?? this.email,
      avatarPath: avatarPath ?? this.avatarPath,
      hospitalId: hospitalId ?? this.hospitalId,
      publicHospitalId: publicHospitalId ?? this.publicHospitalId,
      hospitalUuid: hospitalUuid ?? this.hospitalUuid,
      hospitalName: hospitalName ?? this.hospitalName,
      hospitalStatus: hospitalStatus ?? this.hospitalStatus,
      backendRole: backendRole ?? this.backendRole,
      isRemote: isRemote ?? this.isRemote,
    );
  }

  @override
  String toString() =>
      'SessionUser($username, role=$role, hospital=$hospitalName)';
}

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

class SessionState {
  const SessionState({
    this.user,
    this.isAuthenticated = false,
    this.isLocked = false,
    this.errorMessage,
    this.isLoading = false,
  });

  final SessionUser? user;
  final bool isAuthenticated;
  final bool isLocked;
  final String? errorMessage;
  final bool isLoading;

  SessionState copyWith({
    SessionUser? user,
    bool? isAuthenticated,
    bool? isLocked,
    String? errorMessage,
    bool clearError = false,
    bool? isLoading,
  }) {
    return SessionState(
      user: user ?? this.user,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      isLocked: isLocked ?? this.isLocked,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isLoading: isLoading ?? this.isLoading,
    );
  }

  static const SessionState initial = SessionState();
}

// ---------------------------------------------------------------------------
// Password hashing helpers
// ---------------------------------------------------------------------------

/// Hashes [password] with [salt] using SHA-256.
///
/// Storage format: `"<salt>:<sha256(salt + password)>"`
String hashPassword(String password, String salt) {
  final input = utf8.encode(salt + password);
  final digest = sha256.convert(input);
  return '$salt:${digest.toString()}';
}

/// Creates a new salted hash for [password] (use when creating/resetting).
String createPasswordHash(String password) {
  const iterations = 60000;
  final salt = base64Url.encode(_generateSaltBytes()).replaceAll('=', '');
  final saltBytes = base64Url.decode(base64Url.normalize(salt));
  final derived = _pbkdf2Sha256(password, saltBytes, iterations);
  final encodedDerived = base64Url.encode(derived).replaceAll('=', '');
  return 'pbkdf2-sha256\$$iterations\$$salt\$$encodedDerived';
}

/// Verifies [plainPassword] against a stored [storedHash] of the form
/// `"<salt>:<sha256>"`.
bool verifyPassword(String plainPassword, String storedHash) {
  if (storedHash.startsWith('pbkdf2-sha256\$')) {
    final parts = storedHash.split('\$');
    if (parts.length != 4) {
      return false;
    }
    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations < 10000 || iterations > 200000) {
      return false;
    }
    try {
      final salt = base64Url.decode(base64Url.normalize(parts[2]));
      final expected = base64Url.decode(base64Url.normalize(parts[3]));
      final actual = _pbkdf2Sha256(plainPassword, salt, iterations);
      return _constantTimeBytesEqual(actual, expected);
    } on FormatException {
      return false;
    }
  }

  // Read legacy salted SHA-256 values for existing offline-only accounts.
  // Newly created local credentials always use PBKDF2 above.
  final parts = storedHash.split(':');
  if (parts.length != 2) return false;
  final salt = parts[0];
  final expected = hashPassword(plainPassword, salt);
  // Constant-time comparison to avoid timing attacks.
  if (expected.length == storedHash.length) {
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ storedHash.codeUnitAt(i);
    }
    if (diff == 0) return true;
  }

  // Case-resilient check for default demo accounts (e.g. superadmin@1234 vs SuperAdmin@1234)
  final lower = plainPassword.toLowerCase();
  final capitalized =
      lower.isNotEmpty ? '${lower[0].toUpperCase()}${lower.substring(1)}' : '';
  for (final alt in [lower, capitalized]) {
    if (alt != plainPassword && alt.isNotEmpty) {
      final altHash = hashPassword(alt, salt);
      if (_constantTimeStringEqual(altHash, storedHash)) return true;
    }
  }

  return false;
}

List<int> _generateSaltBytes({int length = 16}) {
  final rng = Random.secure();
  return List<int>.generate(length, (_) => rng.nextInt(256));
}

List<int> _pbkdf2Sha256(String password, List<int> salt, int iterations) {
  final mac = Hmac(sha256, utf8.encode(password));
  final firstBlock = [...salt, 0, 0, 0, 1];
  var u = mac.convert(firstBlock).bytes;
  final output = List<int>.from(u);
  for (var i = 1; i < iterations; i++) {
    u = mac.convert(u).bytes;
    for (var j = 0; j < output.length; j++) {
      output[j] ^= u[j];
    }
  }
  return output;
}

bool _constantTimeBytesEqual(List<int> left, List<int> right) {
  var difference = left.length ^ right.length;
  final maxLength = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < maxLength; i++) {
    final leftByte = i < left.length ? left[i] : 0;
    final rightByte = i < right.length ? right[i] : 0;
    difference |= leftByte ^ rightByte;
  }
  return difference == 0;
}

bool _constantTimeStringEqual(String left, String right) =>
    _constantTimeBytesEqual(utf8.encode(left), utf8.encode(right));

// ---------------------------------------------------------------------------
// Notifier
// ---------------------------------------------------------------------------

class SessionNotifier extends StateNotifier<SessionState> {
  SessionNotifier(this._db, this._backendApi) : super(SessionState.initial);

  final AppDatabase _db;
  final BackendApiClient _backendApi;

  // ── Login ──────────────────────────────────────────────────────────────────

  /// Attempts to authenticate [username] with [password].
  ///
  /// Returns `null` on success, or a clear error string on failure.
  /// Account locking and attempt counters are disabled per system policy.
  Future<String?> login(
    String username,
    String password, {
    int? selectedHospitalId,
    String? selectedHospitalName,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);

    try {
      await _applySavedBackendUrl();
      if (_backendApi.isConfigured) {
        try {
          final remoteUser = await _backendApi.login(username.trim(), password);
          final sessionUser =
              await _buildRemoteSessionUser(remoteUser, selectedHospitalName);
          if (sessionUser == null) {
            await _backendApi.clearCredentials();
            state = state.copyWith(isLoading: false);
            return 'Backend returned an invalid account.';
          }
          state = SessionState(
              user: sessionUser, isAuthenticated: true, isLocked: false);
          if (sessionUser.isHospitalScopedRemote &&
              sessionUser.backendRole != 'STAFF') {
            unawaited(HmsSyncService(_db, _backendApi).syncAll().then((errors) {
              if (errors.isNotEmpty) {
                debugPrint(
                    'Backend sync has ${errors.length} pending issue(s).');
              }
            }));
          }
          return null;
        } on BackendConnectionException {
          await _backendApi.clearCredentials();
        } on BackendApiException catch (error) {
          state = state.copyWith(isLoading: false);
          return error.message;
        }
      }

      // 1. Fetch user record from database (per-hospital scoped)
      final row = await _db.hmsDao.getUserByUsernameAndHospital(username,
          hospitalId: selectedHospitalId);
      if (row == null) {
        state = state.copyWith(isLoading: false);
        return 'Invalid username or password for the selected hospital.';
      }

      // 2. Check if deactivated
      final isDeletedValue = row['is_deleted'];
      final isDeleted = isDeletedValue is int && isDeletedValue == 1;
      if (isDeleted) {
        state = state.copyWith(isLoading: false);
        return 'This account has been deactivated.';
      }

      // 3. Cryptographic password verification (salted SHA-256)
      final storedHash =
          (row['password_hash'] ?? row['passwordHash']) as String?;
      if (storedHash == null || !verifyPassword(password, storedHash)) {
        state = state.copyWith(isLoading: false);
        return 'Invalid username or password.';
      }

      // 4. Success — record login timestamp (non-blocking)
      try {
        await _db.onLoginSuccess(row['id'] as int);
      } catch (e) {
        debugPrint('Failed to record login timestamp: $e');
      }

      // Determine active hospital
      final effectiveHospitalId =
          (row['hospital_id'] ?? row['hospitalId']) as int?;
      final effectiveHospitalName =
          (row['hospital_name'] ?? row['hospitalName']) as String?;

      if (effectiveHospitalId != null && effectiveHospitalName != null) {
        try {
          await _db.saveSetting(
              'active_hospital_id', effectiveHospitalId.toString());
          await _db.settingsDao
              .upsertSetting('hospital_name', effectiveHospitalName);
        } catch (e) {
          debugPrint('Failed to sync active hospital: $e');
        }
      }

      final sessionUser = SessionUser(
        id: row['id'] as int,
        uuid: row['uuid'] as String,
        username: row['username'] as String,
        fullName:
            (row['full_name'] ?? row['fullName'] ?? row['username']) as String,
        role: row['role'] as String,
        email: row['email'] as String? ?? '',
        avatarPath: null,
        hospitalId: effectiveHospitalId ?? selectedHospitalId,
        hospitalName: effectiveHospitalName ?? selectedHospitalName,
      );

      state = SessionState(
        user: sessionUser,
        isAuthenticated: true,
        isLocked: false,
      );
      return null;
    } catch (e, st) {
      debugPrint('Login exception: $e\n$st');
      state = state.copyWith(isLoading: false);
      return 'An unexpected error occurred. Please try again.';
    }
  }

  /// Compatibility wrapper for the legacy login form. Hospital IDs are not
  /// sent to or used by the server to authenticate or select tenant scope.
  Future<String?> loginWithHospitalId({
    String? hospitalId,
    required String username,
    required String password,
    required String loginType,
    int? offlineHospitalId,
    String? offlineHospitalName,
  }) async {
    final error = await login(username, password,
        selectedHospitalId: offlineHospitalId,
        selectedHospitalName: offlineHospitalName);
    if (error != null) return error;
    final sessionUser = state.user;
    final role = (sessionUser?.backendRole ?? sessionUser?.role)
        ?.trim()
        .toUpperCase()
        .replaceAll(' ', '_');
    final expectsPlatform = loginType.trim().toUpperCase() == 'SUPER_ADMIN';
    if ((expectsPlatform && role != 'SUPER_ADMIN') ||
        (!expectsPlatform && role == 'SUPER_ADMIN')) {
      logout();
      return expectsPlatform
          ? 'Platform Super Admin credentials are required.'
          : 'Use the platform administrator sign-in for this account.';
    }
    return null;
  }

  // ── Register ───────────────────────────────────────────────────────────────

  /// Creates a new user account with specified hospital and role, and authenticates.
  Future<String?> registerUser({
    required String fullName,
    required String username,
    required String email,
    required String password,
    required String role,
    int? hospitalId,
    String? hospitalName,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);

    try {
      final trimmedUsername = username.trim();
      final taken = await _db.hmsDao
          .isUsernameTaken(trimmedUsername, hospitalId: hospitalId);
      if (taken) {
        state = state.copyWith(isLoading: false);
        return 'Username "$trimmedUsername" is already taken in this hospital. Please choose another.';
      }

      final passwordHash = createPasswordHash(password);
      final newId = await _db.hmsDao.insertUser(
        uuid: 'user-${DateTime.now().millisecondsSinceEpoch}',
        username: trimmedUsername,
        fullName: fullName.trim(),
        role: role.trim(),
        passwordHash: passwordHash,
        email: email.trim(),
        hospitalId: hospitalId,
        hospitalName: hospitalName,
      );

      // Synchronize active hospital if provided
      if (hospitalId != null && hospitalName != null) {
        try {
          await _db.saveSetting('active_hospital_id', hospitalId.toString());
          await _db.settingsDao.upsertSetting('hospital_name', hospitalName);
        } catch (e) {
          debugPrint('Failed to sync active hospital on register: $e');
        }
      }

      final sessionUser = SessionUser(
        id: newId,
        uuid: 'user-${DateTime.now().millisecondsSinceEpoch}',
        username: trimmedUsername,
        fullName: fullName.trim(),
        role: role.trim(),
        email: email.trim(),
        avatarPath: null,
        hospitalId: hospitalId,
        hospitalName: hospitalName,
      );

      state = SessionState(
        user: sessionUser,
        isAuthenticated: true,
        isLocked: false,
      );

      return null;
    } catch (e, st) {
      debugPrint('Registration exception: $e\n$st');
      state = state.copyWith(isLoading: false);
      return 'An unexpected error occurred while creating the account.';
    }
  }

  // ── Logout ─────────────────────────────────────────────────────────────────

  void logout() {
    if (state.user?.isRemote ?? false) {
      unawaited(_backendApi.logout().catchError(
        (Object error, StackTrace stackTrace) {
          debugPrint('Backend logout failed: $error\n$stackTrace');
        },
      ));
    }
    state = SessionState.initial;
  }

  // ── Lock / Unlock ──────────────────────────────────────────────────────────

  /// Locks the session without clearing the user (auto-lock).
  void lock() {
    if (!state.isAuthenticated) return;
    state = state.copyWith(isLocked: true);
  }

  /// Unlocks using the current user's password.
  Future<String?> unlock(String password) async {
    if (state.user == null) return 'No active session.';

    state = state.copyWith(isLoading: true, clearError: true);

    try {
      if (state.user!.isRemote && _backendApi.isConfigured) {
        try {
          final remoteUser =
              await _backendApi.login(state.user!.username, password);
          if (remoteUser['id'] != state.user!.id) {
            await _backendApi.clearCredentials();
            state = state.copyWith(isLoading: false);
            return 'This account could not be verified.';
          }
          state = state.copyWith(isLocked: false, isLoading: false);
          return null;
        } on BackendConnectionException {
          state = state.copyWith(isLoading: false);
          return 'Connect to the backend to unlock this account.';
        } on BackendApiException catch (error) {
          state = state.copyWith(isLoading: false);
          return error.message;
        }
      }

      final localRow = await _db.hmsDao.getUserByUsernameAndHospital(
        state.user!.username,
        hospitalId: state.user!.hospitalId,
      );
      if (localRow != null) {
        final storedHash =
            (localRow['password_hash'] ?? localRow['passwordHash']) as String?;
        if (storedHash == null || !verifyPassword(password, storedHash)) {
          state = state.copyWith(isLoading: false);
          return 'Incorrect password.';
        }
        state = state.copyWith(isLocked: false, isLoading: false);
        return null;
      }

      final row = await _db.getUserByUsername(state.user!.username);
      if (row == null) {
        logout();
        return 'Session expired. Please log in again.';
      }

      final valid = verifyPassword(password, row.passwordHash);
      if (!valid) {
        state = state.copyWith(isLoading: false);
        return 'Incorrect password.';
      }

      state = state.copyWith(isLocked: false, isLoading: false);
      return null;
    } catch (_) {
      state = state.copyWith(isLoading: false);
      return 'An unexpected error occurred.';
    }
  }

  Future<void> _applySavedBackendUrl() async {
    if (_backendApi.isConfigured) return;
    try {
      final savedUrl = await _db.getSetting('backend_api_url');
      if (savedUrl != null && savedUrl.trim().isNotEmpty) {
        _backendApi.setBaseUrl(savedUrl.trim());
      }
    } catch (_) {}
  }

  Future<SessionUser?> _buildRemoteSessionUser(
      Map<String, dynamic> remoteUser, String? fallbackHospitalName) async {
    final id = (remoteUser['id'] as num?)?.toInt();
    final remoteUsername = remoteUser['username'];
    final fullName = remoteUser['fullName'];
    final role = remoteUser['role'];
    if (id == null ||
        remoteUsername is! String ||
        fullName is! String ||
        role is! String) {
      return null;
    }
    final remoteHospitalId = (remoteUser['hospitalId'] as num?)?.toInt();
    var publicHospitalId = remoteHospitalId?.toString();
    var hospitalUuid = remoteUser['hospitalUuid']?.toString();
    var effectiveHospitalName = fallbackHospitalName;
    var hospitalStatus = remoteHospitalId != null ? 'APPROVED' : null;

    if (remoteHospitalId != null && role != 'STAFF') {
      try {
        final profile = await _backendApi.currentHospital();
        final profileId = profile['hospitalId']?.toString();
        if (profileId != null && profileId.isNotEmpty) {
          publicHospitalId = profileId;
        }
        hospitalUuid ??= profile['hospitalUuid']?.toString();
        final serverName = profile['name']?.toString();
        if (serverName != null && serverName.isNotEmpty) {
          effectiveHospitalName = serverName;
          await _db.settingsDao.upsertSetting('hospital_name', serverName);
        }
        final serverStatus = profile['status']?.toString();
        if (serverStatus != null && serverStatus.isNotEmpty) {
          hospitalStatus = serverStatus;
        }
      } catch (_) {}
    } else if (role == 'SUPER_ADMIN') {
      effectiveHospitalName ??= 'CareSync Platform';
      hospitalStatus = 'PLATFORM';
    }

    return SessionUser(
      id: id,
      uuid: 'backend-$id',
      username: remoteUsername,
      fullName: fullName,
      role: _displayRole(role),
      email: '',
      hospitalId: remoteHospitalId,
      publicHospitalId: publicHospitalId,
      hospitalUuid: hospitalUuid,
      hospitalName: effectiveHospitalName,
      hospitalStatus: hospitalStatus,
      backendRole: role,
      isRemote: true,
    );
  }

  Future<bool> restoreRemoteSession() async {
    await _applySavedBackendUrl();
    if (!_backendApi.isConfigured) return false;
    try {
      final remoteUser = await _backendApi.restoreAuthenticatedUser();
      if (remoteUser == null) return false;
      final sessionUser = await _buildRemoteSessionUser(remoteUser, null);
      if (sessionUser == null) return false;
      state = SessionState(
          user: sessionUser, isAuthenticated: true, isLocked: false);
      if (sessionUser.isHospitalScopedRemote &&
          sessionUser.backendRole != 'STAFF') {
        unawaited(HmsSyncService(_db, _backendApi).syncAll());
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------

final sessionProvider =
    StateNotifierProvider<SessionNotifier, SessionState>((ref) {
  final db = ref.read(appDatabaseProvider);
  return SessionNotifier(db, ref.read(backendApiClientProvider));
});

final currentUserProvider = Provider<SessionUser?>((ref) {
  return ref.watch(sessionProvider).user;
});

String _displayRole(String role) {
  return switch (role) {
    'SUPER_ADMIN' || 'HOSPITAL_SUPER_ADMIN' => 'Super Admin',
    'ADMIN' || 'HOSPITAL_ADMIN' => 'Admin',
    'LAB_TECHNICIAN' => 'Lab Technician',
    'PHARMACIST' => 'Pharmacist',
    'ACCOUNTS' => 'Accounts',
    'DOCTOR' => 'Doctor',
    'NURSE' => 'Nurse',
    'RECEPTIONIST' => 'Receptionist',
    'STAFF' => 'Staff',
    _ => role,
  };
}
