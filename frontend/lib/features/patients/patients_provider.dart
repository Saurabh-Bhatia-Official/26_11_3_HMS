import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/core/auth/online_hospital_session.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/patient_api_client.dart';
import 'package:hospital_management/data/repositories/patient_repository_impl.dart';
import 'package:hospital_management/data/sync/patient_sync_coordinator.dart';
import 'package:hospital_management/domain/entities/patient.dart';
import 'package:hospital_management/domain/entities/patient_allergy.dart';
import 'package:hospital_management/domain/repositories/patient_repository.dart';

// ── Repository provider ────────────────────────────────────────────────────

/// Provides the singleton [PatientRepository] backed by [AppDatabase].
final patientRepositoryProvider = Provider<PatientRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final hospitalKey = ref.watch(activeHospitalKeyProvider);
  return PatientRepositoryImpl(
    db,
    hospitalKey: hospitalKey,
    activeHospitalKeyResolver: createActiveHospitalKeyReader(
      ref,
      initialHospitalKey: hospitalKey,
    ),
  );
});

final patientSyncCoordinatorProvider = Provider<PatientSyncCoordinator>((ref) {
  var latestSession = ref.read(sessionProvider);
  ref.listen<SessionState>(sessionProvider, (_, next) {
    latestSession = next;
  });
  ref.onDispose(() {
    latestSession = SessionState.initial;
  });
  return PatientSyncCoordinator(
    ref.watch(appDatabaseProvider),
    ref.read(patientApiClientProvider),
    ref.read(onlineHospitalSessionProvider.notifier),
    sessionReader: () => latestSession,
    backendApi: ref.watch(backendApiClientProvider),
  );
});

bool _hasRemotePatientSyncSession(Ref ref) {
  if (ref.read(onlineHospitalSessionProvider).isAuthenticated) {
    return true;
  }
  final session = ref.read(sessionProvider);
  final user = session.user;
  return session.isAuthenticated &&
      (user?.isHospitalScopedRemote ?? false) &&
      ref.read(backendApiClientProvider).isConfigured;
}

/// Last patient-sync notice for the patient mutation UI. A failed remote sync
/// must be visible without making a successful local save look like a failure.
final patientSyncNoticeProvider = StateProvider<String?>((ref) => null);

Future<PatientSyncResult?> _syncIfOnline(Ref ref) async {
  if (!_hasRemotePatientSyncSession(ref)) {
    ref.read(patientSyncNoticeProvider.notifier).state = null;
    return null;
  }

  // A patient is committed to the local database before network sync begins.
  // Keep the remote outcome visible without turning a recoverable network
  // failure into a failed registration (which can cause duplicate re-entry).
  final result = await ref.read(patientSyncCoordinatorProvider).synchronize();
  ref.read(patientSyncNoticeProvider.notifier).state = result.error;
  return result;
}

// ── Search / list providers ────────────────────────────────────────────────

/// Holds the current search query string for the patient list screen.
final patientSearchQueryProvider = StateProvider<String>((ref) => '');

/// Current page index (0-based) for patient list pagination.
final patientListPageProvider = StateProvider<int>((ref) => 0);

const _kPageSize = 20;

/// Provides the paginated, searched list of patients.
///
/// Automatically re-fetches when [patientSearchQueryProvider] or
/// [patientListPageProvider] changes.
final patientListProvider =
    FutureProvider.autoDispose<List<Patient>>((ref) async {
  final hospitalKey = ref.watch(activeHospitalKeyProvider);
  if (!TenantScope.isScopedHospitalKey(hospitalKey)) {
    return const <Patient>[];
  }
  final guard = TenantLiveGuard(ref, hospitalKey);

  final onlineSession = ref.watch(onlineHospitalSessionProvider);
  final hmsSession = ref.watch(sessionProvider);
  final backendConfigured = ref.watch(backendApiClientProvider).isConfigured;
  final online = onlineSession.isAuthenticated ||
      (hmsSession.isAuthenticated &&
          (hmsSession.user?.isHospitalScopedRemote ?? false) &&
          backendConfigured);
  final query = ref.watch(patientSearchQueryProvider);
  final page = ref.watch(patientListPageProvider);
  final repo = ref.watch(patientRepositoryProvider);
  final trimmedQuery = query.trim();

  // Do NOT block displaying locally cached patients while waiting for remote sync.
  // Trigger background sync only on the default unfiltered first page.
  if (online && trimmedQuery.isEmpty && page == 0) {
    unawaited(() async {
      try {
        final syncResult =
            await ref.read(patientSyncCoordinatorProvider).synchronize();
        if (guard.isStillActive) {
          ref.read(patientSyncNoticeProvider.notifier).state = syncResult.error;
        }
      } catch (error) {
        if (guard.isStillActive) {
          ref.read(patientSyncNoticeProvider.notifier).state =
              'Patient data remains saved locally. Retry failed: $error';
        }
      }
    }());
  }

  final patients = trimmedQuery.isEmpty
      ? await repo.getAll(limit: _kPageSize, offset: page * _kPageSize)
      : await repo.search(trimmedQuery,
          limit: _kPageSize, offset: page * _kPageSize);
  guard.assertStillActive(
    'Discarded stale patient list result after hospital switch.',
  );
  return patients;
});

