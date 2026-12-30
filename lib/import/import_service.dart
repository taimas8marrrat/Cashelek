import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../data/db/app_database.dart';
import '../data/ledger_service.dart';
import 'dedup.dart';
import 'description_normalizer.dart';
import 'import_rules.dart';
import 'statement_models.dart';
import 'transfer_matcher.dart';

enum ImportRowStatus {
  /// Not in the app yet.
  fresh,

  /// Already imported earlier (same hash on the same account).
  duplicate,

  /// Row currency differs from the account currency; skipped by default.
  otherCurrency,
}

class ImportDraftRow {
  const ImportDraftRow({
    required this.index,
    required this.row,
    required this.hash,
    required this.status,
    required this.kind,
    required this.confidence,
    required this.hint,
    required this.title,
    required this.include,
    this.categoryId,
    this.ruleId = 'none',
    this.learnRule = false,
    this.matchesManual = false,
    this.ruleCategoryId,
    this.ownMoney = false,
  });

  /// The owner's money that only changes its place: saved without counting
  /// as income or an expense.
  final bool ownMoney;

  /// Looks like an operation the user has already entered by hand.
  final bool matchesManual;

  /// Category the rules proposed, before the user changed it.
  final int? ruleCategoryId;

  final int index;
  final ParsedRow row;
  final String hash;
  final ImportRowStatus status;

  /// Direction suggested by the rules (see [RowKind]); the money direction
  /// itself always follows the sign of the amount.
  final RowKind kind;
  final Confidence confidence;
  final TransferHint hint;
  final String title;
  final bool include;
  final int? categoryId;
  final String ruleId;

  /// Save the chosen category as a personal rule for this merchant.
  final bool learnRule;

  bool get needsCategory =>
      include && !ownMoney && categoryId == null && status == ImportRowStatus.fresh;

  ImportDraftRow copyWith({
    bool? include,
    int? categoryId,
    bool clearCategory = false,
    bool? learnRule,
    bool? ownMoney,
  }) =>
      ImportDraftRow(
        index: index,
        row: row,
        hash: hash,
        status: status,
        kind: kind,
        confidence: clearCategory ? Confidence.none : confidence,
        hint: hint,
        title: title,
        include: include ?? this.include,
        categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
        ruleId: ruleId,
        learnRule: learnRule ?? this.learnRule,
        matchesManual: matchesManual,
        ruleCategoryId: ruleCategoryId,
        ownMoney: ownMoney ?? this.ownMoney,
      );
}

class ImportPreview {
  const ImportPreview({
    required this.statement,
    required this.accountId,
    required this.rows,
  });

  final ParsedStatement statement;
  final int accountId;
  final List<ImportDraftRow> rows;

  int get freshCount =>
      rows.where((r) => r.status == ImportRowStatus.fresh).length;
  int get duplicateCount =>
      rows.where((r) => r.status == ImportRowStatus.duplicate).length;
  int get needsCategoryCount => rows.where((r) => r.needsCategory).length;

  ImportPreview withRows(List<ImportDraftRow> next) =>
      ImportPreview(statement: statement, accountId: accountId, rows: next);
}

class ImportResult {
  const ImportResult(this.batchId, this.imported, this.rulesLearned);

  final int batchId;
  final int imported;
  final int rulesLearned;
}

class LinkSuggestion {
  const LinkSuggestion({
    required this.outTransactionId,
    required this.inTransactionId,
    required this.feeMinor,
    required this.unique,
    required this.outAccountName,
    required this.inAccountName,
    required this.amountMinor,
    required this.currency,
    required this.date,
    required this.note,
  });

  final int outTransactionId;
  final int inTransactionId;
  final String outAccountName;
  final String inAccountName;

  /// Amount that left the first account.
  final int amountMinor;
  final String currency;
  final DateTime date;
  final String note;
  final int feeMinor;
  final bool unique;
}

/// Hides phone numbers, IIN and account numbers that banks print inside
/// operation descriptions (often of other people).
String maskPersonalData(String text) => text
    .replaceAllMapped(RegExp(r'KZ[0-9A-Z]{14}([0-9A-Z]{4})'), (m) => 'KZ••••${m[1]}')
    .replaceAll(RegExp(r'(?<![\w])\+?[78][\s(-]{0,2}7\d{2}[\s)-]{0,2}\d{3}[\s-]?\d{2}[\s-]?\d{2}(?!\d)'), '•••')
    .replaceAll(RegExp(r'(?<!\d)\d{12}(?!\d)'), '•••');

