import 'package:intl/intl.dart';

/// Amount of money in minor units (tiyn). Never uses double for storage.
class Money implements Comparable<Money> {
  const Money(this.minor);

  static const Money zero = Money(0);

  final int minor;

  Money operator +(Money other) => Money(minor + other.minor);
  Money operator -(Money other) => Money(minor - other.minor);
  Money operator -() => Money(-minor);

  bool get isNegative => minor < 0;

  @override
  int compareTo(Money other) => minor.compareTo(other.minor);

  @override
  bool operator ==(Object other) => other is Money && other.minor == minor;

  @override
  int get hashCode => minor.hashCode;

  @override
  String toString() => 'Money($minor)';

  /// Display string, e.g. "1 234,50 ₸" (ru) or "1,234.50 ₸" (en).
  /// Negative values use the true minus sign (U+2212).
  String format({String locale = 'ru', String symbol = '₸'}) {
    final text = NumberFormat('#,##0.00', locale).format(minor.abs() / 100);
    final sign = minor < 0 ? '−' : '';
    return '$sign$text $symbol';
  }

  /// Parses amounts as they appear in bank statements and user input.
  ///
  /// Accepts spaces and non-breaking spaces as thousands separators, an
  /// optional currency symbol, and both "1 300,00" and "-25,000.00" styles.
  /// Rules for a single kind of separator:
  ///  - several occurrences: thousands separator;
  ///  - one occurrence followed by 1-2 digits: decimal separator;
  ///  - one occurrence followed by exactly 3 digits: thousands separator.
  /// When both "," and "." are present, the last one is the decimal separator.
  /// Returns null when the text is not a valid amount.
  static Money? tryParse(String input) {
    var s = input
        .replaceAll(RegExp(r'[\s  ]'), '')
        .replaceAll('−', '-')
        .replaceAll(RegExp(r'\p{Sc}|KZT|USD|EUR|RUB|тг\.?', unicode: true), '');
    // Anything else (letters and the like) means this is not an amount.
    if (!RegExp(r'^[\d,.+\-]+$').hasMatch(s) || !RegExp(r'\d').hasMatch(s)) {
      return null;
    }

    var negative = false;
    if (s.startsWith('-')) {
      negative = true;
      s = s.substring(1);
    } else if (s.startsWith('+')) {
      s = s.substring(1);
    }
    if (s.isEmpty || RegExp(r'[+\-]').hasMatch(s)) {
      return null;
    }

    final lastComma = s.lastIndexOf(',');
    final lastDot = s.lastIndexOf('.');
    String intPart;
    String fracPart = '';

    if (lastComma >= 0 && lastDot >= 0) {
      final decimalAt = lastComma > lastDot ? lastComma : lastDot;
      intPart = s.substring(0, decimalAt).replaceAll(RegExp(r'[,.]'), '');
      fracPart = s.substring(decimalAt + 1);
    } else if (lastComma >= 0 || lastDot >= 0) {
      final sep = lastComma >= 0 ? ',' : '.';
      final at = s.lastIndexOf(sep);
      final count = sep.allMatches(s).length;
      final after = s.substring(at + 1);
      if (count == 1 && after.length <= 2) {
        intPart = s.substring(0, at);
        fracPart = after;
      } else if (after.length == 3 && !s.startsWith('0') && !s.startsWith(sep)) {
        intPart = s.replaceAll(sep, '');
      } else {
        return null;
      }
    } else {
      intPart = s;
    }

    if (intPart.isEmpty) {
      intPart = '0';
    }
    if (!RegExp(r'^\d+$').hasMatch(intPart) ||
        (fracPart.isNotEmpty && !RegExp(r'^\d{1,2}$').hasMatch(fracPart))) {
      return null;
    }

    // Longer numbers would overflow and turn into a different amount.
    if (intPart.length > 13) {
      return null;
    }
    final whole = int.tryParse(intPart);
    if (whole == null) {
      return null;
    }
    final frac = fracPart.isEmpty ? 0 : int.parse(fracPart.padRight(2, '0'));
    final minor = whole * 100 + frac;
    return Money(negative ? -minor : minor);
  }
}