// ── Single patient providers ───────────────────────────────────────────────

/// Fetches a single patient by ID. Suitable for profile / edit screens.
final selectedPatientProvider =
    FutureProvider.family.autoDispose<Patient?, int>((ref, id) async {
  final hospitalKey = ref.watch(activeHospitalKeyProvider);
  if (!TenantScope.isScopedHospitalKey(hospitalKey)) return null;
  final guard = TenantLiveGuard(ref, hospitalKey);
  final repo = ref.watch(patientRepositoryProvider);
  final patient = await repo.findById(id);
  guard.assertStillActive(
    'Discarded stale patient detail after hospital switch.',
  );
  return patient;
});

/// Fetches allergies for the given patient ID.
final patientAllergiesProvider = FutureProvider.family
    .autoDispose<List<PatientAllergy>, int>((ref, patientId) async {
  final hospitalKey = ref.watch(activeHospitalKeyProvider);
  if (!TenantScope.isScopedHospitalKey(hospitalKey)) {
    return const <PatientAllergy>[];
  }
  final guard = TenantLiveGuard(ref, hospitalKey);
  final repo = ref.watch(patientRepositoryProvider);
  final allergies = await repo.getAllergies(patientId);
  guard.assertStillActive(
    'Discarded stale patient allergies after hospital switch.',
  );
  return allergies;
});

// ── Mutation notifier ──────────────────────────────────────────────────────

