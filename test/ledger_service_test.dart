import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';

void main() {
  late AppDatabase db;
  late LedgerService ledger;
  final day = DateTime(2026, 12, 12, 12);

  Future<int> categoryId(String key) async {
    final rows = await ledger.listCategories();
    return rows.firstWhere((c) => c.nameKey == key).id;
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    ledger = LedgerService(db, clock: () => DateTime(2026, 12, 12, 18));
  });

  tearDown(() async {
    await db.close();
  });

  test('built-in categories are created with the database', () async {
    final expense = await ledger.listCategories(kind: CategoryKind.expense);
    final income = await ledger.listCategories(kind: CategoryKind.income);
    expect(expense.map((c) => c.nameKey), contains('groceries'));
    expect(expense.map((c) => c.nameKey), contains('transport'));
    expect(income.map((c) => c.nameKey), contains('bankReward'));
    expect(income.map((c) => c.nameKey), contains('incomeFromPeople'));
  });

  test('balance = opening + income - expense', () async {
    final account = await ledger.createAccount(
      name: 'Kaspi Gold',
      opening: const Money(100000),
      bankKey: 'kaspi',
    );
    await ledger.addTransaction(
      accountId: account,
      type: TxType.income,
      amount: const Money(50000),
      occurredAt: day,
    );
    await ledger.addTransaction(
      accountId: account,
      type: TxType.expense,
      amount: const Money(20000),
      occurredAt: day,
      categoryId: await categoryId('groceries'),
    );
    expect(await ledger.accountBalance(account), const Money(130000));
  });

  test('invalid input is rejected', () async {
    final account = await ledger.createAccount(name: 'Cash');
    await expectLater(
      ledger.addTransaction(
        accountId: account,
        type: TxType.expense,
        amount: Money.zero,
        occurredAt: day,
      ),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'invalidAmount')),
    );
    await expectLater(
      ledger.addTransaction(
        accountId: account,
        type: TxType.expense,
        amount: const Money(100),
        occurredAt: day,
        categoryId: await categoryId('salary'),
      ),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'categoryKindMismatch')),
    );
    await expectLater(
      ledger.addTransaction(
        accountId: 9999,
        type: TxType.income,
        amount: const Money(100),
        occurredAt: day,
      ),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'accountNotFound')),
    );
    await expectLater(
      ledger.addTransaction(
        accountId: account,
        type: TxType.transferOut,
        amount: const Money(100),
        occurredAt: day,
      ),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'useTransfer')),
    );
  });

  test('failed operation leaves no audit record', () async {
    final account = await ledger.createAccount(name: 'Cash');
    final before = (await ledger.listAudit()).length;
    await expectLater(
      ledger.addTransaction(
        accountId: account,
        type: TxType.expense,
        amount: const Money(100),
        occurredAt: day,
        categoryId: await categoryId('salary'),
      ),
      throwsA(isA<LedgerException>()),
    );
    expect((await ledger.listAudit()).length, before);
  });

  group('transfers', () {
    late int kaspi;
    late int halyk;
    late int usd;

    setUp(() async {
      kaspi = await ledger.createAccount(name: 'Kaspi', opening: const Money(100000));
      halyk = await ledger.createAccount(name: 'Halyk');
      usd = await ledger.createAccount(name: 'Freedom USD', currency: 'usd');
    });

    test('same currency moves money between accounts', () async {
      await ledger.createTransfer(
        fromAccountId: kaspi,
        toAccountId: halyk,
        fromAmount: const Money(40000),
        occurredAt: day,
      );
      expect(await ledger.accountBalance(kaspi), const Money(60000));
      expect(await ledger.accountBalance(halyk), const Money(40000));
    });

    test('smaller received amount is a fee', () async {
      await ledger.createTransfer(
        fromAccountId: kaspi,
        toAccountId: halyk,
        fromAmount: const Money(33950),
        toAmount: const Money(33900),
        occurredAt: day,
      );
      expect(await ledger.accountBalance(kaspi), const Money(66050));
      expect(await ledger.accountBalance(halyk), const Money(33900));
    });

    test('different currencies need the received amount', () async {
      await expectLater(
        ledger.createTransfer(
          fromAccountId: kaspi,
          toAccountId: usd,
          fromAmount: const Money(49500),
          occurredAt: day,
        ),
        throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'amountRequired')),
      );
      await ledger.createTransfer(
        fromAccountId: kaspi,
        toAccountId: usd,
        fromAmount: const Money(49500),
        toAmount: const Money(100),
        occurredAt: day,
      );
      expect(await ledger.accountBalance(usd), const Money(100));
    });

    test('same account is rejected', () async {
      await expectLater(
        ledger.createTransfer(
          fromAccountId: kaspi,
          toAccountId: kaspi,
          fromAmount: const Money(100),
          occurredAt: day,
        ),
        throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'sameAccount')),
      );
    });

    test('deleting one leg removes both and restore brings them back', () async {
      await ledger.createTransfer(
        fromAccountId: kaspi,
        toAccountId: halyk,
        fromAmount: const Money(40000),
        occurredAt: day,
      );
      final legs = await ledger.listTransactions();
      expect(legs, hasLength(2));

      await ledger.deleteTransaction(legs.first.id);
      expect(await ledger.listTransactions(), isEmpty);
      expect(await ledger.accountBalance(kaspi), const Money(100000));
      expect(await ledger.accountBalance(halyk), Money.zero);

      await ledger.restoreTransaction(legs.first.id);
      expect(await ledger.listTransactions(), hasLength(2));
      expect(await ledger.accountBalance(kaspi), const Money(60000));
      expect(await ledger.accountBalance(halyk), const Money(40000));
    });

    test('updating a transfer changes both legs', () async {
      final group = await ledger.createTransfer(
        fromAccountId: kaspi,
        toAccountId: halyk,
        fromAmount: const Money(40000),
        occurredAt: day,
      );
      await ledger.updateTransfer(
        group,
        fromAmount: const Money(30000),
        toAmount: const Money(30000),
      );
      expect(await ledger.accountBalance(kaspi), const Money(70000));
      expect(await ledger.accountBalance(halyk), const Money(30000));
    });

    test('a transfer leg cannot be edited as a normal transaction', () async {
      await ledger.createTransfer(
        fromAccountId: kaspi,
        toAccountId: halyk,
        fromAmount: const Money(100),
        occurredAt: day,
      );
      final leg = (await ledger.listTransactions()).first;
      await expectLater(
        ledger.updateTransaction(leg.id, note: 'x'),
        throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'useTransfer')),
      );
    });
  });

  group('audit', () {
    test('create, update and delete are recorded', () async {
      final account = await ledger.createAccount(name: 'Cash');
      final id = await ledger.addTransaction(
        accountId: account,
        type: TxType.expense,
        amount: const Money(500),
        occurredAt: day,
      );
      await ledger.updateTransaction(id, amount: const Money(700), note: 'bus');
      await ledger.deleteTransaction(id);

      final log = await ledger.listAudit();
      final actions = log
          .where((a) => a.entityType == 'transaction' && a.entityRef == '$id')
          .map((a) => a.action)
          .toList();
      expect(actions, ['delete', 'update', 'create']);

      final update = log.firstWhere((a) => a.action == 'update');
      expect(update.detailsJson, contains('amountMinor'));
      expect(update.detailsJson, contains('700'));
    });

    test('an update without changes writes nothing', () async {
      final account = await ledger.createAccount(name: 'Cash');
      final id = await ledger.addTransaction(
        accountId: account,
        type: TxType.income,
        amount: const Money(500),
        occurredAt: day,
      );
      final before = (await ledger.listAudit()).length;
      await ledger.updateTransaction(id, amount: const Money(500));
      expect((await ledger.listAudit()).length, before);
    });

    test('deleted transactions are excluded from lists and balance', () async {
      final account = await ledger.createAccount(name: 'Cash');
      final id = await ledger.addTransaction(
        accountId: account,
        type: TxType.income,
        amount: const Money(500),
        occurredAt: day,
      );
      await ledger.deleteTransaction(id);
      expect(await ledger.listTransactions(accountId: account), isEmpty);
      expect(await ledger.accountBalance(account), Money.zero);
    });
  });
}
