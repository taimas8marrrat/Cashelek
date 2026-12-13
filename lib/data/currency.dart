/// Converts amounts to the base currency with manually entered rates.
class CurrencyConverter {
  const CurrencyConverter(this.base, this.rateMicro);

  final String base;

  /// Currency -> base units per one unit, times 1 000 000.
  final Map<String, int> rateMicro;

  bool canConvert(String currency) =>
      currency == base || rateMicro.containsKey(currency);

  /// Minor units of [currency] to minor units of the base currency.
  /// Returns null when there is no rate.
  int? toBase(int minor, String currency) {
    if (currency == base) {
      return minor;
    }
    final rate = rateMicro[currency];
    if (rate == null) {
      return null;
    }
    return (minor * rate / 1000000).round();
  }
}

/// "485.5" or "485,5" to micro units; null when invalid or not positive.
int? parseRateMicro(String text) {
  final s = text.trim().replaceAll(',', '.').replaceAll(RegExp(r'\s'), '');
  final m = RegExp(r'^(\d+)(?:\.(\d{1,6}))?$').firstMatch(s);
  if (m == null) {
    return null;
  }
  final whole = int.parse(m.group(1)!);
  final frac = int.parse((m.group(2) ?? '').padRight(6, '0'));
  final micro = whole * 1000000 + frac;
  return micro > 0 ? micro : null;
}

String formatRateMicro(int micro) {
  final whole = micro ~/ 1000000;
  final frac = (micro % 1000000).toString().padLeft(6, '0');
  final trimmed = frac.replaceFirst(RegExp(r'0+$'), '');
  return trimmed.isEmpty ? '$whole' : '$whole.$trimmed';
}
