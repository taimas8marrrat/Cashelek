import 'db/app_database.dart';
import 'currency.dart';
import 'transfer_people.dart';

/// Totals of a period for the picture that can be shared. Only sums and
/// shares: no account names, people, merchants or card numbers.
class Recap {
  const Recap({
    required this.incomeMinor,
    required this.expenseMinor,
    required this.topExpenses,
    required this.otherExpensesMinor,
    required this.incomeByBank,
    required this.months,
    required this.previousSavedPercent,
    required this.missingRates,
  });

  final int incomeMinor;
  final int expenseMinor;

  /// Largest expense categories, biggest first. A null id: no category.
  final List<({int? categoryId, int totalMinor})> topExpenses;
  final int otherExpensesMinor;

  /// Bank (null: cash and accounts without a bank) to income, biggest first.
  final List<({String? bank, int totalMinor})> incomeByBank;

  /// The last months up to the end of the period, oldest first.
  final List<({DateTime month, int? savedPercent})> months;

  /// The same figure for the period just before, when it had income.
  final int? previousSavedPercent;

  /// Currencies without a rate; their operations are not counted.
  final Set<String> missingRates;

  int get savedMinor => incomeMinor - expenseMinor;

  /// Share of the income that was not spent; negative when more was spent
  /// than earned, null without income.
  int? get savedPercent => percentSaved(incomeMinor, expenseMinor);

  static int? percentSaved(int income, int expense) =>
      income <= 0 ? null : ((income - expense) * 100 / income).round();
}

/// [to] is the first moment after the period. [banks] limits the accounts;
/// null means all of them. Transfers between own accounts and balance
/// corrections are never counted.
Recap buildRecap({
  required List<TransactionRow> transactions,
  required List<AccountRow> accounts,
  required CurrencyConverter converter,
  required DateTime from,
  required DateTime to,
  required DateTime previousFrom,
  Set<String?>? banks,
  TransferPeople people = const TransferPeople(),
}) {
  final account = {for (final a in accounts) a.id: a};
  final missing = <String>{};
  final used = <({DateTime at, bool income, int value, int? category, String? bank})>[];
  for (final t in transactions) {
    final a = account[t.accountId];
    if (a == null ||
        t.deletedAt != null ||
        t.isAdjustment ||
        people.isOwn(t) ||
        (t.type != TxType.income && t.type != TxType.expense) ||
        (banks != null && !banks.contains(a.bankKey))) {
      continue;
    }
    final value = converter.toBase(t.amountMinor, a.currency);
    if (value == null) {
      if (!t.occurredAt.isBefore(from) && t.occurredAt.isBefore(to)) {
        missing.add(a.currency);
      }
      continue;
    }
    used.add((
      at: t.occurredAt,
      income: t.type == TxType.income,
      value: value,
      category: t.categoryId,
      bank: a.bankKey,
    ));
  }

  ({int income, int expense}) total(DateTime start, DateTime end) {
    var income = 0;
    var expense = 0;
    for (final u in used) {
      if (u.at.isBefore(start) || !u.at.isBefore(end)) {
        continue;
      }
      if (u.income) {
        income += u.value;
      } else {
        expense += u.value;
      }
    }
    return (income: income, expense: expense);
  }

  final byCategory = <int?, int>{};
  final byBank = <String?, int>{};
  for (final u in used) {
    if (u.at.isBefore(from) || !u.at.isBefore(to)) {
      continue;
    }
    if (u.income) {
      byBank[u.bank] = (byBank[u.bank] ?? 0) + u.value;
    } else {
      byCategory[u.category] = (byCategory[u.category] ?? 0) + u.value;
    }
  }
  final categories = byCategory.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final bankList = byBank.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));

  final now = total(from, to);
  final previous = total(previousFrom, from);
  final last = to.subtract(const Duration(days: 1));
  return Recap(
    incomeMinor: now.income,
    expenseMinor: now.expense,
    topExpenses: [
      for (final e in categories.take(3)) (categoryId: e.key, totalMinor: e.value),
    ],
    otherExpensesMinor: categories.skip(3).fold(0, (s, e) => s + e.value),
    incomeByBank: [
      for (final e in bankList) (bank: e.key, totalMinor: e.value),
    ],
    months: [
      for (var i = 5; i >= 0; i--)
        () {
          final month = DateTime(last.year, last.month - i);
          final t = total(month, DateTime(month.year, month.month + 1));
          return (month: month, savedPercent: Recap.percentSaved(t.income, t.expense));
        }(),
    ],
    previousSavedPercent: Recap.percentSaved(previous.income, previous.expense),
    missingRates: missing,
  );
}
