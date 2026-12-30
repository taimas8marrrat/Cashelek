import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../core/money/money.dart';
import '../data/audit.dart';
import '../data/db/app_database.dart';
import '../data/ledger_service.dart';
import '../import/import_rules.dart';
import '../import/import_service.dart';
import '../import/statement_models.dart';
import 'capture_banks.dart';

/// A notification as it came from the phone.
class RawNotification {
  const RawNotification({
    required this.id,
    required this.packageName,
    required this.title,
    required this.text,
    required this.postedAt,
  });

  final int id;
  final String packageName;
  final String title;
  final String text;
  final DateTime postedAt;
}

class CapturedOperation {
  const CapturedOperation(this.captured, this.transaction, {this.maybeRepeat = false});

  final CapturedRow captured;
  final TransactionRow transaction;

  /// The same text came shortly before: a second payment, or the bank has
  /// shown one notification twice. Only the user can tell.
  final bool maybeRepeat;
}

class CaptureInbox {
  const CaptureInbox({
    required this.toReview,
    required this.recorded,
    required this.unrecognised,
    required this.links,
  });

  /// Recorded, but the category is unknown or it may be a repeat.
  final List<CapturedOperation> toReview;

  /// Recorded in the last two weeks and needing nothing.
  final List<CapturedOperation> recorded;
  final List<CapturedRow> unrecognised;

  /// Pairs that look like a transfer between the user's own accounts.
  final List<LinkSuggestion> links;
}

