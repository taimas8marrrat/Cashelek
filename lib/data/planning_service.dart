import 'package:drift/drift.dart';

import '../core/money/money.dart';
import 'audit.dart';
import 'currency.dart';
import 'db/app_database.dart';
import 'ledger_service.dart';
import 'transfer_people.dart';

const baseCurrency = 'KZT';

class BudgetStatus {
  const BudgetStatus({
    required this.budget,
    required this.category,
    required this.spentMinor,
    required this.missingRates,
  });

  final BudgetRow budget;
  final CategoryRow category;

  /// Expenses of the month in the base currency.
  final int spentMinor;

  /// Currencies that could not be converted and are left out of the sum.
  final Set<String> missingRates;

  int get limitMinor => budget.limitMinor;
  int get leftMinor => limitMinor - spentMinor;
  double get ratio => limitMinor == 0 ? 0 : spentMinor / limitMinor;
  bool get isOver => spentMinor > limitMinor;
  bool get isNearLimit => !isOver && ratio >= 0.8;
}

class GoalStatus {
  const GoalStatus(this.goal, this.savedMinor);

  final GoalRow goal;
  final int savedMinor;

  int get leftMinor => (goal.targetMinor - savedMinor).clamp(0, goal.targetMinor);
  double get ratio =>
      goal.targetMinor == 0 ? 0 : (savedMinor / goal.targetMinor).clamp(0, 1);
  bool get isDone => savedMinor >= goal.targetMinor;

  /// Amount to put aside per month to reach the goal on time, or null when
  /// there is no due date, the goal is reached or the date has passed.
  int? monthlyNeededMinor(DateTime now) {
    final due = goal.dueDate;
    if (due == null || isDone) {
      return null;
    }
    final months = monthsUntil(due, now);
    if (months <= 0) {
      return null;
    }
    return (leftMinor / months).ceil();
  }

  static int monthsUntil(DateTime due, DateTime now) =>
      (due.year - now.year) * 12 + (due.month - now.month) + (due.day >= now.day ? 1 : 0);
}

/// Budgets, savings goals, deadlines and manual exchange rates.
class PlanningService {
  PlanningService(this._db, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;

  // ----------------------------------------------------------------- rates

  Future<CurrencyConverter> converter() async {
    final rows = await _db.select(_db.exchangeRates).get();
    return CurrencyConverter(baseCurrency, {
      for (final r in rows) r.currency: r.rateMicro,
    });
  }

  Future<List<RateRow>> listRates() {
    return (_db.select(_db.exchangeRates)
          ..orderBy([(r) => OrderingTerm.asc(r.currency)]))
        .get();
  }

  Future<void> setRate(String currency, int rateMicro) {
    final code = currency.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(code) || code == baseCurrency) {
      throw const LedgerException('invalidCurrency');
    }
    if (rateMicro <= 0) {
      throw const LedgerException('invalidRate');
    }
    return _db.transaction(() async {
      final now = _now();
      await _db.into(_db.exchangeRates).insertOnConflictUpdate(
            ExchangeRatesCompanion.insert(
              currency: code,
              rateMicro: rateMicro,
              updatedAt: now,
            ),
          );
      await writeAudit(_db, now, 'rate', code, 'update', {'rateMicro': rateMicro});
    });
  }

  // --------------------------------------------------------------- budgets

