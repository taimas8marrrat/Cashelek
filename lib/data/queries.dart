import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'db/app_database.dart';
import 'planning_service.dart';
import 'providers.dart';
import 'report_service.dart';
import '../core/money/money.dart';

/// Bumped after every write so that all read providers reload.
final revisionProvider = StateProvider<int>((ref) => 0);

extension RevisionBump on WidgetRef {
  void bump() => read(revisionProvider.notifier).state++;
}

class AccountWithBalance {
  const AccountWithBalance(this.account, this.balance);

  final AccountRow account;
  final Money balance;
}

final accountsProvider = FutureProvider<List<AccountWithBalance>>((ref) async {
  ref.watch(revisionProvider);
  final ledger = ref.watch(ledgerServiceProvider);
  final accounts = await ledger.listAccounts();
  return [
    for (final a in accounts)
      AccountWithBalance(a, await ledger.accountBalance(a.id)),
  ];
});

final categoriesProvider = FutureProvider<List<CategoryRow>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(ledgerServiceProvider).listCategories();
});

final peopleProvider = FutureProvider<List<PersonRow>>((ref) async {
  ref.watch(revisionProvider);
  final db = ref.watch(appDatabaseProvider);
  return (db.select(db.people)..where((p) => p.deletedAt.isNull())).get();
});

/// First day of the month shown in lists and reports.
final selectedMonthProvider = StateProvider<DateTime>((ref) {
  final now = DateTime.now();
  return DateTime(now.year, now.month);
});

/// Account filter of the operations list; null means all accounts.
final operationsAccountFilterProvider = StateProvider<int?>((ref) => null);

final monthTransactionsProvider =
    FutureProvider<List<TransactionRow>>((ref) async {
  ref.watch(revisionProvider);
  final month = ref.watch(selectedMonthProvider);
  final accountId = ref.watch(operationsAccountFilterProvider);
  return ref.watch(ledgerServiceProvider).listTransactions(
        accountId: accountId,
        from: month,
        to: DateTime(month.year, month.month + 1),
      );
});

final accountTransactionsProvider =
    FutureProvider.family<List<TransactionRow>, int>((ref, accountId) async {
  ref.watch(revisionProvider);
  return ref
      .watch(ledgerServiceProvider)
      .listTransactions(accountId: accountId, limit: 50);
});

final monthSummaryProvider = FutureProvider<MonthSummary>((ref) async {
  ref.watch(revisionProvider);
  final month = ref.watch(selectedMonthProvider);
  return ref.watch(reportServiceProvider).monthSummary(month);
});

/// The home screen always shows the current month, whatever month is picked
/// in lists and reports.
final currentMonthSummaryProvider = FutureProvider<MonthSummary>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(reportServiceProvider).monthSummary(DateTime.now());
});

final totalBalanceProvider =
    FutureProvider<({int totalMinor, Set<String> missingRates, bool hasOthers})>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(reportServiceProvider).totalBalance();
});

final budgetStatusesProvider = FutureProvider<List<BudgetStatus>>((ref) async {
  ref.watch(revisionProvider);
  final month = ref.watch(selectedMonthProvider);
  return ref.watch(planningServiceProvider).budgetStatuses(month);
});

/// The home screen: budgets of the current month, whatever month is picked.
final currentMonthBudgetStatusesProvider =
    FutureProvider<List<BudgetStatus>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(planningServiceProvider).budgetStatuses(DateTime.now());
});

/// With deleted ones too: old operations still need their names and currency.
final allAccountsProvider = FutureProvider<List<AccountRow>>((ref) async {
  ref.watch(revisionProvider);
  final db = ref.watch(appDatabaseProvider);
  return db.select(db.accounts).get();
});

final allCategoriesProvider = FutureProvider<List<CategoryRow>>((ref) async {
  ref.watch(revisionProvider);
  final db = ref.watch(appDatabaseProvider);
  return db.select(db.categories).get();
});

final goalsProvider = FutureProvider<List<GoalStatus>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(planningServiceProvider).listGoals();
});

final deadlinesProvider = FutureProvider<List<DeadlineRow>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(planningServiceProvider).openDeadlines();
});

final ratesProvider = FutureProvider<List<RateRow>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(planningServiceProvider).listRates();
});

final auditProvider = FutureProvider<List<AuditRow>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(ledgerServiceProvider).listAudit(limit: 300);
});

final importBatchesProvider = FutureProvider<List<ImportBatchRow>>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(importServiceProvider).listBatches();
});
