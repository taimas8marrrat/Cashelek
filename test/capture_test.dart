import 'package:cashelek/capture/capture_banks.dart';
import 'package:cashelek/capture/capture_service.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/planning_service.dart';
import 'package:cashelek/data/report_service.dart';
import 'package:cashelek/import/import_service.dart';
import 'package:cashelek/import/statement_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

final kaspi = captureBanks.firstWhere((b) => b.key == 'kaspi');
final halyk = captureBanks.firstWhere((b) => b.key == 'halyk');

const purchase = 'Покупка: 5 640 ₸\nНациональный Центр Тестирования\nДоступно: 637,50 ₸';
const halykPayment = 'Оплата *2156 на сумму:\n110 ₸\nДоступно: 6 080 ₸\n'
    'Пользуйтесь Halyk+ и получайте повышенные бонусы. Проверьте свою категорию Halyk+';

void main() {
  group('texts', () {
    test('Kaspi purchase, transfer and top-up', () {
      final p = parseNotification(kaspi, '', purchase)!;
      expect(p.isIncome, isFalse);
      expect(p.amountMinor, 564000);
      expect(p.description, 'Национальный Центр Тестирования');
      expect(p.balanceMinor, 63750);

      final t = parseNotification(kaspi, '', 'Перевод: 527 ₸\nИван П.\nДоступно: 110,50 ₸')!;
      expect(t.isIncome, isFalse);
      expect(t.amountMinor, 52700);
      expect(t.description, 'Иван П.');

      final top = parseNotification(
          kaspi, '', 'Пополнение: 5 350 ₸\nС карты другого банка\nДоступно: 6 277,50 ₸')!;
      expect(top.isIncome, isTrue);
      expect(top.balanceMinor, 627750);
    });

    test('the operation may stand in the title, or under another title', () {
      const rest = 'Magnum\nДоступно: 1 000 ₸';
      for (final (title, text) in [
        ('Покупка: 5 640 ₸', rest),
        ('Kaspi.kz', 'Покупка: 5 640 ₸ $rest'),
        ('Kaspi.kz', 'Покупка: 5\u00A0640 ₸\n$rest'),
      ]) {
        final p = parseNotification(kaspi, title, text)!;
        expect(p.amountMinor, 564000);
        expect(p.description, 'Magnum');
      }
    });

    test('Halyk payment with an advert, transfers out and in', () {
      final p = parseNotification(halyk, '', halykPayment)!;
      expect(p.isIncome, isFalse);
      expect(p.amountMinor, 11000);
      expect(p.balanceMinor, 608000);
      expect(p.description, '');

      final out = parseNotification(
          halyk, '', 'Перевод:\n 6 000 ₸\n Получатель: Иван Иванович П.')!;
      expect(out.isIncome, isFalse);
      expect(out.amountMinor, 600000);
      expect(out.description, 'Иван Иванович П.');

      final into = parseNotification(
          halyk, 'Иван П.', 'Отправил вам:\n 5 400 ₸\n Возврат доступен 72 часа')!;
      expect(into.isIncome, isTrue);
      expect(into.amountMinor, 540000);
      expect(into.description, 'Иван П.');
    });

    test('adverts and payments that did not go through are not read', () {
      for (final text in [
        'Получите до 50 000 ₸ бонусов',
        'Покупка: 5 640 ₸ отклонена, недостаточно средств',
        'Отмена. Покупка: 5 640 ₸',
        'Возврат покупки: 5 640 ₸',
        r'Покупка: 10 $ Shop Доступно: 637,50 ₸',
      ]) {
        expect(parseNotification(kaspi, '', text), isNull, reason: text);
      }
    });
  });

  group('records', () {
    late AppDatabase db;
    late LedgerService ledger;
    late ImportService importer;
    late CaptureService capture;
    late int account;
    final day = DateTime(2026, 12, 12, 12);
    var id = 0;

    RawNotification raw(String text, DateTime at) => RawNotification(
        id: ++id, packageName: 'x', title: '', text: text, postedAt: at);

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      DateTime clock() => DateTime(2026, 12, 12, 20);
      ledger = LedgerService(db, clock: clock);
      importer = ImportService(db, clock: clock);
      capture = CaptureService(db, ledger, importer, clock: clock);
      account = await ledger.createAccount(
          name: 'Kaspi', bankKey: 'kaspi', opening: const Money(627750));
    });

    tearDown(() => db.close());

    test('a purchase is recorded at once and waits for a category', () async {
      expect(await capture.record(kaspi, raw(purchase, day), account), isTrue);
      expect((await ledger.accountBalance(account)).minor, 63750);
      final inbox = await capture.inbox();
      expect(inbox.toReview.single.transaction.note, 'Национальный Центр Тестирования');
      expect(inbox.recorded, isEmpty);
    });

    test('the chosen category is remembered for the shop', () async {
      await capture.record(kaspi, raw(purchase, day), account);
      final education =
          (await ledger.listCategories()).firstWhere((c) => c.nameKey == 'education').id;
      await capture.confirm((await capture.inbox()).toReview.single, education);
      await capture.record(
        kaspi,
        raw('Покупка: 100 ₸\nНациональный Центр Тестирования\nДоступно: 537,50 ₸',
            day.add(const Duration(hours: 1))),
        account,
      );
      final inbox = await capture.inbox();
      expect(inbox.toReview, isEmpty);
      expect(inbox.recorded.map((o) => o.transaction.categoryId), [education, education]);
    });

    test('left without a category it does not come back', () async {
      await capture.record(halyk, raw(halykPayment, day), account);
      await capture.confirm((await capture.inbox()).toReview.single, null);
      expect((await capture.inbox()).toReview, isEmpty);
    });

    test('a repeated notification is recorded once, equal payments both', () async {
      await capture.record(kaspi, raw(purchase, day), account);
      expect(await capture.record(kaspi, raw(purchase, day), account), isFalse);
      expect(
        await capture.record(
            kaspi, raw(purchase, day.add(const Duration(minutes: 20))), account),
        isFalse,
      );
      const bus = 'Оплата *2156 на сумму: 110 ₸ Доступно: ';
      final at = day.add(const Duration(minutes: 30));
      expect(await capture.record(halyk, raw('$bus 6 080 ₸', at), account), isTrue);
      expect(await capture.record(halyk, raw('$bus 5 970 ₸', at), account), isTrue);
      expect((await ledger.listTransactions()).length, 3);
    });

    test('transfers to people get their category', () async {
      await capture.record(
          kaspi, raw('Перевод: 527 ₸\nИван П.\nДоступно: 110,50 ₸', day), account);
      await capture.record(
          halyk, raw('Перевод: 6 000 ₸ Получатель: Иван Иванович П.', day), account);
      final people = (await ledger.listCategories())
          .firstWhere((c) => c.nameKey == 'transfersToPeople')
          .id;
      final inbox = await capture.inbox();
      expect(inbox.toReview, isEmpty);
      expect(inbox.recorded.map((o) => o.transaction.categoryId), [people, people]);
    });

    test('undo takes the operation back, and undo of that returns it', () async {
      await capture.record(kaspi, raw(purchase, day), account);
      final op = (await capture.inbox()).toReview.single;
      await capture.undo(op);
      expect((await ledger.accountBalance(account)).minor, 627750);
      expect((await capture.inbox()).toReview, isEmpty);
      expect(await capture.record(kaspi, raw(purchase, day), account), isFalse);
      await capture.redo(op);
      expect((await capture.inbox()).toReview, hasLength(1));
    });

    test('an unknown text is shown, not recorded, and hidden on request', () async {
      await capture.record(kaspi, raw('Снятие: 5 000 ₸ +77011234567', day), account);
      expect(await ledger.listTransactions(), isEmpty);
      final item = (await capture.inbox()).unrecognised.single;
      expect(item.rawText, isNot(contains('77011234567')));
      await capture.dismiss(item.id);
      expect((await capture.inbox()).unrecognised, isEmpty);
    });

    test('a top-up from the own other bank is offered as a transfer', () async {
      final other = await ledger.createAccount(name: 'Halyk', bankKey: 'halyk');
      await capture.record(
          halyk, raw('Перевод: 5 350 ₸ Получатель: Я', day), other);
      await capture.record(kaspi,
          raw('Пополнение: 5 350 ₸ С карты другого банка Доступно: 6 277,50 ₸', day), account);
      final link = (await capture.inbox()).links.single;
      await importer.linkAsTransfer(link.outTransactionId, link.inTransactionId);
      expect((await capture.inbox()).toReview, isEmpty);
    });

    ParsedStatement statement(List<DateTime> days) => ParsedStatement(
          bank: StatementBank.kaspi,
          checks: const [],
          rows: [
            for (final d in days)
              ParsedRow(
                date: DateTime(d.year, d.month, d.day),
                amountMinor: -564000,
                currency: 'KZT',
                bankType: 'Покупка',
                description: 'НЦТ',
              ),
          ],
        );

    test('a statement does not double a captured payment', () async {
      await capture.record(kaspi, raw(purchase, day), account);
      // Newest first, as in statements; only the 12th was captured.
      final p = await importer.preview(
        statement([DateTime(2026, 12, 13), DateTime(2026, 12, 12), DateTime(2026, 12, 11)]),
        account,
      );
      expect(p.rows.map((r) => r.matchesManual), [false, true, false]);
    });

    test('a payment already imported from a statement is not recorded again', () async {
      await importer.commit(await importer.preview(statement([day]), account));
      await capture.record(kaspi, raw(purchase, day), account);
      expect(await ledger.listTransactions(), hasLength(1));
    });

    group('with a clock', () {
      late DateTime now;
      late int halykAccount;
      setUp(() async {
        now = DateTime(2026, 12, 12, 8);
        DateTime clock() => now;
        ledger = LedgerService(db, clock: clock);
        importer = ImportService(db, clock: clock);
        capture = CaptureService(db, ledger, importer, clock: clock);
        halykAccount = await ledger.createAccount(name: 'Halyk', bankKey: 'halyk');
      });
      Future<void> import(DateTime d) async =>
          importer.commit(await importer.preview(statement([d]), account));

      for (final (name, at, day) in [
        ('yesterday', DateTime(2026, 12, 12, 8), DateTime(2026, 12, 11)),
        ('earlier today', DateTime(2026, 12, 12, 14), DateTime(2026, 12, 12)),
      ]) {
        test('an equal payment after a statement with one from $name is recorded', () async {
          now = at;
          await import(day);
          now = DateTime(2026, 12, 12, 20);
          await capture.record(kaspi, raw(purchase, DateTime(2026, 12, 12, 18)), account);
          expect(await ledger.listTransactions(), hasLength(2));
          expect((await capture.inbox()).toReview, hasLength(1));
        });
      }

      test('undoing an import keeps the payment that a notification reported', () async {
        now = DateTime(2026, 12, 12, 14);
        final at = DateTime(2026, 12, 12, 10);
        await import(day);
        await capture.record(kaspi, raw(purchase, at), account);
        final batch = (await importer.listBatches()).single.id;
        await importer.undoBatch(batch);
        final kept = (await ledger.listTransactions()).single;
        expect((kept.importBatchId, kept.importHash, kept.occurredAt), (null, null, at));
        expect((await capture.inbox()).toReview, hasLength(1));
        // The same statement again does not double it.
        final p = await importer.preview(statement([day]), account);
        expect(p.rows.single.matchesManual, isTrue);
      });

      test('a transfer between own banks is offered though both sides have categories', () async {
        now = DateTime(2026, 12, 12, 20);
        final at = DateTime(2026, 12, 12, 18);
        await capture.record(
            kaspi, raw('Перевод: 5 000 ₸ Иван П. Доступно: 5 000 ₸', at), account);
        await capture.record(halyk,
            raw('Иван П. Отправил вам: 5 000 ₸', at.add(const Duration(minutes: 1))), halykAccount);
        final link = (await capture.inbox()).links.single;
        await importer.linkAsTransfer(link.outTransactionId, link.inTransactionId);
        expect((await capture.inbox()).links, isEmpty);
      });

      test('equal sums hours apart are not offered as a transfer', () async {
        now = DateTime(2026, 12, 12, 20);
        final at = DateTime(2026, 12, 12, 10);
        await capture.record(
            kaspi, raw('Перевод: 5 000 ₸ Иван П. Доступно: 5 000 ₸', at), account);
        await capture.record(halyk,
            raw('Анна К. Отправила вам: 5 000 ₸', at.add(const Duration(hours: 5))), halykAccount);
        expect((await capture.inbox()).links, isEmpty);
      });

      test('the same transfer twice in 2 minutes is recorded and marked', () async {
        const text = 'Перевод: 6 000 ₸ Получатель: Иван П.';
        final at = DateTime(2026, 12, 12, 7);
        await capture.record(halyk, raw(text, at), halykAccount);
        await capture.record(
            halyk, raw(text, at.add(const Duration(minutes: 1))), halykAccount);
        await capture.record(
            halyk, raw(text, at.add(const Duration(minutes: 30))), halykAccount);
        final inbox = await capture.inbox();
        expect(await ledger.listTransactions(), hasLength(3));
        final op = inbox.toReview.single;
        expect(op.maybeRepeat, isTrue);
        // "It is a real payment": it stays and asks no more.
        await capture.confirm(op, op.transaction.categoryId);
        expect((await capture.inbox()).toReview, isEmpty);
        expect(await ledger.listTransactions(), hasLength(3));
      });
    });

    test('backup keeps captured rows; an older one without them restores', () async {
      final planning = PlanningService(db);
      final reports = ReportService(db, ledger, planning);
      await capture.record(kaspi, raw(purchase, day), account);
      final text = await reports.exportBackup();
      await reports.restoreBackup(text);
      expect((await capture.inbox()).toReview, hasLength(1));
      await reports.restoreBackup(text.replaceFirst('"capturedNotifications"', '"unused"'));
      expect((await capture.inbox()).toReview, isEmpty);
      expect(await ledger.listTransactions(), hasLength(1));
    });
  });
}