/// Encapsulates create / update / soft-delete operations so the UI can
/// observe loading / error state without coupling to async directly.
class PatientMutationNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  PatientRepository get _repo => ref.read(patientRepositoryProvider);

  Future<void> _recordPatientAudit({
    required String action,
    required String details,
    required String hospitalKey,
  }) async {
    try {
      final user = ref.read(sessionProvider).user;
      final actor = (user?.username.trim().isNotEmpty == true)
          ? user!.username.trim()
          : 'system';
      await ref.read(appDatabaseProvider).hmsDao.insertAuditLog(
            actor,
            action,
            'Patient',
            details,
            hospitalKey: hospitalKey,
          );
    } catch (e) {
      debugPrint('Audit log write failed: $e');
    }
  }

  Future<Patient> createPatient(Patient patient) async {
    final guard = TenantRequestGuard(ref.read(activeHospitalKeyProvider));
    if (!guard.hasValidScope) {
      throw const TenantContextException(
        'An active hospital is required to create a patient.',
      );
    }
    state = const AsyncLoading();
    try {
      final created = await _repo.create(patient);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        throw const TenantContextException(
          'Active hospital changed during patient creation.',
        );
      }
      await _recordPatientAudit(
        action: 'CREATE',
        details: 'Registered patient record (${created.uhid})',
        hospitalKey: guard.capturedHospitalKey!,
      );
      ref.invalidate(patientListProvider);
      await _syncIfOnline(ref);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        throw const TenantContextException(
          'Active hospital changed during patient synchronization.',
        );
      }
      final syncState = await ref
          .read(appDatabaseProvider)
          .patientSyncDao
          .syncState(created.uuid, hospitalKey: guard.capturedHospitalKey!);
      state = const AsyncData(null);
      return created.copyWith(syncState: syncState);
    } catch (e, st) {
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = AsyncError(e, st);
      }
      rethrow;
    }
  }

  Future<Patient> updatePatient(Patient patient) async {
    final guard = TenantRequestGuard(ref.read(activeHospitalKeyProvider));
    if (!guard.hasValidScope) {
      throw const TenantContextException(
        'An active hospital is required to update a patient.',
      );
    }
    state = const AsyncLoading();
    try {
      final updated = await _repo.update(patient);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        throw const TenantContextException(
          'Active hospital changed during patient update.',
        );
      }
      await _recordPatientAudit(
        action: 'UPDATE',
        details: 'Updated patient record (${updated.uhid})',
        hospitalKey: guard.capturedHospitalKey!,
      );
      ref.invalidate(patientListProvider);
      ref.invalidate(selectedPatientProvider(patient.id));
      await _syncIfOnline(ref);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        throw const TenantContextException(
          'Active hospital changed during patient synchronization.',
        );
      }
      final syncState = await ref
          .read(appDatabaseProvider)
          .patientSyncDao
          .syncState(updated.uuid, hospitalKey: guard.capturedHospitalKey!);
      state = const AsyncData(null);
      return updated.copyWith(syncState: syncState);
    } catch (e, st) {
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = AsyncError(e, st);
      }
      rethrow;
    }
  }

  Future<void> deletePatient(int id) async {
    final guard = TenantRequestGuard(ref.read(activeHospitalKeyProvider));
    if (!guard.hasValidScope) {
      throw const TenantContextException(
        'An active hospital is required to archive a patient.',
      );
    }
    state = const AsyncLoading();
    try {
      await _repo.softDelete(id);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        throw const TenantContextException(
          'Active hospital changed during patient archive.',
        );
      }
      await _recordPatientAudit(
        action: 'ARCHIVE',
        details: 'Archived patient record (id: $id)',
        hospitalKey: guard.capturedHospitalKey!,
      );
      ref.invalidate(patientListProvider);
      await _syncIfOnline(ref);
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = const AsyncData(null);
      }
    } catch (e, st) {
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = AsyncError(e, st);
      }
      rethrow;
    }
  }

  Future<void> setPatientStatus(int id, String status) async {
    final guard = TenantRequestGuard(ref.read(activeHospitalKeyProvider));
    if (!guard.hasValidScope) {
      throw const TenantContextException(
        'An active hospital is required to update patient status.',
      );
    }
    state = const AsyncLoading();
    try {
      await _repo.changeStatus(id, status);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        throw const TenantContextException(
          'Active hospital changed during status update.',
        );
      }
      ref.invalidate(patientListProvider);
      ref.invalidate(selectedPatientProvider(id));
      await _syncIfOnline(ref);
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = const AsyncData(null);
      }
    } catch (e, st) {
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = AsyncError(e, st);
      }
      rethrow;
    }
  }
}

final patientMutationProvider =
    AsyncNotifierProvider<PatientMutationNotifier, void>(
        PatientMutationNotifier.new);

// ── Allergy mutation notifier ──────────────────────────────────────────────

class AllergyMutationNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  PatientRepository get _repo => ref.read(patientRepositoryProvider);

  Future<void> addAllergy(PatientAllergy allergy) async {
    final guard = TenantRequestGuard(ref.read(activeHospitalKeyProvider));
    if (!guard.hasValidScope) {
      throw const TenantContextException(
        'An active hospital is required to add an allergy.',
      );
    }
    state = const AsyncLoading();
    try {
      await _repo.addAllergy(allergy);
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = const AsyncData(null);
        ref.invalidate(patientAllergiesProvider(allergy.patientId));
      }
    } catch (e, st) {
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = AsyncError(e, st);
      }
      rethrow;
    }
  }

  Future<void> deleteAllergy(int allergyId, int patientId) async {
    final guard = TenantRequestGuard(ref.read(activeHospitalKeyProvider));
    if (!guard.hasValidScope) {
      throw const TenantContextException(
        'An active hospital is required to delete an allergy.',
      );
    }
    state = const AsyncLoading();
    try {
      await _repo.deleteAllergy(allergyId);
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = const AsyncData(null);
        ref.invalidate(patientAllergiesProvider(patientId));
      }
    } catch (e, st) {
      if (guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
        state = AsyncError(e, st);
      }
      rethrow;
    }
  }
}

final allergyMutationProvider =
    AsyncNotifierProvider<AllergyMutationNotifier, void>(
        AllergyMutationNotifier.new);
