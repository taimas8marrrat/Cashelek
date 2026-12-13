import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/import/statement_detector.dart';
import 'package:cashelek/import/statement_models.dart';

/// The Kazakh and English statements have the layout of the Russian one, so
/// they are made here from the synthetic Russian fixtures by replacing words.
List<String> _translate(
  String fixture, {
  required Map<String, String> labels,
  required Map<String, String> operations,
  Map<String, String> summary = const {},
}) {
  return File('test/fixtures/$fixture').readAsLinesSync().map((line) {
    var text = line;
    if (operations['Перевод'] == 'Аударым') {
      text = text.replaceAllMapped(
        RegExp(r'Доступно на (\d{2}\.\d{2}\.\d{2}):?'),
        (m) => '${m[1]}ж. қолжетімді:',
      );
    }
    summary.forEach((pattern, other) {
      text = text.replaceAllMapped(RegExp(pattern), (m) => '${m[1]}$other');
    });
    labels.forEach((ru, other) => text = text.replaceAll(RegExp(ru), other));
    operations.forEach((ru, other) {
      // The operation column of a row and the name of a summary line.
      text = text.replaceAllMapped(
        RegExp('^(\\s*\\d{2}\\.\\d{2}\\.\\d{2,4}.*?(?:₸|\\\$)\\s+(?:[A-Z]{3}\\s+)?)$ru(?=\\s|\$)'),
        (m) => '${m[1]}$other',
      );
    });
    return text;
  }).toList();
}

String _row(ParsedRow r) =>
    '${r.date.toIso8601String()} ${r.amountMinor} ${r.currency} ${r.bankType} ${r.description}';

void _expectSame(String fixture, List<String> translated) {
  final ru = parseStatement(File('test/fixtures/$fixture').readAsLinesSync());
  final other = parseStatement(translated);
  expect(other.bank, ru.bank);
  expect(other.rows.map(_row).toList(), ru.rows.map(_row).toList());
  expect(other.reconciled, isTrue);
}

void main() {
  test('Kaspi in English and Kazakh', () {
    _expectSame(
      'kaspi.txt',
      _translate(
        'kaspi.txt',
        labels: {
          'Пополнения': 'Replenishment',
          'Переводы': 'Transfers',
          'Покупки': 'Purchases',
          'Снятия': 'Withdrawals',
          'Доступно на': 'Card balance',
        },
        operations: {'Пополнение': 'Replenishment', 'Перевод': 'Transfers', 'Покупка': 'Purchases'},
      ),
    );
    _expectSame(
      'kaspi.txt',
      _translate(
        'kaspi.txt',
        labels: {
          'Пополнения': 'Толықтыру',
          'Переводы': 'Аударым',
          'Покупки': 'Зат сатып алу',
          'Снятия': 'Ақша алу',
          'Валюта счета': 'Шот валютасы',
        },
        operations: {'Пополнение': 'Толықтыру', 'Перевод': 'Аударым', 'Покупка': 'Зат сатып алу'},
      ),
    );
  });

  test('Freedom in English and Kazakh', () {
    _expectSame(
      'freedom.txt',
      _translate(
        'freedom.txt',
        summary: {
          r'^(\s*)Платеж(?=\s+[+-]?\d)': 'Payment',
          r'^(\s*)Перевод(?=\s+[+-]?\d)': 'Transfer',
          r'^(\s*)Покупка(?=\s+[+-]?\d)': 'Acquiring',
          r'^(\s*)Снятие(?=\s+[+-]?\d)': 'Withdrawal',
          r'^(\s*)Пополнение(?=\s+[+-]?\d)': 'Replenishment',
        },
        labels: {r'Дата\s+Сумма\s+Валюта\s+Операция\s+Детали': 'Date   The amount   Currency   Operation   Details'},
        operations: {'Платеж': 'Payment', 'Перевод': 'Transfer', 'Покупка': 'Acquiring', 'Снятие': 'Withdrawal', 'Пополнение': 'Replenishment'},
      ),
    );
    _expectSame(
      'freedom.txt',
      _translate(
        'freedom.txt',
        summary: {
          r'^(\s*)Платеж(?=\s+[+-]?\d)': 'Төлем',
          r'^(\s*)Перевод(?=\s+[+-]?\d)': 'Аудару',
          r'^(\s*)Покупка(?=\s+[+-]?\d)': 'Сатып алу',
          r'^(\s*)Снятие(?=\s+[+-]?\d)': 'Қолма-қол ақша алу',
          r'^(\s*)Пополнение(?=\s+[+-]?\d)': 'Толықтыру',
        },
        labels: {r'Дата\s+Сумма\s+Валюта\s+Операция\s+Детали': 'Күні   Сома   Валюта   Операция   Мәліметтер'},
        operations: {'Платеж': 'Төлем', 'Перевод': 'Аудару', 'Покупка': 'Сатып алу', 'Снятие': 'Қолма-қол ақша алу', 'Пополнение': 'Толықтыру'},
      ),
    );
  });
}