  /// Creates or changes the monthly limit of an expense category.
  Future<int> setBudget(int categoryId, Money limit) {
    if (limit.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final category = await (_db.select(_db.categories)
            ..where((c) => c.id.equals(categoryId) & c.deletedAt.isNull()))
          .getSingleOrNull();
      if (category == null) {
        throw const LedgerException('categoryNotFound');
      }
      if (category.kind != CategoryKind.expense) {
        throw const LedgerException('categoryKindMismatch');
      }
      final now = _now();
      final existing = await (_db.select(_db.budgets)
            ..where((b) => b.categoryId.equals(categoryId) & b.deletedAt.isNull()))
          .getSingleOrNull();
      if (existing != null) {
        if (existing.limitMinor != limit.minor) {
          await (_db.update(_db.budgets)..where((b) => b.id.equals(existing.id)))
              .write(BudgetsCompanion(limitMinor: Value(limit.minor)));
          await writeAudit(_db, now, 'budget', '${existing.id}', 'update', {
            'limitMinor': {'from': existing.limitMinor, 'to': limit.minor},
          });
        }
        return existing.id;
      }
      final id = await _db.into(_db.budgets).insert(
            BudgetsCompanion.insert(
              categoryId: categoryId,
              limitMinor: limit.minor,
              createdAt: now,
            ),
          );
      await writeAudit(_db, now, 'budget', '$id', 'create', {
        'categoryId': categoryId,
        'limitMinor': limit.minor,
      });
      return id;
    });
  }

  Future<void> removeBudget(int budgetId) {
    return _db.transaction(() async {
      final now = _now();
      await (_db.update(_db.budgets)..where((b) => b.id.equals(budgetId)))
          .write(BudgetsCompanion(deletedAt: Value(now)));
      await writeAudit(_db, now, 'budget', '$budgetId', 'delete', const {});
    });
  }

  /// Limits with what has been spent in the month containing [month].
  Future<List<BudgetStatus>> budgetStatuses(DateTime month) async {
    final from = DateTime(month.year, month.month);
    final to = DateTime(month.year, month.month + 1);
    final budgets = await (_db.select(_db.budgets)
          ..where((b) => b.deletedAt.isNull()))
        .get();
    if (budgets.isEmpty) {
      return const [];
    }
    final categories = {
      for (final c in await _db.select(_db.categories).get()) c.id: c,
    };
    final currencyOf = {
      for (final a in await _db.select(_db.accounts).get()) a.id: a.currency,
    };
    final conv = await converter();
    final spent = <int, int>{};
    final missing = <int, Set<String>>{};
    final people = await TransferPeople.load(_db);
    final txs = await (_db.select(_db.transactions)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.type.equals(TxType.expense.name) &
              t.isAdjustment.equals(false) &
              t.occurredAt.isBiggerOrEqualValue(from) &
              t.occurredAt.isSmallerThanValue(to)))
        .get();
    for (final t in txs) {
      final cid = t.categoryId;
      if (cid == null || people.isOwn(t)) {
        continue;
      }
      final currency = currencyOf[t.accountId] ?? baseCurrency;
      final value = conv.toBase(t.amountMinor, currency);
      if (value == null) {
        (missing[cid] ??= {}).add(currency);
      } else {
        spent[cid] = (spent[cid] ?? 0) + value;
      }
    }
    final result = [
      for (final b in budgets)
        if (categories[b.categoryId] != null)
          BudgetStatus(
            budget: b,
            category: categories[b.categoryId]!,
            spentMinor: spent[b.categoryId] ?? 0,
            missingRates: missing[b.categoryId] ?? const {},
          ),
    ];
    result.sort((a, b) => b.ratio.compareTo(a.ratio));
    return result;
  }

  // ----------------------------------------------------------------- goals

  Future<int> createGoal({
    required String name,
    required Money target,
    String currency = baseCurrency,
    DateTime? dueDate,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    if (target.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw const LedgerException('invalidCurrency');
    }
    return _db.transaction(() async {
      final now = _now();
      final id = await _db.into(_db.goals).insert(
            GoalsCompanion.insert(
              name: trimmed,
              targetMinor: target.minor,
              currency: currency,
              dueDate: Value(dueDate),
              createdAt: now,
            ),
          );
      await writeAudit(_db, now, 'goal', '$id', 'create', {
        'name': trimmed,
        'targetMinor': target.minor,
        'currency': currency,
        'dueDate': dueDate?.toIso8601String(),
      });
      return id;
    });
  }

  Future<void> updateGoal(
    int goalId, {
    required String name,
    required Money target,
    DateTime? dueDate,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    if (target.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final count = await (_db.update(_db.goals)
            ..where((g) => g.id.equals(goalId) & g.deletedAt.isNull()))
          .write(GoalsCompanion(
        name: Value(trimmed),
        targetMinor: Value(target.minor),
        dueDate: Value(dueDate),
      ));
      if (count == 0) {
        throw const LedgerException('goalNotFound');
      }
      await writeAudit(_db, _now(), 'goal', '$goalId', 'update', {
        'name': trimmed,
        'targetMinor': target.minor,
        'dueDate': dueDate?.toIso8601String(),
      });
    });
  }

  /// Whether the saved money lies on the accounts counted as free money.
  Future<void> setGoalInAccounts(int goalId, bool inAccounts) {
    return _db.transaction(() async {
      await (_db.update(_db.goals)..where((g) => g.id.equals(goalId)))
          .write(GoalsCompanion(inAccounts: Value(inAccounts)));
      await writeAudit(_db, _now(), 'goal', '$goalId', 'update', {'inAccounts': inAccounts});
    });
  }

  Future<void> setAccountForSpending(int accountId, bool counted) {
    return _db.transaction(() async {
      await (_db.update(_db.accounts)..where((a) => a.id.equals(accountId)))
          .write(AccountsCompanion(forSpending: Value(counted)));
      await writeAudit(_db, _now(), 'account', '$accountId', 'update', {'forSpending': counted});
    });
  }

  Future<void> deleteGoal(int goalId) {
    return _db.transaction(() async {
      final now = _now();
      await (_db.update(_db.goals)..where((g) => g.id.equals(goalId)))
          .write(GoalsCompanion(deletedAt: Value(now)));
      await writeAudit(_db, now, 'goal', '$goalId', 'delete', const {});
    });
  }

  /// Adds money to a goal (positive) or takes it back (negative).
  Future<void> addToGoal(int goalId, Money amount, {String note = ''}) {
    if (amount.minor == 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final goal = await (_db.select(_db.goals)
            ..where((g) => g.id.equals(goalId) & g.deletedAt.isNull()))
          .getSingleOrNull();
      if (goal == null) {
        throw const LedgerException('goalNotFound');
      }
      final saved = await _saved(goalId);
      if (saved + amount.minor < 0) {
        throw const LedgerException('invalidAmount');
      }
      final now = _now();
      await _db.into(_db.goalEntries).insert(
            GoalEntriesCompanion.insert(
              goalId: goalId,
              amountMinor: amount.minor,
              occurredAt: now,
              note: Value(note),
              createdAt: now,
            ),
          );
      await writeAudit(_db, now, 'goal', '$goalId', 'contribute', {
        'amountMinor': amount.minor,
        'note': note,
      });
    });
  }

  Future<int> _saved(int goalId) async {
    final rows = await (_db.select(_db.goalEntries)
          ..where((e) => e.goalId.equals(goalId)))
        .get();
    return rows.fold<int>(0, (s, e) => s + e.amountMinor);
  }

  Future<List<GoalStatus>> listGoals() async {
    final goals = await (_db.select(_db.goals)
          ..where((g) => g.deletedAt.isNull())
          ..orderBy([(g) => OrderingTerm.asc(g.id)]))
        .get();
    final entries = await _db.select(_db.goalEntries).get();
    final saved = <int, int>{};
    for (final e in entries) {
      saved[e.goalId] = (saved[e.goalId] ?? 0) + e.amountMinor;
    }
    return [for (final g in goals) GoalStatus(g, saved[g.id] ?? 0)];
  }

  // ------------------------------------------------------------- deadlines

  Future<int> createDeadline({
    required String title,
    required DateTime dueDate,
    Money? amount,
    String currency = baseCurrency,
    bool repeatMonthly = false,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    if (amount != null && amount.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final now = _now();
      final id = await _db.into(_db.deadlines).insert(
            DeadlinesCompanion.insert(
              title: trimmed,
              amountMinor: Value(amount?.minor),
              currency: currency,
              dueDate: DateTime(dueDate.year, dueDate.month, dueDate.day),
              repeatMonthly: Value(repeatMonthly),
              repeatDay: Value(repeatMonthly ? dueDate.day : null),
              createdAt: now,
            ),
          );
      await writeAudit(_db, now, 'deadline', '$id', 'create', {
        'title': trimmed,
        'dueDate': dueDate.toIso8601String(),
        'amountMinor': amount?.minor,
        'repeatMonthly': repeatMonthly,
      });
      return id;
    });
  }

  /// Marks a deadline as paid. A monthly one moves to the next month
  /// instead of being closed. [transactionId]: the expense that paid it.
  Future<void> completeDeadline(int id, {int? transactionId}) {
    return _db.transaction(() async {
      if (transactionId != null) {
        await (_db.update(_db.transactions)..where((t) => t.id.equals(transactionId)))
            .write(TransactionsCompanion(deadlineId: Value(id)));
      }
      final row = await (_db.select(_db.deadlines)
            ..where((d) => d.id.equals(id) & d.deletedAt.isNull()))
          .getSingleOrNull();
      if (row == null) {
        throw const LedgerException('deadlineNotFound');
      }
      final now = _now();
      if (row.repeatMonthly) {
        final day = row.repeatDay ?? row.dueDate.day;
        // Day 0 of the month after is the last day of the next month.
        final last = DateTime(row.dueDate.year, row.dueDate.month + 2, 0).day;
        final next = DateTime(
          row.dueDate.year,
          row.dueDate.month + 1,
          day < last ? day : last,
        );
        await (_db.update(_db.deadlines)..where((d) => d.id.equals(id)))
            .write(DeadlinesCompanion(dueDate: Value(next)));
        await writeAudit(_db, now, 'deadline', '$id', 'done', {
          'movedTo': next.toIso8601String(),
        });
      } else {
        await (_db.update(_db.deadlines)..where((d) => d.id.equals(id)))
            .write(DeadlinesCompanion(doneAt: Value(now)));
        await writeAudit(_db, now, 'deadline', '$id', 'done', const {});
      }
    });
  }

  Future<void> updateDeadline(
    int id, {
    required String title,
    required DateTime dueDate,
    Money? amount,
    bool repeatMonthly = false,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    if (amount != null && amount.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final row = await (_db.select(_db.deadlines)
            ..where((d) => d.id.equals(id) & d.deletedAt.isNull()))
          .getSingleOrNull();
      if (row == null) {
        throw const LedgerException('deadlineNotFound');
      }
      final day = DateTime(dueDate.year, dueDate.month, dueDate.day);
      // 31 stays 31 when only the title or the amount changes.
      final repeatDay = day == row.dueDate ? row.repeatDay ?? day.day : day.day;
      await (_db.update(_db.deadlines)..where((d) => d.id.equals(id))).write(
        DeadlinesCompanion(
          title: Value(trimmed),
          amountMinor: Value(amount?.minor),
          dueDate: Value(day),
          repeatMonthly: Value(repeatMonthly),
          repeatDay: Value(repeatMonthly ? repeatDay : null),
        ),
      );
      await writeAudit(_db, _now(), 'deadline', '$id', 'update', {
        'title': trimmed,
        'dueDate': day.toIso8601String(),
        'amountMinor': amount?.minor,
        'repeatMonthly': repeatMonthly,
      });
    });
  }

  /// Takes back "paid": [before] is the deadline as it was. [transactionId]
  /// is the expense that was marked as its payment.
  Future<void> reopenDeadline(DeadlineRow before, {int? transactionId}) {
    return _db.transaction(() async {
      if (transactionId != null) {
        await (_db.update(_db.transactions)..where((t) => t.id.equals(transactionId)))
            .write(const TransactionsCompanion(deadlineId: Value(null)));
      }
      await (_db.update(_db.deadlines)..where((d) => d.id.equals(before.id))).write(
        DeadlinesCompanion(
          dueDate: Value(before.dueDate),
          doneAt: const Value(null),
        ),
      );
      await writeAudit(_db, _now(), 'deadline', '${before.id}', 'restore', const {});
    });
  }

  Future<void> deleteRate(String currency) {
    return _db.transaction(() async {
      await (_db.delete(_db.exchangeRates)..where((r) => r.currency.equals(currency))).go();
      await writeAudit(_db, _now(), 'rate', currency, 'delete', const {});
    });
  }

  Future<void> deleteDeadline(int id) {
    return _db.transaction(() async {
      final now = _now();
      await (_db.update(_db.deadlines)..where((d) => d.id.equals(id)))
          .write(DeadlinesCompanion(deletedAt: Value(now)));
      await writeAudit(_db, now, 'deadline', '$id', 'delete', const {});
    });
  }

  /// Open deadlines, nearest first.
  Future<List<DeadlineRow>> openDeadlines() {
    return (_db.select(_db.deadlines)
          ..where((d) => d.deletedAt.isNull() & d.doneAt.isNull())
          ..orderBy([(d) => OrderingTerm.asc(d.dueDate)]))
        .get();
  }
}
