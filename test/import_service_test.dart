import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/import/import_service.dart';
import 'package:cashelek/import/statement_detector.dart';
import 'package:cashelek/import/statement_models.dart';

void main() {
  late AppDatabase db;
  late LedgerService ledger;
  late ImportService importer;

  Future<int> categoryId(String key) async {
    final rows = await ledger.listCategories();
    return rows.firstWhere((c) => c.nameKey == key).id;
  }

  Future<int> kaspiAccount() => ledger.createAccount(
        name: 'Kaspi Gold',
        opening: const Money(5000000),
        bankKey: 'kaspi',
      );

  Future<ImportPreview> previewKaspi(int accountId) async {
    final statement = parseStatement(
      File('test/fixtures/kaspi.txt').readAsLinesSync(),
    );
    return importer.preview(statement, accountId);
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    final clock = DateTime(2026, 12, 12, 18);
    ledger = LedgerService(db, clock: () => clock);
    importer = ImportService(db, clock: () => clock);
  });

  tearDown(() async {
    await db.close();
  });

  test('preview marks all rows fresh on an empty account', () async {
    final account = await kaspiAccount();
    final p = await previewKaspi(account);
    expect(p.rows.length, 109);
    expect(p.freshCount, 109);
    expect(p.duplicateCount, 0);
    // Bus fares are categorized by the built-in rules.
    final transport = await categoryId('transport');
    expect(
      p.rows.where((r) => r.categoryId == transport).length,
      greaterThan(5),
    );
    expect(p.needsCategoryCount, greaterThan(0));
  });

  test('commit brings the balance to the statement closing balance', () async {
    final account = await kaspiAccount();
    final p = await previewKaspi(account);
    final result = await importer.commit(p);
    expect(result.imported, 109);
    final balance = await ledger.accountBalance(account);
    expect(balance.minor, 43840000);
  });

  test('second import of the same statement finds only duplicates', () async {
    final account = await kaspiAccount();
    await importer.commit(await previewKaspi(account));
    final again = await previewKaspi(account);
    expect(again.duplicateCount, 109);
    expect(again.freshCount, 0);
    expect(
      () => importer.commit(again),
      throwsA(isA<LedgerException>()),
    );
  });

  test('an older statement imported later is not counted twice', () async {
    final account = await ledger.createAccount(
      name: 'Kaspi Gold',
      opening: Money.zero,
      bankKey: 'kaspi',
    );
    final full = await previewKaspi(account);
    final dates = full.rows.map((r) => r.row.date).toList()..sort();
    final middle = dates[dates.length ~/ 2];
    ParsedStatement part(bool Function(DateTime) wanted, int opening, DateTime from) {
      final s = full.statement;
      return ParsedStatement(
        bank: s.bank,
        rows: s.rows.where((r) => wanted(r.date)).toList(),
        checks: const [],
        periodFrom: from,
        openingMinor: opening,
      );
    }

    final openingAll = full.statement.openingMinor!;
    final openingLate = openingAll +
        full.statement.rows
            .where((r) => r.date.isBefore(middle))
            .fold<int>(0, (sum, r) => sum + r.amountMinor);

    final late = await importer.commit(
      await importer.preview(part((d) => !d.isBefore(middle), openingLate, middle), account),
      setOpening: true,
    );
    final closing = (await ledger.accountBalance(account)).minor;
    final older = await importer.commit(
      await importer.preview(part((d) => d.isBefore(middle), openingAll, dates.first), account),
      setOpening: true,
    );
    expect((await ledger.accountBalance(account)).minor, closing);

    // Undo in any order ends with the empty account it started from.
    await importer.undoBatch(late.batchId);
    await importer.undoBatch(older.batchId);
    expect((await ledger.accountBalance(account)).minor, 0);
  });

  test('undo removes the batch and allows importing again', () async {
    final account = await kaspiAccount();
    final result = await importer.commit(await previewKaspi(account));
    await importer.undoBatch(result.batchId);
    expect((await ledger.accountBalance(account)).minor, 5000000);
    expect(
      () => importer.undoBatch(result.batchId),
      throwsA(isA<LedgerException>()),
    );
    final again = await previewKaspi(account);
    expect(again.freshCount, 109);
  });

  test('a personal rule beats the built-in ones on the next import', () async {
    final account = await kaspiAccount();
    final p = await previewKaspi(account);
    final cafe = await categoryId('cafe');
    // Pick the first row with no category and teach the app its merchant.
    final target = p.rows.firstWhere(
      (r) => r.categoryId == null && !r.row.isIncome,
    );
    final rows = [
      for (final r in p.rows)
        r.index == target.index ? r.copyWith(categoryId: cafe, learnRule: true) : r,
    ];
    final result = await importer.commit(p.withRows(rows));
    expect(result.rulesLearned, 1);

    await importer.undoBatch(result.batchId);
    final next = await previewKaspi(account);
    final same = next.rows.firstWhere((r) => r.index == target.index);
    expect(same.categoryId, cafe);
    expect(same.confidence.name, 'high');
    expect(same.ruleId.startsWith('user:'), isTrue);
  });

  test('rows in another currency are skipped by default', () async {
    final account = await ledger.createAccount(
      name: 'Freedom USD',
      currency: 'USD',
      bankKey: 'freedom',
    );
    final statement = parseStatement(
      File('test/fixtures/freedom.txt').readAsLinesSync(),
    );
    final p = await importer.preview(statement, account);
    final kzt = statement.rows.where((r) => r.currency == 'KZT').length;
    expect(p.rows.where((r) => !r.include).length, greaterThanOrEqualTo(kzt));
  });

  test('link as transfer and unlink restore the originals', () async {
    final kaspi = await kaspiAccount();
    final freedom = await ledger.createAccount(name: 'Freedom', bankKey: 'freedom');
    final day = DateTime(2026, 12, 9);
    final cat = await categoryId('transfersToPeople');
    final out = await ledger.addTransaction(
      accountId: freedom,
      type: TxType.expense,
      amount: const Money(2500000),
      occurredAt: day,
      categoryId: cat,
    );
    final inc = await ledger.addTransaction(
      accountId: kaspi,
      type: TxType.income,
      amount: const Money(2500000),
      occurredAt: day,
    );

    final suggestions = await importer.suggestLinks();
    expect(suggestions.length, 1);
    expect(suggestions.first.outTransactionId, out);
    expect(suggestions.first.inTransactionId, inc);

    final before = (await ledger.accountBalance(kaspi)).minor;
    final group = await importer.linkAsTransfer(out, inc);
    // Money still moves between accounts: balances are unchanged by linking.
    expect((await ledger.accountBalance(kaspi)).minor, before);
    expect(await importer.suggestLinks(), isEmpty);
    expect(
      () => importer.linkAsTransfer(out, inc),
      throwsA(isA<LedgerException>()),
    );

    await importer.unlinkTransfer(group);
    final rows = await ledger.listTransactions(accountId: freedom);
    expect(rows.single.type, TxType.expense);
    expect(rows.single.categoryId, cat);
    expect(rows.single.transferGroupId, isNull);
  });

  test('import writes audit records', () async {
    final account = await kaspiAccount();
    final result = await importer.commit(await previewKaspi(account));
    final audit = await ledger.listAudit(limit: 500);
    expect(
      audit.where((a) => a.entityType == 'import' && a.entityRef == '${result.batchId}'),
      isNotEmpty,
    );
    expect(audit.where((a) => a.entityType == 'transaction').length, 109);
  });
}
