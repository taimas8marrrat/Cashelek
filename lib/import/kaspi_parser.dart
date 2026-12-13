import 'statement_models.dart';
import 'statement_text.dart';

/// Kaspi Gold statement. Rows look like:
///   11.12.26    - 110,00 ₸    Покупка    Билет Avtobys. Оплата проезда
/// The summary block gives opening and closing balances and totals by type.
class KaspiParser implements StatementParser {
  const KaspiParser();

  @override
  StatementBank get bank => StatementBank.kaspi;

  // Russian, Kazakh and English statements share one layout.
  static final _row = RegExp(
    r'^\s*(\d{2}\.\d{2}\.\d{2})\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸\s+'
    r'(Зат сатып алу|Ақша алу|\S+)\s+(\S.*?)\s*$',
  );
  static final _balances = [
    RegExp(r'^\s*Доступно на \d{2}\.\d{2}\.\d{2}\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸'),
    RegExp(r'^\s*Card balance \d{2}\.\d{2}\.\d{2}\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸'),
    // The page header has the same words and is followed by the currency.
    RegExp(r'^\s*\d{2}\.\d{2}\.\d{2}ж\. қолжетімді:\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸(?!\s+Шот)'),
  ];
  static final _total = RegExp(
    r'^\s*(Пополнения|Переводы|Покупки|Снятия|Replenishment|Transfers|Purchases|'
    r'Withdrawals|Толықтыру|Аударым|Зат сатып алу|Ақша алу)\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸',
  );
  static final _periods = [
    RegExp(r'за период с (\d{2}\.\d{2}\.\d{2}) по (\d{2}\.\d{2}\.\d{2})'),
    RegExp(r'for the period from (\d{2}\.\d{2}\.\d{2}) to (\d{2}\.\d{2}\.\d{2})'),
    RegExp(r'(\d{2}\.\d{2}\.\d{2})ж\. бастап (\d{2}\.\d{2}\.\d{2})ж\. дейінгі'),
  ];
  static final _card = RegExp(r'(?:Номер карты|Card number|Карта нөмірі):\s*\*+(\d{4})');

  /// Operation name in any language -> the Russian one used by the app.
  static const _types = {
    'Replenishment': 'Пополнение',
    'Толықтыру': 'Пополнение',
    'Transfers': 'Перевод',
    'Аударым': 'Перевод',
    'Purchases': 'Покупка',
    'Зат сатып алу': 'Покупка',
    'Withdrawals': 'Снятие',
    'Ақша алу': 'Снятие',
  };

  /// Operation name of a row -> name of the summary line.
  static const _labelOfType = {
    'Пополнение': 'Пополнения',
    'Перевод': 'Переводы',
    'Покупка': 'Покупки',
    'Снятие': 'Снятия',
  };

  /// Bank phrases that Kaspi translates. They are turned back into Russian, so
  /// that categories work and the same operation from a statement in another
  /// language is recognized as a duplicate.
  static const _phrases = {
    'Жол ақысын төлеу': 'Оплата проезда',
    'Теңгерімді толтыру': 'Пополнение баланса',
    'Kaspi Gold-ты басқа банктің картасынан толықтыру': 'С карты другого банка',
    'From card of other banks': 'С карты другого банка',
    'Kaspi банкоматында': 'В Kaspi Банкомате',
    'At Kaspi ATM': 'В Kaspi Банкомате',
    'ХҚКО қызметтері': 'Услуги ЦОН',
    'Лифт қызметі': 'Лифтовые службы',
  };

  static String _russian(String description) {
    var text = description;
    for (final entry in _phrases.entries) {
      text = text.replaceAll(entry.key, entry.value);
    }
    return text;
  }

  @override
  ParsedStatement parse(List<String> lines) {
    final rows = <ParsedRow>[];
    final balances = <int>[];
    final totals = <String, int>{};
    DateTime? from;
    DateTime? to;
    String? card;

    for (final line in lines) {
      final period = _periods.map((p) => p.firstMatch(line)).whereType<RegExpMatch>().firstOrNull;
      if (period != null && from == null) {
        from = parseStatementDate(period.group(1)!);
        to = parseStatementDate(period.group(2)!);
        continue;
      }
      final cardMatch = _card.firstMatch(line);
      if (cardMatch != null && card == null) {
        card = cardMatch.group(1);
      }
      final balance = _balances.map((p) => p.firstMatch(line)).whereType<RegExpMatch>().firstOrNull;
      if (balance != null) {
        balances.add(amountMinorOf(balance.group(1)!));
        continue;
      }
      final total = _total.firstMatch(line);
      if (total != null) {
        final name = total.group(1)!;
        final label = _labelOfType[_types[name]] ?? name;
        totals.putIfAbsent(label, () => amountMinorOf(total.group(2)!));
        continue;
      }
      final row = _row.firstMatch(line);
      if (row != null) {
        final date = parseStatementDate(row.group(1)!);
        if (date == null) {
          continue;
        }
        rows.add(ParsedRow(
          date: date,
          amountMinor: amountMinorOf(row.group(2)!),
          currency: 'KZT',
          bankType: _types[row.group(3)!] ?? row.group(3)!,
          description: _russian(collapseSpaces(row.group(4)!)),
        ));
      }
    }

    if (rows.isEmpty) {
      throw const StatementParseException('No operations found in Kaspi statement');
    }

    final checks = <ReconciliationCheck>[];
    int? opening;
    int? closing;
    if (balances.length >= 2) {
      opening = balances.first;
      closing = balances[1];
      final sum = rows.fold<int>(0, (s, r) => s + r.amountMinor);
      checks.add(ReconciliationCheck('balance', closing, opening + sum));
    }
    for (final entry in totals.entries) {
      final actual = rows
          .where((r) => _labelOfType[r.bankType] == entry.key)
          .fold<int>(0, (s, r) => s + r.amountMinor);
      checks.add(ReconciliationCheck(entry.key, entry.value, actual));
    }

    return ParsedStatement(
      bank: bank,
      rows: rows,
      checks: checks,
      accountHint: card == null ? null : 'kaspi:$card',
      periodFrom: from,
      periodTo: to,
      openingMinor: opening,
      closingByCurrency: closing == null ? const {} : {'KZT': closing},
    );
  }
}
