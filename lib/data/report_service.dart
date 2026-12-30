import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/money/money.dart';
import 'audit.dart';
import 'db/app_database.dart';
import 'db/system_categories.dart';
import 'ledger_service.dart';
import 'planning_service.dart';
import 'transfer_people.dart';

class CategoryTotal {
  const CategoryTotal(this.categoryId, this.totalMinor);

  /// null: operations without a category.
  final int? categoryId;
  final int totalMinor;
}

class MonthSummary {
  const MonthSummary({
    required this.month,
    required this.incomeMinor,
    required this.expenseMinor,
    required this.expenseByCategory,
    required this.incomeByCategory,
    required this.missingRates,
  });

  final DateTime month;
  final int incomeMinor;
  final int expenseMinor;
  final List<CategoryTotal> expenseByCategory;
  final List<CategoryTotal> incomeByCategory;

  /// Currencies without a rate; their operations are not in the totals.
  final Set<String> missingRates;

  int get netMinor => incomeMinor - expenseMinor;
}

class ReconcileResult {
  const ReconcileResult(this.calculatedMinor, this.actualMinor);

  final int calculatedMinor;
  final int actualMinor;

  /// Positive: the real balance is higher than the app says.
  int get differenceMinor => actualMinor - calculatedMinor;
  bool get matches => differenceMinor == 0;
}

