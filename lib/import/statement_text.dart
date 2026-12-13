import '../core/money/money.dart';

/// Parses dd.MM.yy or dd.MM.yyyy. Returns null for impossible dates.
DateTime? parseStatementDate(String text) {
  final m = RegExp(r'^(\d{2})\.(\d{2})\.(\d{2}|\d{4})$').firstMatch(text.trim());
  if (m == null) {
    return null;
  }
  final day = int.parse(m.group(1)!);
  final month = int.parse(m.group(2)!);
  var year = int.parse(m.group(3)!);
  if (m.group(3)!.length == 2) {
    year += 2000;
  }
  if (month < 1 || month > 12 || day < 1 || day > 31) {
    return null;
  }
  final date = DateTime(year, month, day);
  return date.month == month ? date : null;
}

/// Amount text to minor units, or throws with the text in the message.
int amountMinorOf(String text) {
  final money = Money.tryParse(text);
  if (money == null) {
    throw FormatException('Cannot read amount', text);
  }
  return money.minor;
}

String collapseSpaces(String text) =>
    text.replaceAll(RegExp(r'\s+'), ' ').trim();
