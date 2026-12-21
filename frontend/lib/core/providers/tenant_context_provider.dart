import 'package:equatable/equatable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/models/hospital_models.dart';

export 'package:hospital_management/core/providers/tenant_scope.dart'
    show TenantContextException, TenantScope;

/// Immutable canonical tenant identity derived from the active authenticated
/// session (and Super Admin local hospital selection when applicable).
///
/// Key formats never collide across local and online tenants:
/// - `uuid:<lowercase-uuid>` for online hospitals with a verified UUID
/// - `online_id:<id>` for online hospitals identified only by backend ID
/// - `local_id:<id>` for local multi-hospital branches in `hospitals`
class TenantHospitalContext extends Equatable {
  const TenantHospitalContext({
    required this.hospitalKey,
    this.localHospitalId,
    this.onlineHospitalId,
    this.hospitalUuid,
    this.hospitalName,
    required this.isOnline,
  });

  factory TenantHospitalContext.local(
    int hospitalId, {
    String? hospitalName,
  }) {
    if (hospitalId < 0) {
      throw ArgumentError.value(
        hospitalId,
        'hospitalId',
        'Local hospital ID must be non-negative.',
      );
    }
    return TenantHospitalContext(
      hospitalKey: 'local_id:$hospitalId',
      localHospitalId: hospitalId,
      hospitalName: hospitalName,
      isOnline: false,
    );
  }

  /// Empty key reserved strictly for truly global settings entries.
  static const String globalSettingsKey = '';

  static TenantHospitalContext? fromOnlineIdentifiers({
    String? hospitalId,
    String? hospitalUuid,
    String? hospitalName,
  }) {
    final cleanUuid = hospitalUuid?.trim();
    final cleanId = hospitalId?.trim();

    if (cleanUuid != null && cleanUuid.isNotEmpty) {
      if (!isValidHospitalUuid(cleanUuid)) {
        return null;
      }
      final normalizedUuid = cleanUuid.toLowerCase();
      return TenantHospitalContext(
        hospitalKey: 'uuid:$normalizedUuid',
        onlineHospitalId:
            cleanId != null && cleanId.isNotEmpty ? cleanId : null,
        hospitalUuid: normalizedUuid,
        hospitalName: hospitalName,
        isOnline: true,
      );
    }

    if (cleanId != null && cleanId.isNotEmpty) {
      return TenantHospitalContext(
        hospitalKey: 'online_id:$cleanId',
        onlineHospitalId: cleanId,
        hospitalName: hospitalName,
        isOnline: true,
      );
    }

    return null;
  }

  final String hospitalKey;
  final int? localHospitalId;
  final String? onlineHospitalId;
  final String? hospitalUuid;
  final String? hospitalName;
  final bool isOnline;

  static bool isValidHospitalUuid(String value) =>
      TenantScope.isValidHospitalUuid(value);

  /// Returns true only when [key] is a canonical hospital ownership key
  /// (`uuid:...`, `online_id:...`, or `local_id:...`), rejecting `null`, empty,
  /// or quarantined values.
  static bool isScopedHospitalKey(String? key) =>
      TenantScope.isScopedHospitalKey(key);

  /// Ensures any incoming remote payload carrying explicit hospital identifiers
  /// matches [expectedHospitalKey]. Payloads without explicit hospital fields
  /// rely on the authenticated session context that requested them.
  static bool snapshotMatchesHospitalKey(
    Map<String, dynamic> snapshot,
    String expectedHospitalKey,
  ) =>
      TenantScope.snapshotMatchesHospitalKey(snapshot, expectedHospitalKey);

  @override
  List<Object?> get props => [
        hospitalKey,
        localHospitalId,
        onlineHospitalId,
        hospitalUuid,
        hospitalName,
        isOnline,
      ];
}

/// Captures a request's originating [hospitalKey] and checks whether it is still
/// current when an asynchronous response returns.
class TenantRequestGuard {
  TenantRequestGuard(this.capturedHospitalKey);

  final String? capturedHospitalKey;

  bool get hasValidScope =>
      TenantHospitalContext.isScopedHospitalKey(capturedHospitalKey);

  bool isStillActive(String? currentHospitalKey) =>
      hasValidScope && capturedHospitalKey == currentHospitalKey;
}