/// Read-only reports, balance reconciliation, export and backup.
class ReportService {
  ReportService(this._db, this._ledger, this._planning,
      {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final LedgerService _ledger;
  final PlanningService _planning;
  final DateTime Function() _now;

  /// Income and expenses of one month in the base currency. Transfers
  /// between own accounts are not counted.
  Future<MonthSummary> monthSummary(DateTime month) async {
    final from = DateTime(month.year, month.month);
    final to = DateTime(month.year, month.month + 1);
    final conv = await _planning.converter();
    final currencyOf = {
      for (final a in await _db.select(_db.accounts).get()) a.id: a.currency,
    };
    final people = await TransferPeople.load(_db);
    final txs = await (_db.select(_db.transactions)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.occurredAt.isBiggerOrEqualValue(from) &
              t.occurredAt.isSmallerThanValue(to)))
        .get();

    var income = 0;
    var expense = 0;
    final incomeBy = <int?, int>{};
    final expenseBy = <int?, int>{};
    final missing = <String>{};
    for (final t in txs) {
      if (t.isAdjustment || people.isOwn(t) || (t.type != TxType.income && t.type != TxType.expense)) {
        continue;
      }
      final currency = currencyOf[t.accountId] ?? baseCurrency;
      final value = conv.toBase(t.amountMinor, currency);
      if (value == null) {
        missing.add(currency);
        continue;
      }
      if (t.type == TxType.income) {
        income += value;
        incomeBy[t.categoryId] = (incomeBy[t.categoryId] ?? 0) + value;
      } else {
        expense += value;
        expenseBy[t.categoryId] = (expenseBy[t.categoryId] ?? 0) + value;
      }
    }

    List<CategoryTotal> sorted(Map<int?, int> map) {
      final list = [for (final e in map.entries) CategoryTotal(e.key, e.value)];
      list.sort((a, b) => b.totalMinor.compareTo(a.totalMinor));
      return list;
    }

    return MonthSummary(
      month: from,
      incomeMinor: income,
      expenseMinor: expense,
      expenseByCategory: sorted(expenseBy),
      incomeByCategory: sorted(incomeBy),
      missingRates: missing,
    );
  }

  /// Total balance in the base currency: own and shared accounts. Money of
  /// other people is left out; [hasOthers] tells that there is some.
  Future<({int totalMinor, Set<String> missingRates, bool hasOthers})> totalBalance() async {
    final conv = await _planning.converter();
    final accounts = await _ledger.listAccounts();
    var total = 0;
    var hasOthers = false;
    final missing = <String>{};
    for (final a in accounts) {
      if (a.isArchived) {
        continue;
      }
      if (a.ownerKind == OwnerKind.person) {
        hasOthers = true;
        continue;
      }
      final balance = await _ledger.accountBalance(a.id);
      final value = conv.toBase(balance.minor, a.currency);
      if (value == null) {
        missing.add(a.currency);
      } else {
        total += value;
      }
    }
    return (totalMinor: total, missingRates: missing, hasOthers: hasOthers);
  }

  // ---------------------------------------------------------- reconciliation

  /// Compares the balance computed by the app with the real balance the
  /// user sees in the bank.
  Future<ReconcileResult> reconcile(int accountId, Money actual) async {
    final calculated = await _ledger.accountBalance(accountId);
    return ReconcileResult(calculated.minor, actual.minor);
  }

  /// Adds a correcting operation so that the balance equals [actual].
  /// The reason is stored in the note and in the audit log.
  Future<void> adjustToActual(
    int accountId,
    Money actual, {
    required String note,
  }) async {
    await _db.transaction(() async {
      // Read inside the transaction: a second call sees the first correction.
      final result = await reconcile(accountId, actual);
      if (result.matches) {
        return;
      }
      final diff = result.differenceMinor;
      await _ledger.addTransaction(
        accountId: accountId,
        type: diff > 0 ? TxType.income : TxType.expense,
        amount: Money(diff.abs()),
        occurredAt: _now(),
        note: note,
        isAdjustment: true,
      );
      await writeAudit(_db, _now(), 'account', '$accountId', 'reconcile', {
        'calculatedMinor': result.calculatedMinor,
        'actualMinor': result.actualMinor,
        'differenceMinor': diff,
      });
    });
  }

  // ------------------------------------------------------------------ export

  /// All active operations as CSV (semicolon separated, the format Excel
  /// expects with a Russian or Kazakh locale).
  Future<String> exportCsv({String Function(CategoryRow category)? categoryName}) async {
    final accounts = {
      for (final a in await _db.select(_db.accounts).get()) a.id: a,
    };
    final categories = {
      for (final c in await _db.select(_db.categories).get()) c.id: c,
    };
    final txs = await (_db.select(_db.transactions)
          ..where((t) => t.deletedAt.isNull())
          ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
        .get();

    String cell(String v) {
      // A leading = + - @ would run as a formula in a spreadsheet.
      final safe = RegExp(r'^[=+\-@\t\r]').hasMatch(v) ? "'$v" : v;
      return RegExp(r'[";\n\r]').hasMatch(safe)
          ? '"${safe.replaceAll('"', '""')}"'
          : safe;
    }

    String date(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    String amount(int minor) =>
        '${minor ~/ 100},${(minor % 100).toString().padLeft(2, '0')}';

    final out = StringBuffer('date;account;type;amount;currency;category;note\n');
    for (final t in txs) {
      final account = accounts[t.accountId];
      final category = t.categoryId == null ? null : categories[t.categoryId];
      final title = category == null
          ? ''
          : (categoryName?.call(category) ?? category.nameKey ?? category.name ?? '');
      out.writeln([
        date(t.occurredAt),
        cell(account?.name ?? ''),
        t.type.name,
        amount(t.amountMinor),
        account?.currency ?? '',
        cell(title),
        cell(t.note),
      ].join(';'));
    }
    return out.toString();
  }

  // ------------------------------------------------------------------ backup

  static const backupVersion = 1;

  /// Complete copy of all data as JSON text.
  Future<String> exportBackup() async {
    Future<List<Map<String, Object?>>> dump<T extends Table, D>(
      TableInfo<T, D> table,
    ) async {
      final rows = await _db.select(table).get();
      return [for (final r in rows) (r as DataClass).toJson()];
    }

    final data = <String, Object?>{
      'version': backupVersion,
      'schema': _db.schemaVersion,
      'createdAt': _now().toIso8601String(),
      'people': await dump(_db.people),
      'accounts': await dump(_db.accounts),
      'categories': await dump(_db.categories),
      'importBatches': await dump(_db.importBatches),
      'transactions': await dump(_db.transactions),
      'auditLog': await dump(_db.auditLog),
      'userRules': await dump(_db.userRules),
      'budgets': await dump(_db.budgets),
      'goals': await dump(_db.goals),
      'goalEntries': await dump(_db.goalEntries),
      'deadlines': await dump(_db.deadlines),
      'exchangeRates': await dump(_db.exchangeRates),
      'capturedNotifications': await dump(_db.capturedNotifications),
      'counterparties': await dump(_db.counterparties),
    };
    return jsonEncode(data);
  }

  /// Deletes everything and brings back the built-in categories.
  Future<void> eraseAll() {
    return _db.transaction(() async {
      await _db.customStatement('PRAGMA defer_foreign_keys = ON');
      for (final table in _tables) {
        await _db.delete(table).go();
      }
      await seedSystemCategories(_db, _now());
    });
  }

  /// Children before parents.
  List<TableInfo<Table, dynamic>> get _tables => [
        _db.counterparties,
        _db.capturedNotifications,
        _db.exchangeRates,
        _db.goalEntries,
        _db.goals,
        _db.budgets,
        _db.userRules,
        _db.auditLog,
        _db.transactions,
        _db.deadlines,
        _db.importBatches,
        _db.categories,
        _db.accounts,
        _db.people,
      ];

  /// Replaces all data with the content of a backup made by [exportBackup].
  /// Everything happens in one transaction: a broken file changes nothing.
  Future<void> restoreBackup(String text) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const LedgerException('invalidBackup');
    }
    if (decoded is! Map<String, dynamic> || decoded['version'] != backupVersion) {
      throw const LedgerException('invalidBackup');
    }
    final Map<String, dynamic> root = decoded;
    final schema = root['schema'];
    final savedCategories = root['categories'];
    // A file from a newer app, or one that would wipe everything.
    if (schema is! int ||
        schema > _db.schemaVersion ||
        savedCategories is! List ||
        savedCategories.isEmpty) {
      throw const LedgerException('invalidBackup');
    }
    List<Map<String, dynamic>> list(String key) {
      final v = root[key];
      if (v is! List) {
        throw const LedgerException('invalidBackup');
      }
      return [for (final e in v) e as Map<String, dynamic>];
    }

    try {
      await _db.transaction(() async {
        await _db.customStatement('PRAGMA defer_foreign_keys = ON');
        for (final table in _tables) {
          await _db.delete(table).go();
        }
        for (final r in list('people')) {
          await _db.into(_db.people).insert(PersonRow.fromJson(r));
        }
        for (final r in list('accounts')) {
          await _db.into(_db.accounts).insert(AccountRow.fromJson(r));
        }
        for (final r in list('categories')) {
          await _db.into(_db.categories).insert(CategoryRow.fromJson(r));
        }
        for (final r in list('importBatches')) {
          await _db.into(_db.importBatches).insert(ImportBatchRow.fromJson(r));
        }
        for (final r in list('transactions')) {
          // Backups made before schema 4 have no correction flag.
          await _db
              .into(_db.transactions)
              .insert(TransactionRow.fromJson({'isAdjustment': false, ...r}));
        }
        for (final r in list('auditLog')) {
          await _db.into(_db.auditLog).insert(AuditRow.fromJson(r));
        }
        for (final r in list('userRules')) {
          await _db.into(_db.userRules).insert(UserRuleRow.fromJson(r));
        }
        for (final r in list('budgets')) {
          await _db.into(_db.budgets).insert(BudgetRow.fromJson(r));
        }
        for (final r in list('goals')) {
          await _db.into(_db.goals).insert(GoalRow.fromJson(r));
        }
        for (final r in list('goalEntries')) {
          await _db.into(_db.goalEntries).insert(GoalEntryRow.fromJson(r));
        }
        for (final r in list('deadlines')) {
          await _db.into(_db.deadlines).insert(DeadlineRow.fromJson(r));
        }
        for (final r in list('exchangeRates')) {
          await _db.into(_db.exchangeRates).insert(RateRow.fromJson(r));
        }
        // Backups made before schema 5 have no captured notifications.
        if (root.containsKey('capturedNotifications')) {
          for (final r in list('capturedNotifications')) {
            await _db.into(_db.capturedNotifications).insert(CapturedRow.fromJson(r));
          }
        }
        // Backups made before schema 6 have no meanings of transfers.
        if (root.containsKey('counterparties')) {
          for (final r in list('counterparties')) {
            await _db.into(_db.counterparties).insert(CounterpartyRow.fromJson(r));
          }
        }
        await writeAudit(_db, _now(), 'backup', 'restore', 'restore', {
          'createdAt': root['createdAt'],
        });
      });
    } on TypeError {
      throw const LedgerException('invalidBackup');
    }
  }
}
