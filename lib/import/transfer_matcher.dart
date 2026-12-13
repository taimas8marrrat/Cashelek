/// An operation that may be one half of a transfer between own accounts.
class TransferCandidate {
  const TransferCandidate({
    required this.id,
    required this.accountKey,
    required this.date,
    required this.amountMinor,
    required this.currency,
  });

  /// Anything that identifies the operation to the caller.
  final int id;
  final String accountKey;
  final DateTime date;

  /// Negative: money left the account. Positive: money arrived.
  final int amountMinor;
  final String currency;
}

class TransferPairSuggestion {
  const TransferPairSuggestion({
    required this.outId,
    required this.inId,
    required this.feeMinor,
    required this.unique,
  });

  final int outId;
  final int inId;

  /// What was sent minus what arrived (a commission), never negative.
  final int feeMinor;

  /// True when no other operation could be the other half of this pair.
  final bool unique;
}

/// Pairs an outgoing and an incoming operation that look like one transfer:
/// different accounts, same currency, dates at most one day apart, and the
/// received amount equal to the sent one or smaller by a small fee.
/// Pairs are only suggestions; the user decides.
List<TransferPairSuggestion> suggestTransferPairs(
  List<TransferCandidate> candidates, {
  int maxFeeMinor = 10000,
  double maxFeeShare = 0.01,
}) {
  final outs = candidates.where((c) => c.amountMinor < 0).toList();
  final ins = candidates.where((c) => c.amountMinor > 0).toList();

  bool compatible(TransferCandidate out, TransferCandidate incoming) {
    if (out.accountKey == incoming.accountKey ||
        out.currency != incoming.currency) {
      return false;
    }
    final days = _dayNumber(out.date) - _dayNumber(incoming.date);
    if (days.abs() > 1) {
      return false;
    }
    final sent = -out.amountMinor;
    final fee = sent - incoming.amountMinor;
    final allowed = (sent * maxFeeShare).floor().clamp(0, maxFeeMinor);
    return fee >= 0 && fee <= allowed;
  }

  final pairs = <(TransferCandidate, TransferCandidate)>[
    for (final o in outs)
      for (final i in ins)
        if (compatible(o, i)) (o, i),
  ];

  // Best pairs first: smallest fee, then closest dates.
  pairs.sort((a, b) {
    final feeA = -a.$1.amountMinor - a.$2.amountMinor;
    final feeB = -b.$1.amountMinor - b.$2.amountMinor;
    if (feeA != feeB) {
      return feeA.compareTo(feeB);
    }
    final dayA = (_dayNumber(a.$1.date) - _dayNumber(a.$2.date)).abs();
    final dayB = (_dayNumber(b.$1.date) - _dayNumber(b.$2.date)).abs();
    return dayA.compareTo(dayB);
  });

  final usedOut = <int>{};
  final usedIn = <int>{};
  final result = <TransferPairSuggestion>[];
  for (final (o, i) in pairs) {
    if (usedOut.contains(o.id) || usedIn.contains(i.id)) {
      continue;
    }
    usedOut.add(o.id);
    usedIn.add(i.id);
    final unique =
        pairs.where((p) => p.$1.id == o.id).length == 1 &&
        pairs.where((p) => p.$2.id == i.id).length == 1;
    result.add(TransferPairSuggestion(
      outId: o.id,
      inId: i.id,
      feeMinor: -o.amountMinor - i.amountMinor,
      unique: unique,
    ));
  }
  return result;
}

int _dayNumber(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