/// Live Riverpod-safe request guard + key reader bound to [activeHospitalKeyProvider]
/// via `ref.listen` / `ref.onDispose`, avoiding Riverpod 3's `_didChangeDependency`
/// assertion when checking active hospital identity after a watched dependency changes.
class TenantLiveGuard {
  TenantLiveGuard(Ref ref, this._expectedHospitalKey)
      : _latestHospitalKey = _expectedHospitalKey {
    ref.listen<String?>(activeHospitalKeyProvider, (_, next) {
      if (!_disposed) {
        _latestHospitalKey = next;
      }
    });
    ref.onDispose(() {
      _disposed = true;
      _latestHospitalKey = null;
    });
  }

  final String? _expectedHospitalKey;
  String? _latestHospitalKey;
  bool _disposed = false;

  bool get isStillActive =>
      !_disposed &&
      TenantHospitalContext.isScopedHospitalKey(_expectedHospitalKey) &&
      _latestHospitalKey == _expectedHospitalKey;

  String? readLatestHospitalKey() => _disposed ? null : _latestHospitalKey;

  void assertStillActive([
    String message = 'Discarded stale response after active hospital changed.',
  ]) {
    if (!isStillActive) {
      throw TenantContextException(message);
    }
  }
}

/// Creates a live active-hospital-key reader safe across Riverpod async gaps.
String? Function() createActiveHospitalKeyReader(
  Ref ref, {
  String? initialHospitalKey,
}) {
  final tracker = TenantLiveGuard(ref, initialHospitalKey);
  return tracker.readLatestHospitalKey;
}

/// Pure resolver so both Riverpod providers and unit tests can evaluate tenant
/// context resolution without duplicating logic.
TenantHospitalContext? resolveActiveTenantContext({
  required OnlineHospitalSessionState onlineSession,
  required SessionState localSession,
  HospitalModel? activeLocalHospital,
}) {
  if (onlineSession.isAuthenticated) {
    return TenantHospitalContext.fromOnlineIdentifiers(
      hospitalId:
          onlineSession.hospital?.hospitalId ?? onlineSession.user?.hospitalId,
      hospitalUuid: onlineSession.hospital?.hospitalUuid ??
          onlineSession.user?.hospitalUuid,
      hospitalName: onlineSession.hospital?.name,
    );
  }

  if (onlineSession.isRestoring) {
    return null;
  }

  final user = localSession.user;
  if (!localSession.isAuthenticated || user == null) {
    return null;
  }

  if (user.isRemote) {
    return TenantHospitalContext.fromOnlineIdentifiers(
      hospitalId: user.hospitalId?.toString(),
      hospitalUuid: user.hospitalUuid,
      hospitalName: user.hospitalName,
    );
  }

  if (user.role.toLowerCase().contains('super')) {
    if (activeLocalHospital != null && activeLocalHospital.id > 0) {
      return TenantHospitalContext.local(
        activeLocalHospital.id,
        hospitalName: activeLocalHospital.name,
      );
    }
    if (user.hospitalId != null && user.hospitalId! >= 0) {
      return TenantHospitalContext.local(
        user.hospitalId!,
        hospitalName: user.hospitalName,
      );
    }
    return null;
  }

  if (user.hospitalId != null && user.hospitalId! >= 0) {
    return TenantHospitalContext.local(
      user.hospitalId!,
      hospitalName: user.hospitalName,
    );
  }

  return null;
}

/// Reactive source of truth for the currently active hospital tenant, implemented
/// outside `core/auth/`. Does not mutate or bypass authentication state.
final activeTenantContextProvider = Provider<TenantHospitalContext?>((ref) {
  final onlineSession = ref.watch(onlineHospitalSessionProvider);
  final localSession = ref.watch(sessionProvider);
  final activeLocalHospital = ref.watch(activeHospitalProvider);

  return resolveActiveTenantContext(
    onlineSession: onlineSession,
    localSession: localSession,
    activeLocalHospital: activeLocalHospital,
  );
});

/// Convenience provider exposing only the canonical [hospitalKey] (`null` when
/// no hospital scope is active).
final activeHospitalKeyProvider = Provider<String?>((ref) {
  return ref.watch(activeTenantContextProvider)?.hospitalKey;
});
