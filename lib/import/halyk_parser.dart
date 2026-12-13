import 'statement_models.dart';
import 'statement_text.dart';

/// Halyk current account statement. A row starts with two dates and the
/// first part of the description; the rest of the description continues on
/// the following lines.
class HalykParser implements StatementParser {
  const HalykParser();

  @override
  StatementBank get bank => StatementBank.halyk;

  static const _amount = r'(-?\d[\d\s]*,\d{2})';
  static final _row = RegExp(
    r'^\s*(\d{2}\.\d{2}\.\d{4})\s+(\d{2}\.\d{2}\.\d{4})\s+(\S.*?)\s{2,}'
    '$_amount\\s+([A-Z]{3})\\s+$_amount\\s+$_amount\\s+$_amount\\s+(\\S+)\\s*\$',
  );
  static final _opening = RegExp('Входящий остаток:\\s*$_amount');
  static final _closing = RegExp('Исходящий остаток:\\s*$_amount');
  static final _totals = RegExp('Всего:\\s*$_amount\\s+$_amount\\s+$_amount');
  static final _period = RegExp(
    r'Период выписки: с (\d{2}\.\d{2}\.\d{4}) по (\d{2}\.\d{2}\.\d{4})',
  );
  static final _card = RegExp(r'Номер карточки:\s*\d+\*+(\d{4})');

  static final _stop = RegExp(
    r'Выписка по счету|Место печати|Выписка действительна|проведения|'
    r'Описание операции|валюте счета|Дата\s+Дата',
  );

  @override
  ParsedStatement parse(List<String> lines) {
    final rows = <ParsedRow>[];
    final incomeCols = <int>[];
    final expenseCols = <int>[];
    int? opening;
    int? closing;
    int? totalIncome;
    int? totalExpense;
    DateTime? from;
    DateTime? to;
    String? card;
    final accountCurrency = lines
        .map((l) => RegExp(r'Валюта счета:\s*([A-Z]{3})').firstMatch(l)?.group(1))
        .whereType<String>()
        .firstOrNull;

    // Row being built: description continues on the next lines.
    DateTime? curDate;
    int? curAmount;
    String? curCurrency;
    String? curType;
    final curDescription = <String>[];

    void flush() {
      if (curDate != null) {
        final description = collapseSpaces(curDescription.join(' '));
        rows.add(ParsedRow(
          date: curDate!,
          amountMinor: curAmount!,
          currency: curCurrency!,
          bankType: curType!,
          description: description,
        ));
      }
      curDate = null;
      curDescription.clear();
    }

    for (final line in lines) {
      final row = _row.firstMatch(line);
      if (row != null) {
        flush();
        final date = parseStatementDate(row.group(1)!);
        if (date == null) {
          continue;
        }
        curDate = date;
        // What really moved on the account: a purchase in another currency is
        // taken in the account currency.
        final moved = amountMinorOf(row.group(6)!) + amountMinorOf(row.group(7)!);
        if (accountCurrency != null && moved != 0) {
          curAmount = moved;
          curCurrency = accountCurrency;
        } else {
          curAmount = amountMinorOf(row.group(4)!);
          curCurrency = row.group(5)!;
        }
        final description = row.group(3)!;
        curType = _typeOf(description);
        curDescription.add(description);
        incomeCols.add(amountMinorOf(row.group(6)!));
        expenseCols.add(amountMinorOf(row.group(7)!));
        continue;
      }

      final totals = _totals.firstMatch(line);
      if (totals != null) {
        flush();
        totalIncome = amountMinorOf(totals.group(1)!);
        totalExpense = amountMinorOf(totals.group(2)!);
        continue;
      }
      final op = _opening.firstMatch(line);
      if (op != null) {
        opening = amountMinorOf(op.group(1)!);
      }
      final cl = _closing.firstMatch(line);
      if (cl != null) {
        closing = amountMinorOf(cl.group(1)!);
      }
      final period = _period.firstMatch(line);
      if (period != null) {
        from = parseStatementDate(period.group(1)!);
        to = parseStatementDate(period.group(2)!);
      }
      final cardMatch = _card.firstMatch(line);
      if (cardMatch != null) {
        card = cardMatch.group(1);
      }

      if (curDate != null) {
        if (line.trim().isEmpty || _stop.hasMatch(line)) {
          flush();
        } else {
          curDescription.add(line.trim());
        }
      }
    }
    flush();

    if (rows.isEmpty) {
      throw const StatementParseException('No operations found in Halyk statement');
    }

    final checks = <ReconciliationCheck>[];
    final incomeSum = incomeCols.fold<int>(0, (s, v) => s + v);
    final expenseSum = expenseCols.fold<int>(0, (s, v) => s + v);
    if (totalIncome != null) {
      checks.add(ReconciliationCheck('income', totalIncome, incomeSum));
    }
    if (totalExpense != null) {
      checks.add(ReconciliationCheck('expense', totalExpense, expenseSum));
    }
    if (opening != null && closing != null) {
      checks.add(
        ReconciliationCheck('balance', closing, opening + incomeSum + expenseSum),
      );
    }

    final currency = accountCurrency ?? rows.first.currency;
    return ParsedStatement(
      bank: bank,
      rows: rows,
      checks: checks,
      accountHint: card == null ? null : 'halyk:$card',
      periodFrom: from,
      periodTo: to,
      openingMinor: opening,
      closingByCurrency: closing == null ? const {} : {currency: closing},
    );
  }

  static String _typeOf(String description) {
    final d = description.trim();
    if (d.startsWith('Поступление')) {
      return 'Поступление';
    }
    if (d.startsWith('Операция оплаты')) {
      return 'Покупка';
    }
    if (d.startsWith('Перевод')) {
      return 'Перевод';
    }
    if (d.startsWith('Снятие')) {
      return 'Снятие';
    }
    return d.split(' ').first;
  }
}
