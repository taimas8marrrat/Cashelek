import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ledger_service.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../import/import_rules.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

/// Opens the operation form above the bottom navigation.
Future<void> openOperationForm(
  BuildContext context, {
  TransactionRow? transaction,
  int? accountId,
}) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => OperationFormScreen(
        transaction: transaction,
        initialAccountId: accountId,
      ),
    ),
  );
}

enum _Kind { expense, income, transfer }

class OperationFormScreen extends ConsumerStatefulWidget {
  const OperationFormScreen({super.key, this.transaction, this.initialAccountId});

  /// Set when an existing operation is edited.
  final TransactionRow? transaction;
  final int? initialAccountId;

  @override
  ConsumerState<OperationFormScreen> createState() => _OperationFormState();
}

class _OperationFormState extends ConsumerState<OperationFormScreen> {
  final _amount = TextEditingController();
  final _received = TextEditingController();
  final _note = TextEditingController();
  _Kind _kind = _Kind.expense;
  int? _accountId;
  int? _toAccountId;
  int? _categoryId;
  DateTime _date = DateTime.now();
  TransactionRow? _pair;
  bool _loaded = false;
  bool _saving = false;

  /// Same-currency transfer without a fee: the received amount follows the
  /// sent one.
  bool _receivedFollows = false;
  bool _linked = false;
  bool _ownMoney = false;

  bool get _editing => widget.transaction != null;
  bool get _isTransfer => _kind == _Kind.transfer;

  @override
  void initState() {
    super.initState();
    final tx = widget.transaction;
    if (tx == null) {
      _accountId = widget.initialAccountId;
      _loaded = true;
      return;
    }
    _date = tx.occurredAt;
    _note.text = tx.note;
    _categoryId = tx.categoryId;
    _ownMoney = tx.meaning == TransferMeaning.own;
    _accountId = tx.accountId;
    switch (tx.type) {
      case TxType.expense:
        _kind = _Kind.expense;
        _amount.text = _plain(tx.amountMinor);
        _loaded = true;
      case TxType.income:
        _kind = _Kind.income;
        _amount.text = _plain(tx.amountMinor);
        _loaded = true;
      case TxType.transferOut:
      case TxType.transferIn:
        _kind = _Kind.transfer;
        _loadPair(tx);
    }
  }

  Future<void> _loadPair(TransactionRow tx) async {
    final db = ref.read(appDatabaseProvider);
    final legs = await (db.select(db.transactions)
          ..where((t) =>
              t.transferGroupId.equals(tx.transferGroupId!) &
              t.deletedAt.isNull()))
        .get();
    final out = legs.firstWhere((t) => t.type == TxType.transferOut);
    final incoming = legs.firstWhere((t) => t.type == TxType.transferIn);
    final link = await (db.select(db.auditLog)
          ..where((a) =>
              a.entityType.equals('transfer') &
              a.entityRef.equals(tx.transferGroupId!) &
              a.action.equals('link')))
        .get();
    if (!mounted) {
      return;
    }
    setState(() {
      _linked = link.isNotEmpty;
      _accountId = out.accountId;
      _toAccountId = incoming.accountId;
      _amount.text = _plain(out.amountMinor);
      _received.text = _plain(incoming.amountMinor);
      _pair = tx.type == TxType.transferOut ? incoming : out;
      _receivedFollows = out.amountMinor == incoming.amountMinor;
      _loaded = true;
    });
  }

  /// Cash and moves between cards: only the owner knows whose card it was.
  bool get _canBeOwn {
    final tx = widget.transaction;
    return tx != null &&
        !tx.isAdjustment &&
        !_isTransfer &&
        (tx.meaning == TransferMeaning.own ||
            ownMoneyHint(tx.note, isIncome: tx.type == TxType.income) != TransferHint.none);
  }

  String _plain(int minor) => ThousandsFormatter()
      .formatEditUpdate(
        TextEditingValue.empty,
        TextEditingValue(
          text: '${minor ~/ 100}${minor % 100 == 0 ? '' : ',${(minor % 100).toString().padLeft(2, '0')}'}',
        ),
      )
      .text;

