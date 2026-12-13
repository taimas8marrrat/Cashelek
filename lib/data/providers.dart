import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'db/app_database.dart';
import '../import/import_service.dart';
import '../import/pdf_text_extractor.dart';
import 'ledger_service.dart';
import 'planning_service.dart';
import 'report_service.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase(driftDatabase(
    name: 'cashelek',
    // Used by the web version only; the files are added by the web build.
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  ));
  ref.onDispose(db.close);
  return db;
});

final ledgerServiceProvider = Provider<LedgerService>((ref) {
  return LedgerService(ref.watch(appDatabaseProvider));
});

final importServiceProvider = Provider<ImportService>((ref) {
  return ImportService(ref.watch(appDatabaseProvider));
});

final planningServiceProvider = Provider<PlanningService>((ref) {
  return PlanningService(ref.watch(appDatabaseProvider));
});

final reportServiceProvider = Provider<ReportService>((ref) {
  return ReportService(
    ref.watch(appDatabaseProvider),
    ref.watch(ledgerServiceProvider),
    ref.watch(planningServiceProvider),
  );
});

final pdfTextExtractorProvider = Provider<PdfTextExtractor>((ref) {
  return const PdfrxTextExtractor();
});
