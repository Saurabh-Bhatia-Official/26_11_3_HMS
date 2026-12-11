/// Thrown when an operation requires an active hospital scope or attempts to
/// read or mutate data belonging to a different hospital.
class TenantContextException implements Exception {
  const TenantContextException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Pure validation helpers for canonical hospital ownership keys (`local_id:...`,
/// `online_id:...`, `uuid:...`) shared safely between data/DAO and provider layers.
class TenantScope {
  TenantScope._();

  /// Empty key reserved strictly for truly global settings entries.
  static const String globalSettingsKey = '';

  static bool isValidHospitalUuid(String value) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
      ).hasMatch(value);

  /// Returns `true` only when [key] is a canonical hospital ownership key
  /// (`uuid:...`, `online_id:...`, or `local_id:...`), rejecting `null`, empty,
  /// or quarantined values.
  static bool isScopedHospitalKey(String? key) {
    if (key == null) return false;
    final trimmed = key.trim();
    if (trimmed.isEmpty) return false;
    final colonIdx = trimmed.indexOf(':');
    if (colonIdx <= 0 || colonIdx == trimmed.length - 1) return false;
    final prefix = trimmed.substring(0, colonIdx);
    return prefix == 'uuid' || prefix == 'online_id' || prefix == 'local_id';
  }

  /// Ensures any incoming remote payload carrying explicit hospital identifiers
  /// matches [expectedHospitalKey]. Payloads without explicit hospital fields
  /// rely on the authenticated session context that requested them.
  static bool snapshotMatchesHospitalKey(
    Map<String, dynamic> snapshot,
    String expectedHospitalKey,
  ) {
    if (!isScopedHospitalKey(expectedHospitalKey)) return false;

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

  /// Validates that [key] is a canonical scoped hospital key or throws
  /// [TenantContextException]. Never falls back to an empty global key.
  static String requireScopedHospitalKey(String? key) {
    if (!isScopedHospitalKey(key)) {
      throw const TenantContextException(
        'A valid active hospitalKey is required for this operation.',
      );
    }
    return key!.trim();
  }
}
