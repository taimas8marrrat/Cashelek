import 'package:drift/drift.dart';

import 'system_categories.dart';
import 'tables.dart';

export 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [
  People,
  Accounts,
  Categories,
  Transactions,
  AuditLog,
  ImportBatches,
  UserRules,
  Budgets,
  Goals,
  GoalEntries,
  Deadlines,
  ExchangeRates,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await seedSystemCategories(this, DateTime.now());
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(importBatches);
            await m.createTable(userRules);
            await m.addColumn(transactions, transactions.importBatchId);
          }
          if (from < 3) {
            await m.createTable(budgets);
            await m.createTable(goals);
            await m.createTable(goalEntries);
            await m.createTable(deadlines);
            await m.createTable(exchangeRates);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );
}
