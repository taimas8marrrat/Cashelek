import 'dart:convert';
import 'dart:io';

import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/planning_service.dart';
import 'package:cashelek/data/report_service.dart';
import 'package:cashelek/data/transfer_people.dart';
import 'package:cashelek/import/import_rules.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('names as banks write them', () {
    expect(personLabel('Сауле Д.'), 'Сауле Д.');
    expect(personKey('Артём К.'), 'АРТЕМ К');
    expect(personKey('Артем  К'), 'АРТЕМ К');
    expect(personKey('Тестов Тест Тестович . Безвозмездный перевод'), 'ТЕСТОВ ТЕСТ ТЕСТОВИЧ');
    expect(personKey('Анна-Мария С.'), 'АННА-МАРИЯ С');
    expect(personKey('əсел К.'), isNull);
    expect(personKey('Əсел К.'), 'ӘСЕЛ К');
    for (final text in [
      'Перевод на другую карту',
      'Перевод с карты на карту',
      'Kaspi Gold',
      'На карту Halyk',
      '',
    ]) {
      expect(personKey(text), isNull, reason: text);
    }
    expect(looksLikePerson('Артём К.'), isTrue);
    expect(looksLikePerson('Avtobys. Пополнение баланса'), isFalse);
  });

  group('answers', () {
    late AppDatabase db;
    late LedgerService ledger;
    late PlanningService planning;
    late ReportService reports;
    late TransferPeopleService service;
    late int card;
    late int people;
    final now = DateTime(2026, 12, 30, 12);

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      ledger = LedgerService(db, clock: () => now);
      planning = PlanningService(db, clock: () => now);
      reports = ReportService(db, ledger, planning, clock: () => now);
      service = TransferPeopleService(db, clock: () => now);
      card = await ledger.createAccount(name: 'Карта', opening: const Money(100000000));
      people = (await ledger.listCategories())
          .firstWhere((c) => c.nameKey == 'transfersToPeople')
          .id;
    });
    tearDown(() => db.close());

    Future<void> send(String to, int amount, int day, {int? category}) => ledger.addTransaction(
          accountId: card,
          type: TxType.expense,
          amount: Money(amount),
          occurredAt: DateTime(2026, 12, day),
          categoryId: category,
          note: to,
        );

    Future<(TransferPeople, TransferStats)> load() async {
      final p = await TransferPeople.load(db);
      return (
        p,
        p.stats(await ledger.listTransactions(), (t) => (minor: t.amountMinor, currency: 'KZT')),
      );
    }

    test('count, sum, the most frequent one and the unnamed', () async {
      for (final d in [1, 5, 9]) {
        await send('Айгерим К.', 100000, d, category: people);
      }
      await send('Болат С.', 900000, 3, category: people);
      await send('Перевод на другую карту', 5000, 4);
      await send('Магазин', 7000, 4);
      final (p, s) = await load();
      expect(s.count, 5);
      expect(s.totalMinor, 1205000);
      expect(s.people.first.label, 'Болат С.');
      expect(s.mostFrequent!.label, 'Айгерим К.');
      expect(s.unknownCount, 1);
      expect(p.question(s, now)!.label, 'Айгерим К.');
    });

    test('own money is no spending anywhere, and the balance stays', () async {
      for (final d in [1, 5, 9]) {
        await send('Таймас М.', 100000, d, category: people);
      }
      await planning.setBudget(people, const Money(1000000));
      final balance = await ledger.accountBalance(card);
      final (p, s) = await load();
      await service.answer(s.people.single.key, TransferMeaning.own, s.people.single.operations);
      expect((await reports.monthSummary(now)).expenseMinor, 0);
      expect((await planning.budgetStatuses(now)).single.spentMinor, 0);
      expect(await ledger.accountBalance(card), balance);
      final (after, stats) = await load();
      expect(stats.count, 0);
      expect(after.question(stats, now), isNull);
      expect(p.answers, isEmpty);
      // The name is not in the log.
      expect((await ledger.listAudit()).first.detailsJson, isNot(contains('Таймас')));

      await service.answer(s.people.single.key, TransferMeaning.help, const []);
      expect((await reports.monthSummary(now)).expenseMinor, 300000);
    });

    test('a loan stays on its operations and is not a habit', () async {
      for (final d in [1, 5, 9]) {
        await send('Айгерим К.', 100000, d, category: people);
      }
      final (_, s) = await load();
      await service.answer(s.people.single.key, TransferMeaning.lent, s.people.single.operations);
      await send('Айгерим К.', 50000, 20, category: people);
      final (p, after) = await load();
      expect(after.lentMinor, 300000);
      expect(after.totalMinor, 350000);
      final last = after.people.single.operations.firstWhere((t) => t.amountMinor == 50000);
      expect(p.meaningOf(last), isNull);
    });

    test('one question a week, and a skipped person is not asked again', () async {
      for (final name in ['Айгерим К.', 'Болат С.']) {
        for (final d in [1, 5, 9]) {
          await send(name, 100000, d, category: people);
        }
      }
      var (p, s) = await load();
      final first = p.question(s, now)!;
      await service.answer(first.key, null, first.operations);
      (p, s) = await load();
      expect(p.question(s, now), isNull);
      final second = p.question(s, now.add(const Duration(days: 8)))!;
      expect(second.key, isNot(first.key));
    });

    test('a backup keeps the answers, and an older one is accepted', () async {
      await service.answer('АЙГЕРИМ К', TransferMeaning.help, const []);
      final deadline = await planning.createDeadline(
        title: 'Аренда', dueDate: now, amount: const Money(100));
      final paid = await ledger.addTransaction(
        accountId: card, type: TxType.expense, amount: const Money(100), occurredAt: now);
      await planning.completeDeadline(deadline, transactionId: paid);
      await planning.createGoal(name: 'Цель', target: const Money(100));

      final text = await reports.exportBackup();
      await reports.eraseAll();
      expect(await db.select(db.counterparties).get(), isEmpty);
      await reports.restoreBackup(text);
      expect((await db.select(db.counterparties).get()).single.meaning, TransferMeaning.help);
      expect((await ledger.listTransactions()).single.deadlineId, deadline);

      final old = jsonDecode(text) as Map<String, dynamic>
        ..remove('counterparties')
        ..['schema'] = 5;
      for (final (table, fields) in [
        ('accounts', ['forSpending']),
        ('transactions', ['meaning', 'deadlineId']),
        ('goals', ['inAccounts']),
      ]) {
        for (final row in old[table] as List) {
          fields.forEach((row as Map).remove);
        }
      }
      await reports.restoreBackup(jsonEncode(old));
      expect((await ledger.listTransactions()).single.deadlineId, isNull);
      expect(await db.select(db.counterparties).get(), isEmpty);
    });

    test('undoing "paid" frees the expense; a deadline can be edited', () async {
      final id = await planning.createDeadline(
        title: 'Аренда', dueDate: DateTime(2026, 1, 31), amount: const Money(100), repeatMonthly: true);
      final before = (await planning.openDeadlines()).single;
      final paid = await ledger.addTransaction(
        accountId: card, type: TxType.expense, amount: const Money(100), occurredAt: now);
      await planning.completeDeadline(id, transactionId: paid);
      await planning.reopenDeadline(before, transactionId: paid);
      expect((await ledger.listTransactions()).single.deadlineId, isNull);
      await planning.completeDeadline(id);
      final february = (await planning.openDeadlines()).single;
      expect(february.dueDate, DateTime(2026, 2, 28));
      await planning.updateDeadline(id,
          title: 'Аренда', dueDate: february.dueDate, amount: const Money(200), repeatMonthly: true);
      expect((await planning.openDeadlines()).single.repeatDay, 31);
    });
  });

  test('a database of version 5 is upgraded with its rows', () async {
    final db = AppDatabase(NativeDatabase.memory(setup: (raw) {
      raw.execute(File('test/fixtures/schema_v5.sql').readAsStringSync());
      raw.execute(
          "INSERT INTO accounts (name, currency, owner_kind, created_at) VALUES ('Карта', 'KZT', 'mine', 0)");
      raw.execute(
          "INSERT INTO goals (name, target_minor, currency, created_at) VALUES ('Цель', 100, 'KZT', 0)");
      raw.execute("INSERT INTO transactions (account_id, type, amount_minor, occurred_at, created_at, updated_at) "
          "VALUES (1, 'expense', 100, 0, 0, 0)");
      raw.execute('PRAGMA user_version = 5');
    }));
    addTearDown(db.close);
    expect((await db.select(db.accounts).get()).single.forSpending, isNull);
    expect((await db.select(db.goals).get()).single.inAccounts, isNull);
    final t = (await db.select(db.transactions).get()).single;
    expect(t.meaning, isNull);
    expect(t.deadlineId, isNull);
    expect(await db.select(db.counterparties).get(), isEmpty);
  });
}
