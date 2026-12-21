import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hospital_management/app.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/cache/tenant_cache.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/data/database/app_database.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialise the singleton database instance.
  final db = AppDatabase.instance;
  await db.open();

  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
    ],
  );
  db.activeHospitalKeyResolver =
      () => container.read(activeHospitalKeyProvider);
  container.read(tenantCacheCoordinatorProvider);

  // Restore remote session seamlessly if online backend URL & tokens are present.
  await container.read(sessionProvider.notifier).restoreRemoteSession();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const HospitalApp(),
    ),
  );
  if (kIsWeb && const bool.fromEnvironment('CARESYNC_E2E')) {
    SemanticsBinding.instance.ensureSemantics();
  }
}
