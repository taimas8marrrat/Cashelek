import 'package:cashelek/app.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/core/settings/settings_controller.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/planning_service.dart';
import 'package:cashelek/data/providers.dart';
import 'package:cashelek/data/report_service.dart';
import 'package:cashelek/import/import_rules.dart';
import 'package:cashelek/import/import_service.dart';
import 'package:cashelek/import/statement_models.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ParsedRow _row(int tenge, String text, DateTime date, {String type = 'Покупка'}) => ParsedRow(
    date: date, amountMinor: tenge * 100, currency: 'KZT', bankType: type, description: text);

ParsedStatement _statement(List<ParsedRow> rows, {StatementBank bank = StatementBank.kaspi}) =>
    ParsedStatement(bank: bank, checks: const [], rows: rows);

void main() {
  test('a learned rule fits whole words and only the same person', () {
    expect(ruleFits('АЛИ М', 'АЛИ М'), isTrue);
    expect(ruleFits('АЛИ М', 'ВАЛИ М'), isFalse);
    expect(ruleFits('АЛИ М', 'ДИАС АЛИ М'), isFalse);
    expect(ruleFits('АЛИ М', 'АЛИ МАРКЕТ'), isFalse);
    expect(ruleFits('MAGNUM', 'MAGNUM E-COM 12'), isTrue);
    expect(ruleFits('MAGNUM', 'SUPER MAGNUM'), isTrue);
    expect(ruleFits('BAR', 'BARBER SHOP'), isFalse);
    expect(ruleFits('GOOGLE *', 'GOOGLE *YOUTUBE'), isTrue);
    final cut = 'A' * 120;
    expect(ruleFits(cut, '${cut}BC'), isTrue);
  });

  group('services', () {
    late AppDatabase db;
    late LedgerService ledger;
    late ImportService importer;
    late ReportService reports;
    var now = DateTime(2026, 3, 10, 12);

    setUp(() {
      now = DateTime(2026, 3, 10, 12);
      DateTime clock() => now;
      db = AppDatabase(NativeDatabase.memory());
      ledger = LedgerService(db, clock: clock);
      importer = ImportService(db, clock: clock);
      reports = ReportService(db, ledger, PlanningService(db), clock: clock);
    });
    tearDown(() => db.close());

    Future<int> balance(int account) async => (await ledger.accountBalance(account)).minor ~/ 100;
    Future<ImportResult> load(int account, List<ParsedRow> rows) async {
      now = now.add(const Duration(minutes: 1));
      return importer.commit(await importer.preview(_statement(rows), account));
    }

    test('a statement does not move a balance corrected after its operations', () async {
      final a = await ledger.createAccount(name: 'K', opening: const Money(1000000));
      await reports.adjustToActual(a, const Money(900000), note: 'fix');

      final first = await load(a, [
        _row(-1000, 'MAGNUM', DateTime(2026, 3, 5)),
        _row(-500, 'CAFE', DateTime(2026, 3, 12)),
      ]);
      expect(await balance(a), 8500, reason: 'only the later operation counts');
      final second = await load(a, [_row(-300, 'APTEKA', DateTime(2026, 3, 4))]);
      expect(await balance(a), 8500);

      await importer.undoBatch(first.batchId);
      expect(await balance(a), 9000);
      await importer.undoBatch(second.batchId);
      expect(await balance(a), 9000);
      await load(a, [_row(-1000, 'MAGNUM', DateTime(2026, 3, 5))]);
      expect(await balance(a), 9000);
      expect((await reports.monthSummary(DateTime(2026, 3))).expenseMinor, 100000);
    });

    test('undoing and repeating an import keeps a correction made after it', () async {
      final a = await ledger.createAccount(name: 'K', opening: const Money(1000000));
      final rows = [_row(-1000, 'MAGNUM', DateTime(2026, 3, 5))];
      final batch = await load(a, rows);
      now = DateTime(2026, 3, 11);
      await reports.adjustToActual(a, const Money(700000), note: 'fix');
      await importer.undoBatch(batch.batchId);
      expect(await balance(a), 7000);
      await load(a, rows);
      expect(await balance(a), 7000);
    });

    test('the total leaves out accounts of other people and says so', () async {
      await ledger.createAccount(name: 'K', opening: const Money(1000000));
      await ledger.createAccount(
          name: 'Family', opening: const Money(200000), ownerKind: OwnerKind.shared);
      expect((await reports.totalBalance()).hasOthers, isFalse);
      final person = await ledger.createPerson(name: 'M');
      await ledger.createAccount(
        name: 'P',
        opening: const Money(5000000),
        ownerKind: OwnerKind.person,
        ownerPersonId: person,
      );
      final total = await reports.totalBalance();
      expect(total.totalMinor, 1200000);
      expect(total.hasOthers, isTrue);
    });

    test('cash is not spending; a move to a card is what the owner says', () async {
      final a = await ledger.createAccount(name: 'H', opening: const Money(1000000));
      final day = DateTime(2026, 3, 5);
      var p = await importer.preview(
        _statement([
          _row(-200, 'Снятие денег без карты TSPS 1', day, type: 'Снятие'),
          _row(-300, 'Перевод на другую карту', day, type: 'Перевод'),
          _row(-400, 'Перевод на другую карту', day, type: 'Перевод'),
        ], bank: StatementBank.halyk),
        a,
      );
      expect([for (final r in p.rows) r.ownMoney], [true, false, false]);
      expect(p.rows.first.needsCategory, isFalse);
      p = p.withRows([p.rows[0], p.rows[1].copyWith(ownMoney: true), p.rows[2]]);
      await importer.commit(p);
      expect((await reports.monthSummary(day)).expenseMinor, 40000);
      expect(await balance(a), 9100);

      // The answer can be changed later.
      final all = await ledger.listTransactions();
      final cash = all.firstWhere((t) => t.amountMinor == 20000);
      await ledger.updateTransaction(cash.id, ownMoney: false);
      expect((await reports.monthSummary(day)).expenseMinor, 60000);
      await ledger.updateTransaction(cash.id, note: 'x');
      await ledger.updateTransaction(cash.id, ownMoney: true);
      expect((await reports.monthSummary(day)).expenseMinor, 40000);
    });
  });

  for (final deleted in [false, true]) {
    testWidgets('the first edit after start keeps the category (deleted: $deleted)', (tester) async {
      SharedPreferences.setMockInitialValues({'language': 'ru'});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      final ledger = LedgerService(db);
      final a = await ledger.createAccount(name: 'Kaspi');
      final cafe = (await ledger.listCategories()).firstWhere((c) => c.nameKey == 'cafe').id;
      await ledger.addTransaction(
        accountId: a,
        type: TxType.expense,
        amount: const Money(10000),
        occurredAt: DateTime.now(),
        categoryId: cafe,
        note: 'MY NOTE',
      );
      if (deleted) {
        await (db.update(db.categories)..where((c) => c.id.equals(cafe)))
            .write(CategoriesCompanion(deletedAt: Value(DateTime.now())));
      }
      await tester.pumpWidget(ProviderScope(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWith((ref) {
          ref.onDispose(db.close);
          return db;
        }),
      ], child: const CashelekApp()));
      await tester.pumpAndSettle();
      await tester.tap(
          find.descendant(of: find.byType(NavigationBar), matching: find.text('Операции')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MY NOTE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      final t = (await ledger.listTransactions()).single;
      expect(t.categoryId, cafe);
    });
  }
}