/// Turns bank notifications into operations. The amount and the direction
/// are always known, so an operation is recorded at once; without a known
/// category it also waits in the "to review" list.
class CaptureService {
  CaptureService(this._db, this._ledger, this._importer, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final LedgerService _ledger;
  final ImportService _importer;
  final DateTime Function() _now;

  static const _keepUnrecognised = Duration(days: 30);
  static const _repeatWithin = Duration(minutes: 2);
  static const _transferWithin = Duration(minutes: 10);

  /// Records one notification. Returns false when it was seen before.
  Future<bool> record(CaptureBank bank, RawNotification raw, int accountId) {
    return _db.transaction(() async {
      // The database keeps whole seconds.
      final posted = DateTime.fromMillisecondsSinceEpoch(
        raw.postedAt.millisecondsSinceEpoch ~/ 1000 * 1000,
      );
      final payment = parseNotification(bank, raw.title, raw.text);
      final hash = sha256
          .convert(utf8.encode('${raw.title}\n${raw.text}'.replaceAll(RegExp(r'\s+'), ' ')))
          .toString();
      if (await _seen(bank.key, hash, posted, payment)) {
        return false;
      }

      var item = CapturedNotificationsCompanion.insert(
        bankKey: bank.key,
        textHash: hash,
        postedAt: posted,
        status: CaptureStatus.unrecognised,
        createdAt: _now(),
      );
      if (payment == null || payment.amountMinor == 0) {
        // Kept only so that the user can see it and pass the form on.
        await _db.into(_db.capturedNotifications).insert(item.copyWith(
              rawText: Value(maskPersonalData('${raw.title}\n${raw.text}'.trim())),
            ));
        return true;
      }

      item = item.copyWith(
        status: const Value(CaptureStatus.recorded),
        learnable: Value(payment.bankType == 'Покупка' && payment.description.isNotEmpty),
      );
      final existing = await _alreadyEntered(accountId, payment, posted);
      if (existing != null) {
        await _db.into(_db.capturedNotifications).insert(item.copyWith(
              status: const Value(CaptureStatus.matched),
              transactionId: Value(existing),
            ));
        return true;
      }

      final id = await _ledger.addTransaction(
        accountId: accountId,
        type: payment.isIncome ? TxType.income : TxType.expense,
        amount: Money(payment.amountMinor),
        occurredAt: posted,
        categoryId: await _category(bank, payment, posted),
        note: maskPersonalData(payment.description),
      );
      await _db
          .into(_db.capturedNotifications)
          .insert(item.copyWith(transactionId: Value(id)));
      await writeAudit(_db, _now(), 'transaction', '$id', 'capture', {'bank': bank.key});
      return true;
    });
  }

  /// Banks update their notifications, and Android hands over the ones still
  /// on screen again after a restart.
  Future<bool> _seen(
    String bankKey,
    String hash,
    DateTime posted,
    CapturedPayment? payment,
  ) async {
    final table = _db.capturedNotifications;
    final same = await (_db.select(table)
          ..where((c) => c.bankKey.equals(bankKey) & c.textHash.equals(hash)))
        .get();
    if (same.isEmpty) {
      return false;
    }
    Duration gap(CapturedRow c) => c.postedAt.difference(posted).abs();
    if (same.any((c) => gap(c) <= const Duration(seconds: 5))) {
      return true;
    }
    final recent = same.where((c) => gap(c) < const Duration(days: 1));
    if (payment == null) {
      return recent.isNotEmpty;
    }
    if (payment.balanceMinor == null) {
      return false;
    }
    // A payment changes the balance, so the same text with the same balance
    // right after itself is a repeat and not a second payment.
    final last = await (_db.select(table)
          ..where((c) => c.bankKey.equals(bankKey))
          ..orderBy([(c) => OrderingTerm.desc(c.id)])
          ..limit(1))
        .getSingle();
    return recent.any((c) => c.id == last.id);
  }

  /// The payment may already be here: from a statement, or typed in by hand
  /// after the notification had come.
  Future<int?> _alreadyEntered(
    int accountId,
    CapturedPayment payment,
    DateTime posted,
  ) async {
    final day = DateTime(posted.year, posted.month, posted.day);
    final taken = {
      for (final c in await (_db.select(_db.capturedNotifications)
            ..where((c) => c.transactionId.isNotNull()))
          .get())
        c.transactionId,
    };
    final rows = await (_db.select(_db.transactions)
          ..where((t) =>
              t.accountId.equals(accountId) &
              t.amountMinor.equals(payment.amountMinor) &
              t.isAdjustment.equals(false) &
              t.deletedAt.isNull() &
              t.occurredAt.isBiggerOrEqualValue(DateTime(day.year, day.month, day.day - 1)) &
              t.occurredAt.isSmallerThanValue(DateTime(day.year, day.month, day.day + 2))))
        .get();
    final fitting = rows.where((t) {
      final incoming = t.type == TxType.income || t.type == TxType.transferIn;
      if (incoming != payment.isIncome || taken.contains(t.id)) {
        return false;
      }
      // Whatever was here before the payment is another payment, even when the
      // amount is the same (a bus fare).
      return !t.createdAt.isBefore(posted) &&
          (t.importBatchId != null || _sameDay(t.occurredAt, posted));
    }).toList()
      ..sort((a, b) => (_sameDay(a.occurredAt, posted) ? 0 : 1)
          .compareTo(_sameDay(b.occurredAt, posted) ? 0 : 1));
    return fitting.firstOrNull?.id;
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<int?> _category(CaptureBank bank, CapturedPayment p, DateTime posted) async {
    final input = RuleInput.fromRow(
      bank.bank,
      ParsedRow(
        date: posted,
        amountMinor: p.isIncome ? p.amountMinor : -p.amountMinor,
        currency: 'KZT',
        bankType: p.bankType,
        description: p.description,
      ),
    );
    final found = await _importer.suggestCategory(input);
    if (found != null) {
      return found;
    }
    // Halyk names the recipient of a transfer in a field of its own.
    if (bank.bank == StatementBank.halyk && p.bankType == 'Перевод') {
      return _importer.systemCategoryId('transfersToPeople');
    }
    return null;
  }

  // ---------------------------------------------------------------- review

  Future<CaptureInbox> inbox() async {
    final captured = await (_db.select(_db.capturedNotifications)
          ..where((c) => c.status.isIn([
                CaptureStatus.recorded.name,
                CaptureStatus.unrecognised.name,
              ]))
          ..orderBy([(c) => OrderingTerm.desc(c.postedAt), (c) => OrderingTerm.desc(c.id)]))
        .get();
    final ids = [for (final c in captured) if (c.transactionId != null) c.transactionId!];
    final txs = {
      for (final t in await (_db.select(_db.transactions)
            ..where((t) => t.id.isIn(ids) & t.deletedAt.isNull()))
          .get())
        t.id: t,
    };
    final since = _now().subtract(const Duration(days: 14));
    final alive = [for (final c in captured) if (txs.containsKey(c.transactionId)) c];
    final toReview = <CapturedOperation>[];
    final recorded = <CapturedOperation>[];
    for (final c in captured) {
      final t = txs[c.transactionId];
      if (t == null) {
        continue;
      }
      final maybeRepeat = !c.reviewed && alive.any((o) => _repeats(c, o));
      if (!c.reviewed && t.transferGroupId == null && ((t.categoryId == null && t.meaning == null) || maybeRepeat)) {
        toReview.add(CapturedOperation(c, t, maybeRepeat: maybeRepeat));
      } else if (c.postedAt.isAfter(since)) {
        recorded.add(CapturedOperation(c, t));
      }
    }
    final waiting = {for (final o in toReview) o.transaction.id};
    // Both banks have reported it almost at once. The names of people give such
    // operations categories, so they do not wait, but they are still a pair.
    final postedAt = {
      for (final c in alive)
        if (!c.reviewed && c.postedAt.isAfter(since)) c.transactionId!: c.postedAt,
    };
    bool together(LinkSuggestion l) {
      final a = postedAt[l.outTransactionId];
      final b = postedAt[l.inTransactionId];
      return a != null && b != null && a.difference(b).abs() <= _transferWithin;
    }
    return CaptureInbox(
      toReview: toReview,
      recorded: recorded,
      unrecognised: [
        for (final c in captured)
          if (c.status == CaptureStatus.unrecognised) c,
      ],
      links: waiting.isEmpty && postedAt.length < 2
          ? const []
          : [
              for (final l in await _importer.suggestLinks())
                if (l.unique &&
                    (waiting.contains(l.outTransactionId) ||
                        waiting.contains(l.inTransactionId) ||
                        together(l)))
                  l,
            ],
    );
  }

  static bool _repeats(CapturedRow c, CapturedRow earlier) =>
      earlier.id < c.id &&
      earlier.bankKey == c.bankKey &&
      earlier.textHash == c.textHash &&
      c.postedAt.difference(earlier.postedAt).abs() <= _repeatWithin;

  /// Sets the category (null: leave without one) and remembers it for the
  /// shop, so that the next payment there needs no question.
  Future<void> confirm(CapturedOperation op, int? categoryId) {
    return _db.transaction(() async {
      final t = op.transaction;
      if (categoryId != null) {
        await _ledger.updateTransaction(t.id, categoryId: categoryId);
        if (op.captured.learnable) {
          await _importer.learnRule(
            t.note,
            t.type == TxType.income ? CategoryKind.income : CategoryKind.expense,
            categoryId,
          );
        }
      }
      await _update(op.captured.id, const CapturedNotificationsCompanion(reviewed: Value(true)));
    });
  }

  /// Takes back an operation that was recorded automatically.
  Future<void> undo(CapturedOperation op) {
    return _db.transaction(() async {
      await _ledger.deleteTransaction(op.transaction.id);
      await _update(
        op.captured.id,
        const CapturedNotificationsCompanion(status: Value(CaptureStatus.dismissed)),
      );
    });
  }

  /// Returns what [undo] has taken back.
  Future<void> redo(CapturedOperation op) {
    return _db.transaction(() async {
      await _ledger.restoreTransaction(op.transaction.id);
      await _update(
        op.captured.id,
        const CapturedNotificationsCompanion(status: Value(CaptureStatus.recorded)),
      );
    });
  }

  /// The row stays without its text, so that the same notification does not
  /// come back.
  Future<void> dismiss(int id) => _update(
        id,
        const CapturedNotificationsCompanion(
          status: Value(CaptureStatus.dismissed),
          rawText: Value(null),
        ),
      );

  /// Texts that were not understood are not kept for long.
  Future<void> cleanUp() async {
    await (_db.update(_db.capturedNotifications)
          ..where((c) =>
              c.status.equalsValue(CaptureStatus.unrecognised) &
              c.postedAt.isSmallerThanValue(_now().subtract(_keepUnrecognised))))
        .write(const CapturedNotificationsCompanion(
      status: Value(CaptureStatus.dismissed),
      rawText: Value(null),
    ));
  }

  Future<void> _update(int id, CapturedNotificationsCompanion change) async {
    await (_db.update(_db.capturedNotifications)..where((c) => c.id.equals(id))).write(change);
  }
}
