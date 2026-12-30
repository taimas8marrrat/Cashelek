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
  CapturedNotifications,
  Counterparties,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await seedSystemCategories(this, DateTime.now());
        },
        // One transaction: a stop halfway must not leave a half-made schema.
        onUpgrade: (m, from, to) => transaction(() async {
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
          if (from < 4) {
            await m.addColumn(transactions, transactions.isAdjustment);
            // Older databases without deadlines get the column with the table.
            if (from >= 3) {
              await m.addColumn(deadlines, deadlines.repeatDay);
            }
          }
          if (from < 5) {
            await m.createTable(capturedNotifications);
          }
          if (from < 6) {
            await m.createTable(counterparties);
            await m.addColumn(accounts, accounts.forSpending);
            await m.addColumn(transactions, transactions.meaning);
            await m.addColumn(transactions, transactions.deadlineId);
            if (from >= 3) {
              await m.addColumn(goals, goals.inAccounts);
            }
          }
        }),
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );
}
