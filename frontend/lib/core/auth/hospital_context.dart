import 'package:equatable/equatable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';

/// Thrown when an operation requires a verified active hospital context
/// or attempts to access records outside the authenticated hospital scope.
class HospitalContextException implements Exception {
  const HospitalContextException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Canonical hospital ownership identity derived from the active session.
///
/// Ownership keys are namespaced so local demo IDs, backend numeric IDs,
/// and backend immutable hospital UUIDs never collide:
/// - Online with server UUID: `uuid:<lowercase-uuid>`
/// - Online with numeric ID only: `online_id:<id>`
/// - Local demo hospital: `local_id:<id>`
class HospitalContext extends Equatable {
  const HospitalContext({
    required this.hospitalKey,
    this.localNumericHospitalId,
    this.onlineHospitalId,
    this.hospitalUuid,
    required this.isOnline,
  });

  factory HospitalContext.localDemo(int hospitalId) {
    if (hospitalId < 0) {
      throw ArgumentError.value(
          hospitalId, 'hospitalId', 'Local hospital ID must be non-negative.');
    }
    return HospitalContext(
      hospitalKey: 'local_id:$hospitalId',
      localNumericHospitalId: hospitalId,
      isOnline: false,
    );
  }

  static HospitalContext? fromOnlineIdentifiers({
    String? hospitalId,
    String? hospitalUuid,
  }) {
    final cleanUuid = hospitalUuid?.trim();
    final cleanId = hospitalId?.trim();

    if (cleanUuid != null && cleanUuid.isNotEmpty) {
      if (!isValidHospitalUuid(cleanUuid)) {
        return null;
      }
      final normalizedUuid = cleanUuid.toLowerCase();
      return HospitalContext(
        hospitalKey: 'uuid:$normalizedUuid',
        onlineHospitalId:
            cleanId != null && cleanId.isNotEmpty ? cleanId : null,
        hospitalUuid: normalizedUuid,
        isOnline: true,
      );
    }

    if (cleanId != null && cleanId.isNotEmpty) {
      return HospitalContext(
        hospitalKey: 'online_id:$cleanId',
        onlineHospitalId: cleanId,
        isOnline: true,
      );
    }

    return null;
  }

  final String hospitalKey;
  final int? localNumericHospitalId;
  final String? onlineHospitalId;
  final String? hospitalUuid;
  final bool isOnline;

  static bool isValidHospitalUuid(String value) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
      ).hasMatch(value);

  /// Validates that an incoming remote patient snapshot, if it carries explicit
  /// hospital identifiers, matches [expectedHospitalKey].
  static bool snapshotMatchesHospitalKey(
    Map<String, dynamic> snapshot,
    String expectedHospitalKey,
  ) {
    final rawUuid = (snapshot['hospitalUuid'] ?? snapshot['hospital_uuid'])
        ?.toString()
        .trim();
    final rawId =
        (snapshot['hospitalId'] ?? snapshot['hospital_id'])?.toString().trim();

    if (rawUuid != null && rawUuid.isNotEmpty) {
      if (!isValidHospitalUuid(rawUuid)) return false;
      if (expectedHospitalKey != 'uuid:${rawUuid.toLowerCase()}') {
        return false;
      }
    }

    if (rawId != null && rawId.isNotEmpty) {
      if (expectedHospitalKey.startsWith('local_id:')) {
        return false;
      }
      if (expectedHospitalKey.startsWith('online_id:') &&
          expectedHospitalKey != 'online_id:$rawId') {
        return false;
      }
    }

    return true;
  }

  @override
  List<Object?> get props => [
        hospitalKey,
        localNumericHospitalId,
        onlineHospitalId,
        hospitalUuid,
        isOnline,
      ];
}

/// Source of truth for the active hospital context across online JWT sessions
/// and local/demo sessions. Never falls back to cached settings rows.
final activeHospitalContextProvider = Provider<HospitalContext?>((ref) {
  final onlineSession = ref.watch(onlineHospitalSessionProvider);

  if (onlineSession.isAuthenticated) {
    final onlineUser = onlineSession.user!;
    final onlineHospital = onlineSession.hospital!;

    return HospitalContext.fromOnlineIdentifiers(
      hospitalId: onlineHospital.hospitalId ?? onlineUser.hospitalId,
      hospitalUuid: onlineHospital.hospitalUuid ?? onlineUser.hospitalUuid,
    );
  }

  final localSession = ref.watch(sessionProvider);
  if (!localSession.isAuthenticated || localSession.user == null) {
    return null;
  }
  if (onlineSession.isRestoring) {
    return null;
  }

  final user = localSession.user!;
  if (user.isRemote) {
    return HospitalContext.fromOnlineIdentifiers(
      hospitalId: user.hospitalId?.toString(),
      hospitalUuid: user.hospitalUuid,
    );
  }

  if (user.hospitalId != null) {
    return HospitalContext.localDemo(user.hospitalId!);
  }

  if (user.role.toLowerCase().contains('super')) {
    final activeLocalHospital = ref.watch(activeHospitalProvider);
    if (activeLocalHospital != null) {
      return HospitalContext.localDemo(activeLocalHospital.id);
    }
  }

  return null;
});
