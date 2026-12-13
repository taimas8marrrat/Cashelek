import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'description_normalizer.dart';
import 'statement_models.dart';

/// Position of each row among rows with the same date, amount, currency and
/// normalized description, counted in the order they appear in the statement.
///
/// Identical operations on the same day are real (four bus fares of 110 ₸),
/// so the hash needs this number; otherwise they would collapse into one.
List<int> occurrenceNumbers(List<ParsedRow> rows) {
  final seen = <String, int>{};
  final result = <int>[];
  for (final row in rows) {
    final key = _sameOperationKey(row);
    final n = seen[key] ?? 0;
    seen[key] = n + 1;
    result.add(n);
  }
  return result;
}

String _sameOperationKey(ParsedRow row) {
  final d = row.date;
  return '${d.year}-${d.month}-${d.day}|${row.amountMinor}|${row.currency}|'
      '${normalizeDescription(row.description)}';
}

/// Stable identifier of a statement row. The same operation found in an
/// overlapping statement gets the same hash, so it is imported once.
/// [accountKey] keeps cards of different banks apart.
String importHash({
  required String accountKey,
  required ParsedRow row,
  required int occurrence,
}) {
  final payload = '$accountKey|${_sameOperationKey(row)}|$occurrence';
  return sha1.convert(utf8.encode(payload)).toString().substring(0, 24);
}
