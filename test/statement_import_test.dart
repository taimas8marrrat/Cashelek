import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/import/dedup.dart';
import 'package:cashelek/import/description_normalizer.dart';
import 'package:cashelek/import/import_rules.dart';
import 'package:cashelek/import/statement_detector.dart';
import 'package:cashelek/import/statement_models.dart';
import 'package:cashelek/import/transfer_matcher.dart';

List<String> fixture(String name) =>
    File('test/fixtures/$name.txt').readAsLinesSync();

ReconciliationCheck check(ParsedStatement s, String label) =>
    s.checks.firstWhere((c) => c.label == label);

void main() {
  group('Kaspi', () {
    final s = parseStatement(fixture('kaspi'));

    test('is detected and fully read', () {
      expect(s.bank, StatementBank.kaspi);
      expect(s.rows.length, 109);
    });

    test('reconciles with the printed balances and totals', () {
      expect(s.openingMinor, 5000000);
      expect(s.closingByCurrency['KZT'], 43840000);
      expect(s.reconciled, isTrue, reason: s.failedChecks.map((c) => c.label).join(','));
      expect(check(s, 'Пополнения').expectedMinor, 45360000);
      expect(check(s, 'Переводы').expectedMinor, -3820000);
      expect(check(s, 'Покупки').expectedMinor, -2700000);
    });
  });

  group('Halyk', () {
    final s = parseStatement(fixture('halyk'));

    test('is detected and fully read', () {
      expect(s.bank, StatementBank.halyk);
      expect(s.rows.length, 16);
    });

    test('reconciles', () {
      expect(check(s, 'income').expectedMinor, 346000);
      expect(check(s, 'expense').expectedMinor, -343500);
      expect(s.closingByCurrency['KZT'], 2500);
      expect(s.reconciled, isTrue, reason: s.failedChecks.map((c) => c.label).join(','));
    });

    test('keeps multi-line descriptions together', () {
      expect(s.rows.every((r) => r.description.isNotEmpty), isTrue);
      expect(s.rows.any((r) => r.description.length > 40), isTrue);
    });
  });

  group('Freedom', () {
    final s = parseStatement(fixture('freedom'));

    test('is detected and fully read', () {
      expect(s.bank, StatementBank.freedom);
      expect(s.rows.length, 132);
    });

    test('purchases, top-ups and payments reconcile', () {
      expect(check(s, 'Покупка').expectedMinor, -9205000);
      expect(check(s, 'Пополнение').expectedMinor, 29860000);
      expect(check(s, 'Платеж').expectedMinor, -240000);
      expect(check(s, 'Покупка').passed, isTrue);
      expect(check(s, 'Пополнение').passed, isTrue);
      expect(check(s, 'Платеж').passed, isTrue);
    });

    test('transfers reconcile with currency conversions counted as the bank does', () {
      final c = check(s, 'Перевод');
      expect(c.expectedMinor, -17372795);
      expect(c.actualMinor, -17372795);
      expect(s.reconciled, isTrue);
      final conversions = s.rows.where((r) => r.description.contains('Перевод валюты'));
      expect(conversions.where((r) => r.amountMinor > 0), isNotEmpty);
    });
  });

  test('unknown text is rejected', () {
    expect(() => parseStatement(['hello', 'world']), throwsA(isA<StatementParseException>()));
  });

  group('normalizer', () {
    test('Latin schwa becomes Kazakh letter', () {
      expect(normalizeDescription('Ə'), 'Ә');
      expect(normalizeDescription('sətti'), 'SӘTTI');
    });

    test('drops legal form, city and shop codes', () {
      expect(normalizeDescription('IP PRIMEROVA'), 'PRIMEROVA');
      expect(normalizeDescription('MAGNUM KASSA-12 ASTANA KZ'), 'MAGNUM');
      expect(normalizeDescription('Avtobys. Пополнение баланса'), 'AVTOBYS. ПОПОЛНЕНИЕ БАЛАНСА');
    });

    test('same shop with different city tail gives the same key', () {
      expect(normalizeDescription('SHOP NUR- SULTAN'), normalizeDescription('SHOP NUR-SULTAN'));
      expect(normalizeDescription('SHOP ASTANA'), normalizeDescription('SHOP'));
    });
  });

  group('rules', () {
    RuleMatch run(StatementBank b, int amount, String type, String text) =>
        classifyWithSeedRules(RuleInput(
          bank: b,
          bankType: type,
          amountMinor: amount,
          rawDescription: text,
          key: normalizeDescription(text),
        ));

    test('bus fare is transport with high confidence', () {
      final m = run(StatementBank.kaspi, -11000, 'Покупка', 'Avtobys. Пополнение баланса');
      expect(m.categoryKey, 'transport');
      expect(m.kind, RowKind.expense);
      expect(m.confidence, Confidence.high);
    });

    test('outgoing transfer to a person', () {
      final m = run(StatementBank.kaspi, -15000, 'Перевод', 'Нурлан Т.');
      expect(m.categoryKey, 'transfersToPeople');
    });

    test('incoming from a person is only suggested as income', () {
      final m = run(StatementBank.kaspi, 500000, 'Пополнение', 'Нурлан Т.');
      expect(m.kind, RowKind.income);
      expect(m.confidence, Confidence.suggested);
    });

    test('card of another bank hints at an own transfer', () {
      final m = run(StatementBank.kaspi, 2500000, 'Пополнение', 'С карты другого банка');
      expect(m.kind, RowKind.transferIn);
      expect(m.hint, TransferHint.ownAccount);
    });

    test('unknown merchant gets no category', () {
      final m = run(StatementBank.kaspi, -20000, 'Покупка', 'IP PRIMEROVA');
      expect(m.categoryKey, isNull);
      expect(m.confidence, Confidence.none);
    });
  });

  group('dedup', () {
    ParsedRow bus(int day) => ParsedRow(
          date: DateTime(2026, 12, day),
          amountMinor: -11000,
          currency: 'KZT',
          bankType: 'Покупка',
          description: 'Avtobys. Пополнение баланса',
        );

    test('identical rows on one day get different hashes', () {
      final rows = [bus(10), bus(10), bus(10), bus(10), bus(11)];
      final n = occurrenceNumbers(rows);
      expect(n, [0, 1, 2, 3, 0]);
      final hashes = {
        for (var i = 0; i < rows.length; i++)
          importHash(accountKey: 'kaspi:1', row: rows[i], occurrence: n[i]),
      };
      expect(hashes.length, 5);
    });

    test('same row in an overlapping statement gets the same hash', () {
      final a = importHash(accountKey: 'kaspi:1', row: bus(10), occurrence: 1);
      final b = importHash(accountKey: 'kaspi:1', row: bus(10), occurrence: 1);
      expect(a, b);
      expect(importHash(accountKey: 'halyk:1', row: bus(10), occurrence: 1), isNot(a));
    });

    test('full statement has no hash collisions', () {
      final s = parseStatement(fixture('kaspi'));
      final n = occurrenceNumbers(s.rows);
      final hashes = <String>{
        for (var i = 0; i < s.rows.length; i++)
          importHash(accountKey: 'kaspi:1', row: s.rows[i], occurrence: n[i]),
      };
      expect(hashes.length, s.rows.length);
    });
  });

  group('transfer matching', () {
    TransferCandidate c(int id, String acc, int day, int amount) => TransferCandidate(
          id: id,
          accountKey: acc,
          date: DateTime(2026, 12, day),
          amountMinor: amount,
          currency: 'KZT',
        );

    test('finds a pair across accounts', () {
      final r = suggestTransferPairs([
        c(1, 'freedom', 9, -2500000),
        c(2, 'kaspi', 9, 2500000),
        c(3, 'kaspi', 9, -20000),
      ]);
      expect(r.length, 1);
      expect(r.first.outId, 1);
      expect(r.first.inId, 2);
      expect(r.first.feeMinor, 0);
      expect(r.first.unique, isTrue);
    });

    test('allows a small fee and one day of difference', () {
      final r = suggestTransferPairs([
        c(1, 'a', 9, -1000000),
        c(2, 'b', 10, 999500),
      ]);
      expect(r.length, 1);
      expect(r.first.feeMinor, 500);
    });

    test('same account is never a transfer', () {
      expect(
        suggestTransferPairs([c(1, 'a', 9, -5000), c(2, 'a', 9, 5000)]),
        isEmpty,
      );
    });

    test('far dates and different amounts do not match', () {
      expect(
        suggestTransferPairs([c(1, 'a', 1, -5000), c(2, 'b', 9, 5000)]),
        isEmpty,
      );
      expect(
        suggestTransferPairs([c(1, 'a', 9, -5000), c(2, 'b', 9, 7000)]),
        isEmpty,
      );
    });

    test('ambiguous candidates are not marked unique', () {
      final r = suggestTransferPairs([
        c(1, 'a', 9, -5000),
        c(2, 'b', 9, 5000),
        c(3, 'c', 9, 5000),
      ]);
      expect(r.length, 1);
      expect(r.first.unique, isFalse);
    });
  });
}
