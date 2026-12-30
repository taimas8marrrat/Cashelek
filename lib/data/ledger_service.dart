import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../core/money/money.dart';
import 'db/app_database.dart';

/// Business rule violation. [code] is stable and can be mapped to a
/// localized message in the UI.
class LedgerException implements Exception {
  const LedgerException(this.code, [this.message = '']);

  final String code;
  final String message;

  @override
  String toString() =>
      'LedgerException($code${message.isEmpty ? '' : ': $message'})';
}

/// All writes go through this class. Every change and its audit record are
/// saved in one database transaction, so they succeed or fail together.
///
/// Balance of an account = opening balance + income + incoming transfers
/// - expenses - outgoing transfers. Deleted rows are ignored.
class LedgerService {
  LedgerService(this._db, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;
  final Random _random = Random();

  // ---------------------------------------------------------------- people

  Future<int> createPerson({required String name, int? colorValue}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    return _db.transaction(() async {
      final id = await _db.into(_db.people).insert(
            PeopleCompanion.insert(
              name: trimmed,
              colorValue: colorValue == null
                  ? const Value.absent()
                  : Value(colorValue),
              createdAt: _now(),
            ),
          );
      await _audit('person', '$id', 'create', {'name': trimmed});
      return id;
    });
  }

  // -------------------------------------------------------------- accounts

  Future<int> createAccount({
    required String name,
    String currency = 'KZT',
    Money opening = Money.zero,
    String? bankKey,
    OwnerKind ownerKind = OwnerKind.mine,
    int? ownerPersonId,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    if (currency.trim().length != 3) {
      throw const LedgerException('invalidCurrency');
    }
    if (ownerKind == OwnerKind.person && ownerPersonId == null) {
      throw const LedgerException('ownerRequired');
    }
    final code = currency.trim().toUpperCase();
    return _db.transaction(() async {
      final id = await _db.into(_db.accounts).insert(
            AccountsCompanion.insert(
              name: trimmed,
              currency: code,
              openingMinor: Value(opening.minor),
              bankKey: Value(bankKey),
              ownerKind: ownerKind,
              ownerPersonId: Value(ownerPersonId),
              createdAt: _now(),
            ),
          );
      await _audit('account', '$id', 'create', {
        'name': trimmed,
        'currency': code,
        'openingMinor': opening.minor,
        'bankKey': bankKey,
        'ownerKind': ownerKind.name,
      });
      return id;
    });
  }

  Future<void> deleteAccount(int id) {
    return _db.transaction(() async {
      await _requireAccount(id);
      await (_db.update(_db.accounts)..where((a) => a.id.equals(id)))
          .write(AccountsCompanion(deletedAt: Value(_now())));
      // Its operations stop counting. Transfer legs stay, so that the
      // balance of the other account does not change.
      await (_db.update(_db.transactions)
            ..where((t) =>
                t.accountId.equals(id) &
                t.transferGroupId.isNull() &
                t.deletedAt.isNull()))
          .write(TransactionsCompanion(
        deletedAt: Value(_now()),
        updatedAt: Value(_now()),
      ));
      await _audit('account', '$id', 'delete', const {});
    });
  }

  Future<void> updateAccount(int id, {required String name, required Money opening}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    return _db.transaction(() async {
      final row = await _requireAccount(id);
      await (_db.update(_db.accounts)..where((a) => a.id.equals(id))).write(
        AccountsCompanion(name: Value(trimmed), openingMinor: Value(opening.minor)),
      );
      await _audit('account', '$id', 'update', {
        'name': trimmed,
        'openingMinor': {'from': row.openingMinor, 'to': opening.minor},
      });
    });
  }

  /// Only the user's own categories can be removed.
  Future<void> deleteCategory(int id) {
    return _db.transaction(() async {
      final now = _now();
      final count = await (_db.update(_db.categories)
            ..where((c) => c.id.equals(id) & c.nameKey.isNull() & c.deletedAt.isNull()))
          .write(CategoriesCompanion(deletedAt: Value(now)));
      if (count == 0) {
        throw const LedgerException('categoryNotFound');
      }
      await (_db.update(_db.budgets)..where((b) => b.categoryId.equals(id)))
          .write(BudgetsCompanion(deletedAt: Value(now)));
      await (_db.update(_db.userRules)..where((r) => r.categoryId.equals(id)))
          .write(UserRulesCompanion(deletedAt: Value(now)));
      await _audit('category', '$id', 'delete', const {});
    });
  }

  Future<void> deletePerson(int id) {
    return _db.transaction(() async {
      final used = await (_db.select(_db.accounts)
            ..where((a) => a.ownerPersonId.equals(id) & a.deletedAt.isNull()))
          .get();
      if (used.isNotEmpty) {
        throw const LedgerException('personInUse');
      }
      await (_db.update(_db.people)..where((p) => p.id.equals(id)))
          .write(PeopleCompanion(deletedAt: Value(_now())));
      await _audit('person', '$id', 'delete', const {});
    });
  }

  Future<List<AccountRow>> listAccounts() {
    return (_db.select(_db.accounts)
          ..where((a) => a.deletedAt.isNull())
          ..orderBy([(a) => OrderingTerm.asc(a.sortOrder), (a) => OrderingTerm.asc(a.id)]))
        .get();
  }

  Future<Money> accountBalance(int accountId) async {
    final account = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(accountId)))
        .getSingleOrNull();
    if (account == null) {
      throw const LedgerException('accountNotFound');
    }
    final row = await _db.customSelect(
      'SELECT COALESCE(SUM(CASE WHEN type IN (\'income\', \'transferIn\') '
      'THEN amount_minor ELSE -amount_minor END), 0) AS total '
      'FROM transactions WHERE account_id = ? AND deleted_at IS NULL',
      variables: [Variable.withInt(accountId)],
      readsFrom: {_db.transactions},
    ).getSingle();
    return Money(account.openingMinor + row.read<int>('total'));
  }