/// Statement import: preview, commit as one batch, undo, and linking pairs
/// of operations into transfers. Everything that changes data is written in
/// one database transaction together with its audit records.
class ImportService {
  ImportService(this._db, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;
  final Random _random = Random();

  // --------------------------------------------------------------- preview

  /// Marks duplicates and fills categories from personal rules, then from
  /// the built-in rules. Nothing is written.
  Future<ImportPreview> preview(ParsedStatement statement, int accountId) async {
    final account = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(accountId) & a.deletedAt.isNull()))
        .getSingleOrNull();
    if (account == null) {
      throw const LedgerException('accountNotFound');
    }

    final known = (await (_db.select(_db.transactions)
              ..where((t) =>
                  t.accountId.equals(accountId) &
                  t.importHash.isNotNull() &
                  t.deletedAt.isNull()))
            .get())
        .map((t) => t.importHash!)
        .toSet();

    // Entered by hand: the same operation must not be counted twice.
    final manual = await (_db.select(_db.transactions)
          ..where((t) =>
              t.accountId.equals(accountId) &
              t.importHash.isNull() &
              t.importBatchId.isNull() &
              t.isAdjustment.equals(false) &
              t.deletedAt.isNull()))
        .get();
    final categories = await _db.select(_db.categories).get();
    final idByKey = {
      for (final c in categories)
        if (c.nameKey != null) c.nameKey!: c.id,
    };
    final rules = await (_db.select(_db.userRules)
          ..where((r) => r.deletedAt.isNull()))
        .get();

    final occurrences = occurrenceNumbers(statement.rows);
    final hashes = [
      for (var i = 0; i < statement.rows.length; i++)
        importHash(
          accountKey: 'acc$accountId',
          row: statement.rows[i],
          occurrence: occurrences[i],
        ),
    ];
    final entered = _matchManual(statement.rows, manual, skip: {
      for (var i = 0; i < hashes.length; i++)
        if (statement.rows[i].currency != account.currency || known.contains(hashes[i])) i,
    });
    final drafts = <ImportDraftRow>[];
    for (var i = 0; i < statement.rows.length; i++) {
      final row = statement.rows[i];
      final hash = hashes[i];
      final input = RuleInput.fromRow(statement.bank, row);
      final direction =
          row.isIncome ? CategoryKind.income : CategoryKind.expense;

      int? categoryId;
      var confidence = Confidence.none;
      var ruleId = 'none';
      var kind = row.isIncome ? RowKind.income : RowKind.expense;
      var hint = TransferHint.none;
      var ownMoney = false;

      final mine = _bestUserRule(rules, direction, input.key);
      if (mine != null) {
        categoryId = mine.categoryId;
        confidence = Confidence.high;
        ruleId = 'user:${mine.id}';
      } else {
        final seed = classifyWithSeedRules(input);
        // Anything less sure than taking cash out is asked in the preview.
        ownMoney = seed.hint != TransferHint.none && seed.confidence == Confidence.high;
        kind = seed.kind;
        hint = seed.hint;
        ruleId = seed.ruleId;
        final key = seed.categoryKey;
        if (key != null && idByKey.containsKey(key)) {
          categoryId = idByKey[key];
          confidence = seed.confidence;
        }
      }

      final ImportRowStatus status;
      if (row.currency != account.currency) {
        status = ImportRowStatus.otherCurrency;
      } else if (known.contains(hash)) {
        status = ImportRowStatus.duplicate;
      } else {
        status = ImportRowStatus.fresh;
      }

      final matchesManual = entered.contains(i);

      drafts.add(ImportDraftRow(
        index: i,
        row: row,
        hash: hash,
        status: status,
        kind: kind,
        confidence: confidence,
        hint: hint,
        title: displayTitle(row.description),
        include: status == ImportRowStatus.fresh && !matchesManual,
        categoryId: categoryId,
        ruleId: ruleId,
        matchesManual: matchesManual,
        ruleCategoryId: categoryId,
        ownMoney: ownMoney,
      ));
    }