  @override
  void dispose() {
    _amount.dispose();
    _received.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // A second tap must not create a second operation.
    if (_saving) {
      return;
    }
    _saving = true;
    final l10n = AppLocalizations.of(context);
    final ledger = ref.read(ledgerServiceProvider);
    final amount = readMoney(_amount);
    try {
      if (amount == null || amount.minor <= 0) {
        throw const _Invalid();
      }
      if (_isTransfer) {
        final from = _accountId;
        final to = _toAccountId;
        if (from == null || to == null) {
          throw const LedgerException('sameAccount');
        }
        final accounts = ref.read(accountsProvider).valueOrNull ?? const [];
        String? currencyOf(int id) =>
            accounts.where((a) => a.account.id == id).firstOrNull?.account.currency;
        final sameCurrency = currencyOf(from) == currencyOf(to);
        final received = !_editing && sameCurrency
            ? null
            : (_receivedFollows && sameCurrency ? amount : readMoney(_received));
        // Never copy the sent sum into an account of another currency.
        if (!sameCurrency && (received == null || received.minor <= 0)) {
          throw const _Invalid();
        }
        if (_editing) {
          await ledger.updateTransfer(
            widget.transaction!.transferGroupId!,
            fromAmount: amount,
            toAmount: received ?? amount,
            occurredAt: _date,
            note: _note.text.trim(),
          );
        } else {
          await ledger.createTransfer(
            fromAccountId: from,
            toAccountId: to,
            fromAmount: amount,
            toAmount: received,
            occurredAt: _date,
            note: _note.text.trim(),
          );
        }
      } else if (_editing) {
        await ledger.updateTransaction(
          widget.transaction!.id,
          amount: amount,
          occurredAt: _date,
          // An untouched category stays, even one deleted since.
          categoryId: _categoryId == widget.transaction!.categoryId ? null : _categoryId,
          clearCategory: _categoryId == null,
          note: _note.text.trim(),
          ownMoney: _canBeOwn ? _ownMoney : null,
        );
      } else {
        final account = _accountId;
        if (account == null) {
          throw const _Invalid();
        }
        await ledger.addTransaction(
          accountId: account,
          type: _kind == _Kind.income ? TxType.income : TxType.expense,
          amount: amount,
          occurredAt: _date,
          categoryId: _categoryId,
          note: _note.text.trim(),
        );
      }
      ref.bump();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on _Invalid {
      _saving = false;
      if (mounted) {
        showMessage(context, l10n.errInvalidAmount);
      }
    } catch (e) {
      _saving = false;
      if (mounted) {
        showError(context, e);
      }
    }
  }

  Future<void> _unlink() async {
    try {
      await ref
          .read(importServiceProvider)
          .unlinkTransfer(widget.transaction!.transferGroupId!);
      ref.bump();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final tx = widget.transaction!;
    final ledger = ref.read(ledgerServiceProvider);
    // Taken now: the screen is gone when "undo" is tapped.
    final revision = ref.read(revisionProvider.notifier);
    await ledger.deleteTransaction(tx.id);
    ref.bump();
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        persist: false,
        content: Text(l10n.opDeleted),
        action: SnackBarAction(
          label: l10n.actionUndo,
          onPressed: () async {
            await ledger.restoreTransaction(tx.id);
            revision.state++;
          },
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
    final categories = ref.watch(categoriesProvider).valueOrNull ?? const [];
    if (!_editing && _accountId == null && accounts.isNotEmpty) {
      _accountId = accounts.first.account.id;
    }
    final fromAccount = accounts
        .map((a) => a.account)
        .where((a) => a.id == _accountId)
        .firstOrNull;
    final toAccount = accounts
        .map((a) => a.account)
        .where((a) => a.id == _toAccountId)
        .firstOrNull;
    final crossCurrency = _isTransfer &&
        fromAccount != null &&
        toAccount != null &&
        fromAccount.currency != toAccount.currency;
    final kind = _kind == _Kind.income ? CategoryKind.income : CategoryKind.expense;
    final shownCategories = categories.where((c) => c.kind == kind).toList();

    return Scaffold(
      appBar: AppBar(
        title: FitText(_editing ? l10n.opEdit : l10n.opNew),
        actions: [
          if (_linked)
            IconButton(
              tooltip: l10n.opUnlink,
              icon: const Icon(Icons.link_off),
              onPressed: _unlink,
            ),
          if (_editing)
            IconButton(
              tooltip: l10n.actionDelete,
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : accounts.isEmpty
              ? EmptyState(icon: Icons.account_balance_wallet_outlined, text: l10n.opNeedAccount)
              // The save button stays above the keyboard, outside the list.
              : Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          SegmentedButton<_Kind>(
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(value: _Kind.expense, label: FitText(l10n.opExpense)),
                              ButtonSegment(value: _Kind.income, label: FitText(l10n.opIncome)),
                              ButtonSegment(value: _Kind.transfer, label: FitText(l10n.opTransfer)),
                            ],
                            selected: {_kind},
                            onSelectionChanged: _editing
                                ? null
                                : (s) => setState(() {
                                      // Categories of income and expenses differ.
                                      if ((_kind == _Kind.income) != (s.first == _Kind.income)) {
                                        _categoryId = null;
                                      }
                                      _kind = s.first;
                                    }),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _amount,
                            onChanged: (v) {
                              if (_receivedFollows) {
                                _received.text = v;
                              }
                            },
                            autofocus: !_editing,
                            inputFormatters: [ThousandsFormatter()],
                            textAlign: TextAlign.center,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: Theme.of(context)
                                .textTheme
                                .displaySmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                            decoration: InputDecoration(
                              labelText: l10n.opAmount,
                              suffixText: fromAccount == null
                                  ? null
                                  : currencySymbol(fromAccount.currency),
                            ),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<int>(
                            style: Theme.of(context).textTheme.bodyLarge,
                            value: accounts.any((a) => a.account.id == _accountId) ? _accountId : null,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: _isTransfer ? l10n.opFromAccount : l10n.opAccount,
                            ),
                            items: [
                              for (final a in accounts)
                                DropdownMenuItem(value: a.account.id, child: Text(a.account.name)),
                            ],
                            onChanged: _editing ? null : (v) => setState(() => _accountId = v),
                          ),
                          if (_isTransfer) ...[
                            const SizedBox(height: 12),
                            DropdownButtonFormField<int>(
                              style: Theme.of(context).textTheme.bodyLarge,
                              value: accounts.any((a) => a.account.id == _toAccountId) ? _toAccountId : null,
                              isExpanded: true,
                              decoration: InputDecoration(labelText: l10n.opToAccount),
                              items: [
                                for (final a in accounts)
                                  DropdownMenuItem(value: a.account.id, child: Text(a.account.name)),
                              ],
                              onChanged: _editing ? null : (v) => setState(() => _toAccountId = v),
                            ),
                            if (crossCurrency || (_editing && _pair != null)) ...[
                              const SizedBox(height: 12),
                              MoneyField(
                                controller: _received,
                                onChanged: (_) => _receivedFollows = false,
                                label: l10n.opReceived,
                                suffix: toAccount == null ? null : currencySymbol(toAccount.currency),
                              ),
                            ],
                          ] else ...[
                            if (_canBeOwn)
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(l10n.opOwnMoney),
                                subtitle: Text(l10n.opOwnMoneyHint),
                                value: _ownMoney,
                                onChanged: (v) => setState(() => _ownMoney = v),
                              ),
                            if (!_ownMoney) ...[
                              const SizedBox(height: 16),
                              Text(l10n.opCategory, style: Theme.of(context).textTheme.titleSmall),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  for (final c in <CategoryRow?>[null, ...shownCategories])
                                    ChoiceChip(
                                      showCheckmark: false,
                                      avatar: Icon(
                                        _categoryId == c?.id ? Icons.check : categoryIcon(c),
                                        size: 18,
                                      ),
                                      label: Text(categoryTitle(l10n, c)),
                                      selected: _categoryId == c?.id,
                                      onSelected: (_) => setState(() => _categoryId = c?.id),
                                    ),
                                ],
                              ),
                            ],
                          ],
                          const SizedBox(height: 12),
                          Card(
                            child: ListTile(
                              leading: const IconBadge(icon: Icons.event_outlined),
                              title: Text(l10n.opDate),
                              subtitle: Text([
                                formatDay(context, _date),
                                if (widget.transaction?.importBatchId != null) l10n.opImportedFrom,
                              ].join(' · ')),
                              onTap: () async {
                                final picked = await pickDate(context, _date);
                                if (picked != null) {
                                  setState(() => _date = picked);
                                }
                              },
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _note,
                            decoration: InputDecoration(labelText: l10n.opNote),
                            minLines: 1,
                            maxLines: 3,
                          ),
                        ],
                      ),
                    ),
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton(onPressed: _save, child: Text(l10n.actionSave)),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _Invalid implements Exception {
  const _Invalid();
}
