import '../core/money/money.dart';

enum StatementBank { kaspi, halyk, freedom }

/// One operation read from a bank statement. [amountMinor] is signed:
/// income is positive, expense is negative.
class ParsedRow {
  const ParsedRow({
    required this.date,
    required this.amountMinor,
    required this.currency,
    required this.bankType,
    required this.description,
  });

  final DateTime date;
  final int amountMinor;
  final String currency;

  /// Operation type exactly as the bank names it (Покупка, Перевод, ...).
  final String bankType;
  final String description;

  bool get isIncome => amountMinor > 0;

  @override
  String toString() =>
      'ParsedRow($date, ${Money(amountMinor)}, $currency, $bankType, $description)';
}

/// Comparison of a number printed in the statement with the same number
/// computed from the parsed rows.
class ReconciliationCheck {
  const ReconciliationCheck(this.label, this.expectedMinor, this.actualMinor);

  final String label;
  final int expectedMinor;
  final int actualMinor;

  bool get passed => expectedMinor == actualMinor;

  /// Positive: the rows add up to more than the statement says.
  int get differenceMinor => actualMinor - expectedMinor;
}

class ParsedStatement {
  const ParsedStatement({
    required this.bank,
    required this.rows,
    required this.checks,
    this.accountHint,
    this.periodFrom,
    this.periodTo,
    this.openingMinor,
    this.closingByCurrency = const {},
  });

  final StatementBank bank;
  final List<ParsedRow> rows;
  final List<ReconciliationCheck> checks;

  /// Last four digits of the card, used only to keep imports of different
  /// cards apart. Full numbers, IIN and names are never read.
  final String? accountHint;
  final DateTime? periodFrom;
  final DateTime? periodTo;
  final int? openingMinor;
  final Map<String, int> closingByCurrency;

  bool get reconciled => checks.isNotEmpty && checks.every((c) => c.passed);

  List<ReconciliationCheck> get failedChecks =>
      checks.where((c) => !c.passed).toList();
}

class StatementParseException implements Exception {
  const StatementParseException(this.message);

  final String message;

  @override
  String toString() => 'StatementParseException: $message';
}

abstract class StatementParser {
  StatementBank get bank;

  /// [lines] is the statement text in layout form: one table row per line,
  /// columns separated by two or more spaces, blank lines kept.
  ParsedStatement parse(List<String> lines);
}
