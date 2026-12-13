import 'statement_models.dart';
import 'statement_text.dart';

/// Kaspi Gold statement. Rows look like:
///   11.12.26    - 110,00 ₸    Покупка    Билет Avtobys. Оплата проезда
/// The summary block gives opening and closing balances and totals by type.
class KaspiParser implements StatementParser {
  const KaspiParser();

  @override
  StatementBank get bank => StatementBank.kaspi;

  static final _row = RegExp(
    r'^\s*(\d{2}\.\d{2}\.\d{2})\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸\s+(\S+)\s+(\S.*?)\s*$',
  );
  static final _balance = RegExp(
    r'^\s*Доступно на (\d{2}\.\d{2}\.\d{2})\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸',
  );
  static final _total = RegExp(
    r'^\s*(Пополнения|Переводы|Покупки|Снятия)\s+([+-]\s*\d[\d\s]*,\d{2})\s*₸',
  );
  static final _period = RegExp(
    r'за период с (\d{2}\.\d{2}\.\d{2}) по (\d{2}\.\d{2}\.\d{2})',
  );
  static final _card = RegExp(r'Номер карты:\s*\*+(\d{4})');

  /// Statement type of a row -> label of the summary line.
  static const _labelOfType = {
    'Пополнение': 'Пополнения',
    'Перевод': 'Переводы',
    'Покупка': 'Покупки',
    'Снятие': 'Снятия',
  };

  @override
  ParsedStatement parse(List<String> lines) {
    final rows = <ParsedRow>[];
    final balances = <int>[];
    final totals = <String, int>{};
    DateTime? from;
    DateTime? to;
    String? card;

    for (final line in lines) {
      final period = _period.firstMatch(line);
      if (period != null && from == null) {
        from = parseStatementDate(period.group(1)!);
        to = parseStatementDate(period.group(2)!);
        continue;
      }
      final cardMatch = _card.firstMatch(line);
      if (cardMatch != null && card == null) {
        card = cardMatch.group(1);
      }
      final balance = _balance.firstMatch(line);
      if (balance != null) {
        balances.add(amountMinorOf(balance.group(2)!));
        continue;
      }
      final total = _total.firstMatch(line);
      if (total != null) {
        totals.putIfAbsent(total.group(1)!, () => amountMinorOf(total.group(2)!));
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
          bankType: row.group(3)!,
          description: collapseSpaces(row.group(4)!),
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