  // ------------------------------------------------------------ categories

  Future<int> createCategory({
    required String name,
    required CategoryKind kind,
    String iconKey = 'category',
    int colorValue = 0xFF607D8B,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('invalidName');
    }
    return _db.transaction(() async {
      final id = await _db.into(_db.categories).insert(
            CategoriesCompanion.insert(
              name: Value(trimmed),
              kind: kind,
              iconKey: Value(iconKey),
              colorValue: Value(colorValue),
              createdAt: _now(),
            ),
          );
      await _audit('category', '$id', 'create', {
        'name': trimmed,
        'kind': kind.name,
      });
      return id;
    });
  }

  Future<List<CategoryRow>> listCategories({CategoryKind? kind}) {
    final query = _db.select(_db.categories)
      ..where((c) => c.deletedAt.isNull() & c.isArchived.equals(false));
    if (kind != null) {
      query.where((c) => c.kind.equalsValue(kind));
    }
    return (query..orderBy([(c) => OrderingTerm.asc(c.id)])).get();
  }

  // ---------------------------------------------------------- transactions

  /// Adds an income or an expense. Transfers use [createTransfer].
  Future<int> addTransaction({
    required int accountId,
    required TxType type,
    required Money amount,
    required DateTime occurredAt,
    int? categoryId,
    String note = '',
    int? forPersonId,
    bool isAdjustment = false,
  }) async {
    if (type == TxType.transferIn || type == TxType.transferOut) {
      throw const LedgerException('useTransfer');
    }
    if (amount.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      await _requireAccount(accountId);
      if (categoryId != null) {
        await _requireCategory(
          categoryId,
          type == TxType.income ? CategoryKind.income : CategoryKind.expense,
        );
      }
      final now = _now();
      final id = await _db.into(_db.transactions).insert(
            TransactionsCompanion.insert(
              accountId: accountId,
              type: type,
              amountMinor: amount.minor,
              occurredAt: occurredAt,
              categoryId: Value(categoryId),
              note: Value(note),
              forPersonId: Value(forPersonId),
              isAdjustment: Value(isAdjustment),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _audit('transaction', '$id', 'create', {
        'accountId': accountId,
        'type': type.name,
        'amountMinor': amount.minor,
        'occurredAt': occurredAt.toIso8601String(),
        'categoryId': categoryId,
        'note': note,
        'forPersonId': forPersonId,
      });
      return id;
    });
  }

  /// Changes an income or an expense. Only the passed fields are changed.
  /// Use [clearCategory] to remove the category.
  Future<void> updateTransaction(
    int id, {
    Money? amount,
    DateTime? occurredAt,
    int? categoryId,
    bool clearCategory = false,
    String? note,
    bool? ownMoney,
  }) async {
    if (amount != null && amount.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final row = await _requireTransaction(id);
      if (row.transferGroupId != null) {
        throw const LedgerException('useTransfer');
      }
      if (categoryId != null) {
        await _requireCategory(
          categoryId,
          row.type == TxType.income
              ? CategoryKind.income
              : CategoryKind.expense,
        );
      }

      final changes = <String, Map<String, Object?>>{};
      if (amount != null && amount.minor != row.amountMinor) {
        changes['amountMinor'] = {'from': row.amountMinor, 'to': amount.minor};
      }
      if (occurredAt != null && occurredAt != row.occurredAt) {
        changes['occurredAt'] = {
          'from': row.occurredAt.toIso8601String(),
          'to': occurredAt.toIso8601String(),
        };
      }
      final newCategory = clearCategory ? null : (categoryId ?? row.categoryId);
      if (newCategory != row.categoryId) {
        changes['categoryId'] = {'from': row.categoryId, 'to': newCategory};
      }
      if (note != null && note != row.note) {
        changes['note'] = {'from': row.note, 'to': note};
      }
      final wasOwn = row.meaning == TransferMeaning.own;
      final own = ownMoney ?? wasOwn;
      if (own != wasOwn) {
        changes['meaning'] = {'from': row.meaning?.name, 'to': own ? 'own' : null};
      }
      if (changes.isEmpty) {
        return;
      }

      await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
        TransactionsCompanion(
          meaning: own == wasOwn
              ? const Value.absent()
              : Value(own ? TransferMeaning.own : null),
          amountMinor: amount == null ? const Value.absent() : Value(amount.minor),
          occurredAt: occurredAt == null ? const Value.absent() : Value(occurredAt),
          categoryId: Value(newCategory),
          note: note == null ? const Value.absent() : Value(note),
          updatedAt: Value(_now()),
        ),
      );
      await _audit('transaction', '$id', 'update', changes);
    });
  }

  /// Soft delete. Deleting one leg of a transfer deletes the whole transfer.
  Future<void> deleteTransaction(int id) {
    return _db.transaction(() async {
      final row = await _requireTransaction(id);
      final group = row.transferGroupId;
      if (group != null) {
        await _setTransferDeleted(group, deleted: true);
        return;
      }
      await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
        TransactionsCompanion(
          deletedAt: Value(_now()),
          updatedAt: Value(_now()),
        ),
      );
      await _audit('transaction', '$id', 'delete', const {});
    });
  }

  Future<void> restoreTransaction(int id) {
    return _db.transaction(() async {
      final row = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (row == null || row.deletedAt == null) {
        throw const LedgerException('notDeleted');
      }
      final group = row.transferGroupId;
      if (group != null) {
        await _setTransferDeleted(group, deleted: false);
        return;
      }
      await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
        TransactionsCompanion(
          deletedAt: const Value(null),
          updatedAt: Value(_now()),
        ),
      );
      await _audit('transaction', '$id', 'restore', const {});
    });
  }

  Future<List<TransactionRow>> listTransactions({
    int? accountId,
    DateTime? from,
    DateTime? to,
    int? limit,
  }) {
    final query = _db.select(_db.transactions)
      ..where((t) => t.deletedAt.isNull());
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    if (from != null) {
      query.where((t) => t.occurredAt.isBiggerOrEqualValue(from));
    }
    if (to != null) {
      query.where((t) => t.occurredAt.isSmallerThanValue(to));
    }
    query.orderBy([
      (t) => OrderingTerm.desc(t.occurredAt),
      (t) => OrderingTerm.desc(t.id),
    ]);
    if (limit != null) {
      query.limit(limit);
    }
    return query.get();
  }

  // ------------------------------------------------------------- transfers

  /// Moves money between two accounts and returns the transfer group id.
  ///
  /// Same currency: [toAmount] defaults to [fromAmount]; a smaller value
  /// means a fee. Different currencies: [toAmount] is required.
  Future<String> createTransfer({
    required int fromAccountId,
    required int toAccountId,
    required Money fromAmount,
    Money? toAmount,
    required DateTime occurredAt,
    String note = '',
  }) async {
    if (fromAccountId == toAccountId) {
      throw const LedgerException('sameAccount');
    }
    if (fromAmount.minor <= 0) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final from = await _requireAccount(fromAccountId);
      final to = await _requireAccount(toAccountId);
      final Money received;
      if (toAmount != null) {
        received = toAmount;
      } else if (from.currency == to.currency) {
        received = fromAmount;
      } else {
        throw const LedgerException('amountRequired');
      }
      if (received.minor <= 0) {
        throw const LedgerException('invalidAmount');
      }

      final group = _newGroupId();
      final now = _now();
      await _db.into(_db.transactions).insert(
            TransactionsCompanion.insert(
              accountId: fromAccountId,
              type: TxType.transferOut,
              amountMinor: fromAmount.minor,
              occurredAt: occurredAt,
              note: Value(note),
              transferGroupId: Value(group),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _db.into(_db.transactions).insert(
            TransactionsCompanion.insert(
              accountId: toAccountId,
              type: TxType.transferIn,
              amountMinor: received.minor,
              occurredAt: occurredAt,
              note: Value(note),
              transferGroupId: Value(group),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _audit('transfer', group, 'create', {
        'fromAccountId': fromAccountId,
        'toAccountId': toAccountId,
        'fromMinor': fromAmount.minor,
        'toMinor': received.minor,
        'occurredAt': occurredAt.toIso8601String(),
        'note': note,
      });
      return group;
    });
  }

  Future<void> updateTransfer(
    String groupId, {
    Money? fromAmount,
    Money? toAmount,
    DateTime? occurredAt,
    String? note,
  }) async {
    if ((fromAmount != null && fromAmount.minor <= 0) ||
        (toAmount != null && toAmount.minor <= 0)) {
      throw const LedgerException('invalidAmount');
    }
    return _db.transaction(() async {
      final legs = await _activeLegs(groupId);
      final out = legs.firstWhere((t) => t.type == TxType.transferOut);
      final incoming = legs.firstWhere((t) => t.type == TxType.transferIn);

      final changes = <String, Map<String, Object?>>{};
      if (fromAmount != null && fromAmount.minor != out.amountMinor) {
        changes['fromMinor'] = {'from': out.amountMinor, 'to': fromAmount.minor};
      }
      if (toAmount != null && toAmount.minor != incoming.amountMinor) {
        changes['toMinor'] = {'from': incoming.amountMinor, 'to': toAmount.minor};
      }
      if (occurredAt != null && occurredAt != out.occurredAt) {
        changes['occurredAt'] = {
          'from': out.occurredAt.toIso8601String(),
          'to': occurredAt.toIso8601String(),
        };
      }
      if (note != null && note != out.note) {
        changes['note'] = {'from': out.note, 'to': note};
      }
      if (changes.isEmpty) {
        return;
      }

      final now = _now();
      await (_db.update(_db.transactions)..where((t) => t.id.equals(out.id)))
          .write(TransactionsCompanion(
        amountMinor: fromAmount == null ? const Value.absent() : Value(fromAmount.minor),
        occurredAt: occurredAt == null ? const Value.absent() : Value(occurredAt),
        note: note == null ? const Value.absent() : Value(note),
        updatedAt: Value(now),
      ));
      await (_db.update(_db.transactions)..where((t) => t.id.equals(incoming.id)))
          .write(TransactionsCompanion(
        amountMinor: toAmount == null ? const Value.absent() : Value(toAmount.minor),
        occurredAt: occurredAt == null ? const Value.absent() : Value(occurredAt),
        note: note == null ? const Value.absent() : Value(note),
        updatedAt: Value(now),
      ));
      await _audit('transfer', groupId, 'update', changes);
    });
  }

  // ----------------------------------------------------------------- audit

  /// Newest first.
  Future<List<AuditRow>> listAudit({int limit = 200}) {
    return (_db.select(_db.auditLog)
          ..orderBy([(a) => OrderingTerm.desc(a.id)])
          ..limit(limit))
        .get();
  }

  // --------------------------------------------------------------- helpers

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

  Future<AccountRow> _requireAccount(int id) async {
    final row = await (_db.select(_db.accounts)
          ..where((a) => a.id.equals(id) & a.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw const LedgerException('accountNotFound');
    }
    return row;
  }

  Future<void> _requireCategory(int id, CategoryKind kind) async {
    final row = await (_db.select(_db.categories)
          ..where((c) => c.id.equals(id) & c.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw const LedgerException('categoryNotFound');
    }
    if (row.kind != kind) {
      throw const LedgerException('categoryKindMismatch');
    }
  }

  Future<TransactionRow> _requireTransaction(int id) async {
    final row = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw const LedgerException('transactionNotFound');
    }
    return row;
  }

  Future<List<TransactionRow>> _activeLegs(String groupId) async {
    final legs = await (_db.select(_db.transactions)
          ..where((t) => t.transferGroupId.equals(groupId) & t.deletedAt.isNull()))
        .get();
    if (legs.length != 2) {
      throw const LedgerException('transferNotFound');
    }
    return legs;
  }

  Future<void> _setTransferDeleted(String groupId, {required bool deleted}) async {
    final now = _now();
    final query = _db.update(_db.transactions)
      ..where((t) =>
          t.transferGroupId.equals(groupId) &
          (deleted ? t.deletedAt.isNull() : t.deletedAt.isNotNull()));
    final count = await query.write(
      TransactionsCompanion(
        deletedAt: Value(deleted ? now : null),
        updatedAt: Value(now),
      ),
    );
    if (count == 0) {
      throw const LedgerException('transferNotFound');
    }
    await _audit('transfer', groupId, deleted ? 'delete' : 'restore', const {});
  }

  String _newGroupId() {
    final time = _now().microsecondsSinceEpoch.toRadixString(36);
    final salt = _random.nextInt(1 << 31).toRadixString(36);
    return '$time-$salt';
  }
}