    return ImportPreview(
      statement: statement,
      accountId: accountId,
      rows: drafts,
    );
  }

  /// Indexes of the rows that are already in the app: typed in by hand or
  /// read from a notification. Rows of the same day are paired first, so that
  /// equal daily payments do not take each other's place.
  static Set<int> _matchManual(
    List<ParsedRow> rows,
    List<TransactionRow> manual, {
    required Set<int> skip,
  }) {
    final taken = <int>{};
    final matched = <int>{};
    for (final maxDays in const [0, 1]) {
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        if (skip.contains(i) || matched.contains(i)) {
          continue;
        }
        for (final t in manual) {
          final incoming = t.type == TxType.income || t.type == TxType.transferIn;
          if (taken.contains(t.id) ||
              incoming != row.isIncome ||
              t.amountMinor != row.amountMinor.abs()) {
            continue;
          }
          final days = DateTime.utc(t.occurredAt.year, t.occurredAt.month, t.occurredAt.day)
              .difference(DateTime.utc(row.date.year, row.date.month, row.date.day))
              .inDays;
          if (days.abs() <= maxDays) {
            taken.add(t.id);
            matched.add(i);
            break;
          }
        }
      }
    }
    return matched;
  }

  /// Category for a single operation: personal rules first, then the
  /// built-in ones. Null when none fits.
  Future<int?> suggestCategory(RuleInput input) async {
    final rules = await (_db.select(_db.userRules)
          ..where((r) => r.deletedAt.isNull()))
        .get();
    final mine = _bestUserRule(
      rules,
      input.isIncome ? CategoryKind.income : CategoryKind.expense,
      input.key,
    );
    if (mine != null) {
      return mine.categoryId;
    }
    final key = classifyWithSeedRules(input).categoryKey;
    return key == null ? null : systemCategoryId(key);
  }

  Future<int?> systemCategoryId(String key) async {
    final row = await (_db.select(_db.categories)
          ..where((c) => c.nameKey.equals(key) & c.deletedAt.isNull()))
        .getSingleOrNull();
    return row?.id;
  }

  UserRuleRow? _bestUserRule(
    List<UserRuleRow> rules,
    CategoryKind direction,
    String key,
  ) {
    UserRuleRow? best;
    for (final r in rules) {
      if (r.direction == direction && ruleFits(r.matchKey, key)) {
        if (best == null || r.matchKey.length > best.matchKey.length) {
          best = r;
        }
      }
    }
    return best;
  }

  /// True when the opening balance of the statement can become the opening
  /// balance of the account: the account is still empty.
  Future<bool> canSetOpening(int accountId, ParsedStatement statement) async {
    if (statement.openingMinor == null) {
      return false;
    }
    final account = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(accountId)))
        .getSingleOrNull();
    if (account == null || account.openingMinor != 0) {
      return false;
    }
    final any = await (_db.select(_db.transactions)
          ..where((t) => t.accountId.equals(accountId) & t.deletedAt.isNull())
          ..limit(1))
        .get();
    return any.isEmpty;
  }

  // ---------------------------------------------------------------- commit

  /// Saves the included fresh rows as one batch. Rows keep their bank
  /// description as the note. Returns the batch id for undo.
  Future<ImportResult> commit(ImportPreview preview, {bool setOpening = false}) async {
    final chosen = preview.rows
        .where((r) =>
            r.include &&
            r.status == ImportRowStatus.fresh &&
            r.row.amountMinor != 0)
        .toList();
    if (chosen.isEmpty) {
      throw const LedgerException('nothingToImport');
    }

    return _db.transaction(() async {
      final account = await (_db.select(_db.accounts)
            ..where((a) => a.id.equals(preview.accountId) & a.deletedAt.isNull()))
          .getSingleOrNull();
      if (account == null) {
        throw const LedgerException('accountNotFound');
      }
      final now = _now();

      // Checked again here: the same preview must not be saved twice.
      final known = (await (_db.select(_db.transactions)
                ..where((t) =>
                    t.accountId.equals(preview.accountId) &
                    t.importHash.isNotNull() &
                    t.deletedAt.isNull()))
              .get())
          .map((t) => t.importHash)
          .toSet();
      chosen.removeWhere((r) => known.contains(r.hash));
      if (chosen.isEmpty) {
        throw const LedgerException('nothingToImport');
      }

      final correction = await lastCorrection(preview.accountId);
      final corrected = correction == null ? 0 : await _balanceAt(correction);

      Map<String, Object?>? openingSet;
      final anchor = await openingAnchor(preview.accountId);
      if (setOpening && await canSetOpening(preview.accountId, preview.statement)) {
        final opening = preview.statement.openingMinor!;
        await (_db.update(_db.accounts)..where((a) => a.id.equals(preview.accountId)))
            .write(AccountsCompanion(openingMinor: Value(opening)));
        await _audit('account', '${preview.accountId}', 'update', {
          'openingMinor': {'from': account.openingMinor, 'to': opening},
        });
        openingSet = {
          'from': account.openingMinor,
          'to': opening,
          'date': _coveredFrom(preview.statement).toIso8601String(),
        };
      } else if (anchor != null) {
        // An older statement: what it contains is already part of the opening
        // balance, so take it out of there. Rows entered by hand count too.
        final earlier = preview.rows.where((r) =>
            r.status == ImportRowStatus.fresh &&
            (r.include || r.matchesManual) &&
            r.row.date.isBefore(anchor));
        if (earlier.isNotEmpty) {
          final opening = account.openingMinor -
              earlier.fold<int>(0, (sum, r) => sum + r.row.amountMinor);
          await (_db.update(_db.accounts)..where((a) => a.id.equals(preview.accountId)))
              .write(AccountsCompanion(openingMinor: Value(opening)));
          await _audit('account', '${preview.accountId}', 'update', {
            'openingMinor': {'from': account.openingMinor, 'to': opening},
          });
          final from = _coveredFrom(preview.statement);
          openingSet = {
            'from': account.openingMinor,
            'to': opening,
            'date': (from.isBefore(anchor) ? from : anchor).toIso8601String(),
          };
        }
      }

      final batchId = await _db.into(_db.importBatches).insert(
            ImportBatchesCompanion.insert(
              accountId: preview.accountId,
              bankKey: preview.statement.bank.name,
              rowCount: chosen.length,
              importedAt: now,
            ),
          );

      final kinds = <int, CategoryKind>{};
      var learned = 0;
      for (final d in chosen) {
        final row = d.row;
        final isIncome = row.isIncome;
        final type = isIncome ? TxType.income : TxType.expense;
        final direction = isIncome ? CategoryKind.income : CategoryKind.expense;
        final categoryId = d.ownMoney ? null : d.categoryId;
        if (categoryId != null) {
          final kind = kinds[categoryId] ??= await _categoryKind(categoryId);
          if (kind != direction) {
            throw const LedgerException('categoryKindMismatch');
          }
        }
        final amount = row.amountMinor.abs();
        final id = await _db.into(_db.transactions).insert(
              TransactionsCompanion.insert(
                accountId: preview.accountId,
                type: type,
                amountMinor: amount,
                occurredAt: row.date,
                categoryId: Value(categoryId),
                note: Value(maskPersonalData(row.description)),
                importHash: Value(d.hash),
                meaning: Value(d.ownMoney ? TransferMeaning.own : null),
                importBatchId: Value(batchId),
                createdAt: now,
                updatedAt: now,
              ),
            );
        await _audit('transaction', '$id', 'create', {
          'accountId': preview.accountId,
          'type': type.name,
          'amountMinor': amount,
          'occurredAt': row.date.toIso8601String(),
          'categoryId': categoryId,
          'note': maskPersonalData(row.description),
          'importBatchId': batchId,
          if (d.ownMoney) 'meaning': 'own',
        });

        if (d.learnRule && categoryId != null) {
          if (await learnRule(row.description, direction, categoryId)) {
            learned++;
          }
        }
      }

      if (correction != null) {
        await _keepBalance(correction, corrected, batchId: batchId);
      }

      await _audit('import', '$batchId', 'create', {
        'accountId': preview.accountId,
        'bank': preview.statement.bank.name,
        'rows': chosen.length,
        'skipped': preview.rows.length - chosen.length,
        'reconciled': preview.statement.reconciled,
        'rulesLearned': learned,
        if (openingSet != null) 'openingSet': openingSet,
      });
      return ImportResult(batchId, chosen.length, learned);
    });
  }

  Future<CategoryKind> _categoryKind(int id) async {
    final row = await (_db.select(_db.categories)
          ..where((c) => c.id.equals(id) & c.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw const LedgerException('categoryNotFound');
    }
    return row.kind;
  }

  /// Remembers [categoryId] for the shop named in [description]. Call it
  /// inside a database transaction. True when a rule was added or changed.
  Future<bool> learnRule(String description, CategoryKind direction, int categoryId) async {
    // No phone numbers in saved rules; long texts must fit the column.
    var key = normalizeDescription(maskPersonalData(description));
    if (key.length > 120) {
      key = key.substring(0, 120).trim();
    }
    return key.length >= 2 && await _saveRule(key, direction, categoryId, _now());
  }

  /// True when a new rule was created or an existing one was changed.
  Future<bool> _saveRule(
    String key,
    CategoryKind direction,
    int categoryId,
    DateTime now,
  ) async {
    final existing = await (_db.select(_db.userRules)
          ..where((r) =>
              r.matchKey.equals(key) &
              r.direction.equals(direction.name) &
              r.deletedAt.isNull()))
        .getSingleOrNull();
    if (existing != null) {
      if (existing.categoryId == categoryId) {
        return false;
      }
      await (_db.update(_db.userRules)..where((r) => r.id.equals(existing.id)))
          .write(UserRulesCompanion(categoryId: Value(categoryId)));
      await _audit('rule', '${existing.id}', 'update', {
        'matchKey': key,
        'categoryId': {'from': existing.categoryId, 'to': categoryId},
      });
      return true;
    }
    final id = await _db.into(_db.userRules).insert(
          UserRulesCompanion.insert(
            matchKey: key,
            direction: direction,
            categoryId: categoryId,
            createdAt: now,
          ),
        );
    await _audit('rule', '$id', 'create', {
      'matchKey': key,
      'direction': direction.name,
      'categoryId': categoryId,
    });
    return true;
  }

  // ------------------------------------------------------------------ undo

  /// Soft-deletes every row of the batch that is still a plain operation.
  /// Rows already turned into transfers are removed together with their pair.
  Future<void> undoBatch(int batchId) {
    return _db.transaction(() async {
      final batch = await (_db.select(_db.importBatches)
            ..where((b) => b.id.equals(batchId)))
          .getSingleOrNull();
      if (batch == null) {
        throw const LedgerException('batchNotFound');
      }
      if (batch.undoneAt != null) {
        throw const LedgerException('batchAlreadyUndone');
      }
      final now = _now();
      final rows = await (_db.select(_db.transactions)
            ..where((t) =>
                t.importBatchId.equals(batchId) & t.deletedAt.isNull()))
          .get();
      // A correction made after this import, or one it was fitted to, still
      // tells the real balance.
      final latest = await lastCorrection(batch.accountId, exceptBatch: batchId);
      final correction = latest != null &&
              rows.isNotEmpty &&
              (rows.any((r) => r.isAdjustment) || rows.every((r) => r.id < latest.id))
          ? latest
          : null;
      final corrected = correction == null ? 0 : await _balanceAt(correction);
      final groups = <String>{};
      for (final r in rows) {
        final group = r.transferGroupId;
        if (group != null) {
          groups.add(group);
        }
      }
      // A pair linked with another statement is split first, so that the
      // other account keeps its operation.
      for (final group in groups) {
        final legs = await (_db.select(_db.transactions)
              ..where((t) => t.transferGroupId.equals(group) & t.deletedAt.isNull()))
            .get();
        if (legs.any((l) => l.importBatchId != batchId)) {
          await unlinkTransfer(group);
        }
      }
      // Payments that were also reported by a bank notification stay: they
      // are known without the statement.
      final captured = {
        for (final c in await (_db.select(_db.capturedNotifications)
              ..where((c) =>
                  c.status.equalsValue(CaptureStatus.matched) &
                  c.transactionId.isIn([for (final r in rows) r.id])))
            .get())
          c.transactionId!: c,
      };
      for (final r in rows) {
        final notification = captured[r.id];
        if (notification != null) {
          await (_db.update(_db.transactions)..where((t) => t.id.equals(r.id)))
              .write(TransactionsCompanion(
            importBatchId: const Value(null),
            importHash: const Value(null),
            occurredAt: Value(notification.postedAt),
            updatedAt: Value(now),
          ));
          await (_db.update(_db.capturedNotifications)
                ..where((c) => c.id.equals(notification.id)))
              .write(const CapturedNotificationsCompanion(
            status: Value(CaptureStatus.recorded),
          ));
          await _audit('transaction', '${r.id}', 'update', {
            'reason': 'importUndo',
            'importBatchId': {'from': batchId, 'to': null},
          });
          continue;
        }
        await (_db.update(_db.transactions)..where((t) => t.id.equals(r.id)))
            .write(TransactionsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
        ));
        await _audit('transaction', '${r.id}', 'delete', {
          'reason': 'importUndo',
          'importBatchId': batchId,
        });
      }
      await _restoreOpening(batch);
      if (correction != null) {
        await _keepBalance(correction, corrected);
      }
      await (_db.update(_db.importBatches)..where((b) => b.id.equals(batchId)))
          .write(ImportBatchesCompanion(undoneAt: Value(now)));
      await _audit('import', '$batchId', 'delete', {'rows': rows.length - captured.length});
    });
  }

  /// The last time the owner made the balance equal to the bank's.
  Future<TransactionRow?> lastCorrection(int accountId, {int? exceptBatch}) =>
      (_db.select(_db.transactions)
            ..where((t) =>
                t.accountId.equals(accountId) &
                t.isAdjustment.equals(true) &
                t.deletedAt.isNull() &
                (exceptBatch == null
                    ? const Constant(true)
                    : t.importBatchId.isNull() | t.importBatchId.equals(exceptBatch).not()))
            ..orderBy([(t) => OrderingTerm.desc(t.id)])
            ..limit(1))
          .getSingleOrNull();

  /// Balance of the account right after [correction].
  Future<int> _balanceAt(TransactionRow correction) async {
    final account = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(correction.accountId)))
        .getSingle();
    final rows = await (_db.select(_db.transactions)
          ..where((t) =>
              t.accountId.equals(correction.accountId) &
              t.deletedAt.isNull() &
              t.occurredAt.isSmallerOrEqualValue(correction.occurredAt)))
        .get();
    return rows.fold<int>(
      account.openingMinor,
      (sum, t) => t.type == TxType.income || t.type == TxType.transferIn
          ? sum + t.amountMinor
          : sum - t.amountMinor,
    );
  }

  /// Operations dated before a correction were already part of the balance the
  /// owner confirmed, so adding or removing them must not move it. The
  /// difference is a separate correcting row; undoing the batch removes it.
  Future<void> _keepBalance(TransactionRow correction, int expected, {int? batchId}) async {
    final diff = expected - await _balanceAt(correction);
    if (diff == 0) {
      return;
    }
    final now = _now();
    final type = diff > 0 ? TxType.income : TxType.expense;
    final id = await _db.into(_db.transactions).insert(TransactionsCompanion.insert(
          accountId: correction.accountId,
          type: type,
          amountMinor: diff.abs(),
          occurredAt: correction.occurredAt,
          note: Value(correction.note),
          isAdjustment: const Value(true),
          importBatchId: Value(batchId),
          createdAt: now,
          updatedAt: now,
        ));
    await _audit('transaction', '$id', 'create', {
      'accountId': correction.accountId,
      'type': type.name,
      'amountMinor': diff.abs(),
      'reason': 'keepCorrectedBalance',
      'correctionId': correction.id,
      if (batchId != null) 'importBatchId': batchId,
    });
  }

  static DateTime _coveredFrom(ParsedStatement statement) =>
      statement.periodFrom ??
      statement.rows.map((r) => r.date).reduce((a, b) => a.isBefore(b) ? a : b);

  /// What imports did to the opening balance of an account, oldest first.
  Future<List<({int batchId, int from, int to, DateTime? date})>> _openingChanges(
    int accountId,
  ) async {
    final batches = await (_db.select(_db.importBatches)
          ..where((b) => b.accountId.equals(accountId)))
        .get();
    final ids = {for (final b in batches) '${b.id}': b.id};
    if (ids.isEmpty) {
      return const [];
    }
    final log = await (_db.select(_db.auditLog)
          ..where((a) =>
              a.entityType.equals('import') &
              a.action.equals('create') &
              a.entityRef.isIn(ids.keys.toList()))
          ..orderBy([(a) => OrderingTerm.asc(a.id)]))
        .get();
    final changes = <({int batchId, int from, int to, DateTime? date})>[];
    for (final entry in log) {
      final details = jsonDecode(entry.detailsJson) as Map<String, Object?>;
      final set = details['openingSet'] as Map<String, Object?>?;
      if (set != null) {
        final date = set['date'] as String?;
        changes.add((
          batchId: ids[entry.entityRef]!,
          from: set['from']! as int,
          to: set['to']! as int,
          date: date == null ? null : DateTime.parse(date),
        ));
      }
    }
    return changes;
  }

  /// The day the current opening balance belongs to, or null if it was not
  /// taken from a statement (or the owner has changed it since).
  Future<DateTime?> openingAnchor(int accountId) async {
    final account = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(accountId)))
        .getSingleOrNull();
    final active = await (_db.select(_db.importBatches)
          ..where((b) => b.accountId.equals(accountId) & b.undoneAt.isNull())
          ..limit(1))
        .get();
    if (account == null || active.isEmpty) {
      return null;
    }
    final matching = (await _openingChanges(accountId))
        .where((c) => c.to == account.openingMinor);
    if (matching.isEmpty) {
      return null;
    }
    final change = matching.last;
    if (change.date != null) {
      return change.date;
    }
    // Imports made before the date was recorded: the earliest imported row.
    final rows = await (_db.select(_db.transactions)
          ..where((t) => t.importBatchId.equals(change.batchId))
          ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)])
          ..limit(1))
        .get();
    return rows.isEmpty ? null : rows.first.occurredAt;
  }

  /// Puts back the opening balance that an undone import had replaced, unless
  /// the owner has changed it since.
  Future<void> _restoreOpening(ImportBatchRow batch) async {
    final changes = await _openingChanges(batch.accountId);
    if (changes.isEmpty) {
      return;
    }
    final account = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(batch.accountId)))
        .getSingleOrNull();
    if (account == null) {
      return;
    }
    final others = await (_db.select(_db.importBatches)
          ..where((b) =>
              b.accountId.equals(batch.accountId) &
              b.undoneAt.isNull() &
              b.id.equals(batch.id).not())
          ..limit(1))
        .get();
    int? restored;
    if (others.isEmpty) {
      // The last import goes away: back to what was there before all of them.
      if (changes.any((c) => c.to == account.openingMinor)) {
        restored = changes.first.from;
      }
    } else {
      for (final c in changes) {
        if (c.batchId == batch.id && c.to == account.openingMinor) {
          restored = c.from;
        }
      }
    }
    if (restored == null || restored == account.openingMinor) {
      return;
    }
    await (_db.update(_db.accounts)..where((a) => a.id.equals(account.id)))
        .write(AccountsCompanion(openingMinor: Value(restored)));
    await _audit('account', '${account.id}', 'update', {
      'openingMinor': {'from': account.openingMinor, 'to': restored},
    });
  }

  Future<List<ImportBatchRow>> listBatches() {
    return (_db.select(_db.importBatches)
          ..orderBy([(b) => OrderingTerm.desc(b.id)]))
        .get();
  }

  // -------------------------------------------------------- transfer links

  /// Looks for expense/income pairs on different accounts that are probably
  /// one transfer. With [batchId], at least one side must come from that
  /// batch. Suggestions only; nothing is changed.
  Future<List<LinkSuggestion>> suggestLinks({int? batchId}) async {
    final plain = await (_db.select(_db.transactions)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.transferGroupId.isNull() &
              t.isAdjustment.equals(false) &
              t.type.isIn([TxType.income.name, TxType.expense.name])))
        .get();
    final accounts = await _db.select(_db.accounts).get();
    final currencyOf = {for (final a in accounts) a.id: a.currency};
    final nameOf = {for (final a in accounts) a.id: a.name};
    final byId = {for (final t in plain) t.id: t};

    final focus = batchId == null
        ? null
        : {for (final t in plain) if (t.importBatchId == batchId) t.id};

    final result = suggestTransferPairs([
      for (final t in plain)
        TransferCandidate(
          id: t.id,
          accountKey: 'acc${t.accountId}',
          date: t.occurredAt,
          amountMinor: t.type == TxType.expense ? -t.amountMinor : t.amountMinor,
          currency: currencyOf[t.accountId] ?? '',
        ),
    ]);
    return [
      for (final p in result)
        if (focus == null || focus.contains(p.outId) || focus.contains(p.inId))
          LinkSuggestion(
            outTransactionId: p.outId,
            inTransactionId: p.inId,
            feeMinor: p.feeMinor,
            unique: p.unique,
            outAccountName: nameOf[byId[p.outId]!.accountId] ?? '',
            inAccountName: nameOf[byId[p.inId]!.accountId] ?? '',
            amountMinor: byId[p.outId]!.amountMinor,
            currency: currencyOf[byId[p.outId]!.accountId] ?? '',
            date: byId[p.outId]!.occurredAt,
            note: byId[p.outId]!.note,
          ),
    ];
  }

  /// Turns an expense and an income on different accounts into one transfer.
  /// Their old types and categories are kept in the audit log so that
  /// [unlinkTransfer] can restore them. Returns the transfer group id.
  Future<String> linkAsTransfer(int outTransactionId, int inTransactionId) {
    return _db.transaction(() async {
      final out = await _plainTransaction(outTransactionId);
      final inc = await _plainTransaction(inTransactionId);
      if (out.type != TxType.expense || inc.type != TxType.income) {
        throw const LedgerException('invalidLinkTypes');
      }
      if (out.accountId == inc.accountId) {
        throw const LedgerException('sameAccount');
      }
      final group = _newGroupId();
      final now = _now();
      await (_db.update(_db.transactions)..where((t) => t.id.equals(out.id)))
          .write(TransactionsCompanion(
        type: const Value(TxType.transferOut),
        categoryId: const Value(null),
        transferGroupId: Value(group),
        updatedAt: Value(now),
      ));
      await (_db.update(_db.transactions)..where((t) => t.id.equals(inc.id)))
          .write(TransactionsCompanion(
        type: const Value(TxType.transferIn),
        categoryId: const Value(null),
        transferGroupId: Value(group),
        updatedAt: Value(now),
      ));
      await _audit('transfer', group, 'link', {
        'out': {'id': out.id, 'categoryId': out.categoryId},
        'in': {'id': inc.id, 'categoryId': inc.categoryId},
        'fromMinor': out.amountMinor,
        'toMinor': inc.amountMinor,
      });
      return group;
    });
  }

  /// Reverses [linkAsTransfer] for a transfer that was made by linking.
  Future<void> unlinkTransfer(String groupId) {
    return _db.transaction(() async {
      final log = await (_db.select(_db.auditLog)
            ..where((a) =>
                a.entityType.equals('transfer') &
                a.entityRef.equals(groupId) &
                a.action.equals('link')))
          .getSingleOrNull();
      if (log == null) {
        throw const LedgerException('notLinked');
      }
      final details = jsonDecode(log.detailsJson) as Map<String, Object?>;
      final out = details['out']! as Map<String, Object?>;
      final inc = details['in']! as Map<String, Object?>;
      final now = _now();
      await (_db.update(_db.transactions)
            ..where((t) => t.id.equals(out['id']! as int)))
          .write(TransactionsCompanion(
        type: const Value(TxType.expense),
        categoryId: Value(out['categoryId'] as int?),
        transferGroupId: const Value(null),
        updatedAt: Value(now),
      ));
      await (_db.update(_db.transactions)
            ..where((t) => t.id.equals(inc['id']! as int)))
          .write(TransactionsCompanion(
        type: const Value(TxType.income),
        categoryId: Value(inc['categoryId'] as int?),
        transferGroupId: const Value(null),
        updatedAt: Value(now),
      ));
      // A leg on a deleted account must not come back as income or expense.
      final gone = await (_db.select(_db.accounts)
            ..where((a) => a.deletedAt.isNotNull()))
          .get();
      await (_db.update(_db.transactions)
            ..where((t) =>
                t.id.isIn([out['id']! as int, (details['in']! as Map<String, Object?>)['id']! as int]) &
                t.accountId.isIn([for (final a in gone) a.id]) &
                t.deletedAt.isNull()))
          .write(TransactionsCompanion(deletedAt: Value(_now())));
      await _audit('transfer', groupId, 'unlink', details);
    });
  }

  Future<TransactionRow> _plainTransaction(int id) async {
    final row = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw const LedgerException('transactionNotFound');
    }
    if (row.transferGroupId != null) {
      throw const LedgerException('alreadyTransfer');
    }
    return row;
  }

  // --------------------------------------------------------------- helpers

  String _newGroupId() {
    final bytes = List<int>.generate(8, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _audit(
    String entityType,
    String entityRef,
    String action,
    Map<String, Object?> details,
  ) {
    return _db.into(_db.auditLog).insert(
          AuditLogCompanion.insert(
            entityType: entityType,
            entityRef: entityRef,
            action: action,
            detailsJson: jsonEncode(details),
            createdAt: _now(),
          ),
        );
  }
}
