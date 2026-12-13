import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/data/currency.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/planning_service.dart';
import 'package:cashelek/data/report_service.dart';

void main() {
  late AppDatabase db;
  late LedgerService ledger;
  late PlanningService planning;
  late ReportService reports;
  final now = DateTime(2026, 12, 12, 18);

  Future<int> categoryId(String key) async {
    final rows = await ledger.listCategories();
    return rows.firstWhere((c) => c.nameKey == key).id;
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    ledger = LedgerService(db, clock: () => now);
    planning = PlanningService(db, clock: () => now);
    reports = ReportService(db, ledger, planning, clock: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  group('currency', () {
    test('rate parsing and formatting', () {
      expect(parseRateMicro('485,5'), 485500000);
      expect(parseRateMicro('0.0021'), 2100);
      expect(parseRateMicro('abc'), isNull);
      expect(parseRateMicro('0'), isNull);
      expect(formatRateMicro(485500000), '485.5');
      expect(formatRateMicro(500000000), '500');
    });

    test('conversion needs a rate', () async {
      final conv = await planning.converter();
      expect(conv.toBase(1000, 'KZT'), 1000);
      expect(conv.toBase(1000, 'USD'), isNull);
      await planning.setRate('usd', 500000000);
      final next = await planning.converter();
      expect(next.toBase(1000, 'USD'), 500000);
    });

    test('invalid rate is rejected', () async {
      expect(() => planning.setRate('KZT', 1), throwsA(isA<LedgerException>()));
      expect(() => planning.setRate('USD', 0), throwsA(isA<LedgerException>()));
    });
  });

  group('budgets', () {
    test('spent counts only that month, that category, expenses', () async {
      final account = await ledger.createAccount(name: 'Kaspi');
      final cafe = await categoryId('cafe');
      final transport = await categoryId('transport');
      await planning.setBudget(cafe, const Money(1000000));

      Future<void> expense(int cat, int minor, DateTime d) =>
          ledger.addTransaction(
            accountId: account,
            type: TxType.expense,
            amount: Money(minor),
            occurredAt: d,
            categoryId: cat,
          );
      await expense(cafe, 300000, DateTime(2026, 12, 3));
      await expense(cafe, 200000, DateTime(2026, 12, 20));
      await expense(cafe, 999900, DateTime(2026, 11, 30));
      await expense(transport, 50000, DateTime(2026, 12, 4));

      final list = await planning.budgetStatuses(DateTime(2026, 12, 15));
      expect(list.length, 1);
      expect(list.first.spentMinor, 500000);
      expect(list.first.leftMinor, 500000);
      expect(list.first.isOver, isFalse);

      await expense(cafe, 600000, DateTime(2026, 12, 21));
      final over = await planning.budgetStatuses(DateTime(2026, 12, 15));
      expect(over.first.isOver, isTrue);
    });

    test('a second limit for the same category updates the first', () async {
      final cafe = await categoryId('cafe');
      final a = await planning.setBudget(cafe, const Money(100000));
      final b = await planning.setBudget(cafe, const Money(250000));
      expect(a, b);
      final list = await planning.budgetStatuses(DateTime(2026, 12));
      expect(list.single.limitMinor, 250000);
    });

    test('income categories cannot have a limit', () async {
      final salary = await categoryId('salary');
      expect(
        () => planning.setBudget(salary, const Money(100)),
        throwsA(isA<LedgerException>()),
      );
    });

    test('foreign currency is converted, missing rate is reported', () async {
      final usd = await ledger.createAccount(name: 'USD', currency: 'USD');
      final cafe = await categoryId('cafe');
      await planning.setBudget(cafe, const Money(1000000));
      await ledger.addTransaction(
        accountId: usd,
        type: TxType.expense,
        amount: const Money(1000),
        occurredAt: DateTime(2026, 12, 5),
        categoryId: cafe,
      );
      final without = await planning.budgetStatuses(DateTime(2026, 12));
      expect(without.single.spentMinor, 0);
      expect(without.single.missingRates, {'USD'});

      await planning.setRate('USD', 500000000);
      final withRate = await planning.budgetStatuses(DateTime(2026, 12));
      expect(withRate.single.spentMinor, 500000);
      expect(withRate.single.missingRates, isEmpty);
    });
  });

  group('goals', () {
    test('saving and withdrawing', () async {
      final id = await planning.createGoal(
        name: 'Phone',
        target: const Money(10000000),
        dueDate: DateTime(2027, 3, 12),
      );
      await planning.addToGoal(id, const Money(2500000));
      await planning.addToGoal(id, const Money(-500000));
      final goal = (await planning.listGoals()).single;
      expect(goal.savedMinor, 2000000);
      expect(goal.ratio, closeTo(0.2, 1e-9));
      expect(goal.isDone, isFalse);
      // 8 000 000 left, 4 months (Dec 12 -> Mar 12 inclusive).
      expect(goal.monthlyNeededMinor(now), 2000000);
    });

    test('cannot withdraw more than saved', () async {
      final id = await planning.createGoal(name: 'A', target: const Money(1000));
      await planning.addToGoal(id, const Money(500));
      expect(
        () => planning.addToGoal(id, const Money(-501)),
        throwsA(isA<LedgerException>()),
      );
    });
  });

  group('deadlines', () {
    test('monthly deadline moves forward, single one closes', () async {
      final monthly = await planning.createDeadline(
        title: 'Rent',
        dueDate: DateTime(2026, 12, 25),
        amount: const Money(15000000),
        repeatMonthly: true,
      );
      final single = await planning.createDeadline(
        title: 'Fine',
        dueDate: DateTime(2026, 12, 20),
      );
      await planning.completeDeadline(monthly);
      await planning.completeDeadline(single);
      final open = await planning.openDeadlines();
      expect(open.length, 1);
      expect(open.single.title, 'Rent');
      expect(open.single.dueDate, DateTime(2027, 1, 25));
    });
  });

  group('reports', () {
    test('month summary ignores transfers and other months', () async {
      final a = await ledger.createAccount(name: 'A');
      final b = await ledger.createAccount(name: 'B');
      final cafe = await categoryId('cafe');
      final salary = await categoryId('salary');
      await ledger.addTransaction(
        accountId: a,
        type: TxType.income,
        amount: const Money(5000000),
        occurredAt: DateTime(2026, 12, 1),
        categoryId: salary,
      );
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(120000),
        occurredAt: DateTime(2026, 12, 2),
        categoryId: cafe,
      );
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(777),
        occurredAt: DateTime(2026, 12, 3),
      );
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(999999),
        occurredAt: DateTime(2026, 11, 28),
        categoryId: cafe,
      );
      await ledger.createTransfer(
        fromAccountId: a,
        toAccountId: b,
        fromAmount: const Money(1000000),
        occurredAt: DateTime(2026, 12, 4),
      );

      final s = await reports.monthSummary(DateTime(2026, 12, 20));
      expect(s.incomeMinor, 5000000);
      expect(s.expenseMinor, 120777);
      expect(s.netMinor, 5000000 - 120777);
      expect(s.expenseByCategory.first.categoryId, cafe);
      expect(s.expenseByCategory.last.categoryId, isNull);
    });

    test('reconciliation finds and fixes a difference', () async {
      final a = await ledger.createAccount(
        name: 'A',
        opening: const Money(100000),
      );
      final r = await reports.reconcile(a, const Money(95000));
      expect(r.matches, isFalse);
      expect(r.differenceMinor, -5000);

      await reports.adjustToActual(a, const Money(95000), note: 'Adjustment');
      expect((await ledger.accountBalance(a)).minor, 95000);
      final again = await reports.reconcile(a, const Money(95000));
      expect(again.matches, isTrue);
      final audit = await ledger.listAudit();
      expect(audit.any((x) => x.action == 'reconcile'), isTrue);
    });

    test('csv escapes commas and quotes', () async {
      final a = await ledger.createAccount(name: 'Main, card');
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(12345),
        occurredAt: DateTime(2026, 12, 2),
        note: 'say "hi", ok',
      );
      final csv = await reports.exportCsv();
      final lines = csv.trim().split('\n');
      expect(lines.first, 'date;account;type;amount;currency;category;note');
      expect(lines[1], '2026-12-02;Main, card;expense;123,45;KZT;;"say ""hi"", ok"');
    });

    test('backup round trip restores everything', () async {
      final a = await ledger.createAccount(name: 'A', opening: const Money(5000));
      final b = await ledger.createAccount(name: 'B');
      final cafe = await categoryId('cafe');
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(700),
        occurredAt: DateTime(2026, 12, 2),
        categoryId: cafe,
        note: 'coffee',
      );
      await ledger.createTransfer(
        fromAccountId: a,
        toAccountId: b,
        fromAmount: const Money(1000),
        occurredAt: DateTime(2026, 12, 3),
      );
      await planning.setBudget(cafe, const Money(9000));
      await planning.setRate('USD', 500000000);
      final goal = await planning.createGoal(name: 'G', target: const Money(100));
      await planning.addToGoal(goal, const Money(40));

      final backup = await reports.exportBackup();
      final balanceA = (await ledger.accountBalance(a)).minor;

      // Change things, then restore.
      await ledger.addTransaction(
        accountId: a,
        type: TxType.income,
        amount: const Money(99999),
        occurredAt: DateTime(2026, 12, 9),
      );
      await reports.restoreBackup(backup);

      expect((await ledger.accountBalance(a)).minor, balanceA);
      expect((await ledger.accountBalance(b)).minor, 1000);
      expect((await planning.listGoals()).single.savedMinor, 40);
      expect((await planning.budgetStatuses(DateTime(2026, 12))).length, 1);
      expect((await planning.listRates()).single.currency, 'USD');
      final txs = await ledger.listTransactions();
      expect(txs.any((t) => t.note == 'coffee'), isTrue);
    });

    test('a balance correction is not income or expense', () async {
      final a = await ledger.createAccount(name: 'A');
      await reports.adjustToActual(a, const Money(50000), note: 'fix');
      final s = await reports.monthSummary(DateTime.now());
      expect(s.incomeMinor, 0);
      expect((await ledger.accountBalance(a)).minor, 50000);
    });

    test('operations of a deleted account are not counted', () async {
      final a = await ledger.createAccount(name: 'A');
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(700),
        occurredAt: DateTime(2026, 12, 2),
      );
      await ledger.deleteAccount(a);
      expect((await reports.monthSummary(DateTime(2026, 12))).expenseMinor, 0);
    });

    test('a monthly deadline on the 31st does not drift', () async {
      final id = await planning.createDeadline(
        title: 'Rent',
        dueDate: DateTime(2027, 1, 31),
        repeatMonthly: true,
      );
      await planning.completeDeadline(id);
      expect((await planning.openDeadlines()).single.dueDate, DateTime(2027, 2, 28));
      await planning.completeDeadline(id);
      expect((await planning.openDeadlines()).single.dueDate, DateTime(2027, 3, 31));
    });

    test('a broken backup changes nothing', () async {
      final a = await ledger.createAccount(name: 'A', opening: const Money(5000));
      expect(
        () => reports.restoreBackup('not json'),
        throwsA(isA<LedgerException>()),
      );
      expect(
        () => reports.restoreBackup('{"version": 99}'),
        throwsA(isA<LedgerException>()),
      );
      expect((await ledger.accountBalance(a)).minor, 5000);
    });
  });
}
