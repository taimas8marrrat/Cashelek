import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import '../import/import_screen.dart';
import '../operations/operation_form_screen.dart';

Future<T?> _push<T>(BuildContext context, Widget screen) {
  return Navigator.of(context, rootNavigator: true)
      .push<T>(MaterialPageRoute<T>(builder: (_) => screen));
}

Future<void> openAccountForm(BuildContext context) => _push<void>(context, const AccountFormScreen());

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final accounts = ref.watch(accountsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.navAccounts)),
      floatingActionButton: FloatingActionButton(
        heroTag: 'accounts-add',
        onPressed: () => openAccountForm(context),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody<List<AccountWithBalance>>(
        value: accounts,
        builder: (list) {
          if (list.isEmpty) {
            return EmptyState(icon: Icons.account_balance_wallet_outlined, text: l10n.accEmpty);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
            children: [
              for (final a in list)
                Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: const IconBadge(icon: Icons.account_balance_wallet_outlined),
                    title: Text(a.account.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text([
                      if (a.account.bankKey != null) _bankName(a.account.bankKey),
                      _ownerLabel(l10n, a.account),
                    ].join(' · ')),
                    trailing: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.38),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          formatMoney(context, a.balance.minor, a.account.currency),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                    onTap: () => _push<void>(context, AccountDetailScreen(accountId: a.account.id)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

String _bankName(String? key) => switch (key) {
      'kaspi' => 'Kaspi',
      'halyk' => 'Halyk',
      'freedom' => 'Freedom',
      null => '—',
      // A bank added by hand is stored by its name.
      _ => key,
    };

String _ownerLabel(AppLocalizations l10n, AccountRow a) => switch (a.ownerKind) {
      OwnerKind.mine => l10n.ownerMine,
      OwnerKind.shared => l10n.ownerShared,
      OwnerKind.person => l10n.ownerPerson,
    };

class AccountFormScreen extends ConsumerStatefulWidget {
  const AccountFormScreen({super.key});

  @override
  ConsumerState<AccountFormScreen> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountFormScreen> {
  static const _currencies = ['KZT', 'USD', 'EUR', 'RUB', 'CNY'];
  static const _banks = <String?>[null, 'kaspi', 'halyk', 'freedom', _otherBank];
  static const _otherBank = 'other';
  final _customBank = TextEditingController();
  final _name = TextEditingController();
  final _opening = TextEditingController();
  String _currency = 'KZT';
  String? _bank;
  OwnerKind _owner = OwnerKind.mine;
  int? _personId;

  @override
  void dispose() {
    _name.dispose();
    _opening.dispose();
    _customBank.dispose();
    super.dispose();
  }

  Future<void> _addPerson() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.personNew),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: InputDecoration(labelText: l10n.personName),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.actionCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(l10n.actionSave),
          ),
        ],
      ),
    );
    if (name == null) {
      return;
    }
    try {
      final id = await ref.read(ledgerServiceProvider).createPerson(name: name);
      ref.bump();
      setState(() => _personId = id);
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  bool _saving = false;

  Future<void> _save() async {
    // A second tap must not create a second account.
    if (_saving) {
      return;
    }
    _saving = true;
    try {
      final opening = _opening.text.trim().isEmpty ? Money.zero : Money.tryParse(_opening.text);
      if (opening == null) {
        throw const LedgerInvalidInput();
      }
      await ref.read(ledgerServiceProvider).createAccount(
            name: _name.text,
            currency: _currency,
            opening: opening,
            bankKey: _bank != _otherBank
                ? _bank
                : (_customBank.text.trim().isEmpty ? null : _customBank.text.trim()),
            ownerKind: _owner,
            ownerPersonId: _owner == OwnerKind.person ? _personId : null,
          );
      ref.bump();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on LedgerInvalidInput {
      _saving = false;
      if (mounted) {
        showMessage(context, AppLocalizations.of(context).errInvalidAmount);
      }
    } catch (e) {
      _saving = false;
      if (mounted) {
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final people = ref.watch(peopleProvider).valueOrNull ?? const [];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accNew)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            maxLength: 80,
            decoration: InputDecoration(labelText: l10n.accName),
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            value: _bank,
            decoration: InputDecoration(labelText: l10n.accBank),
            items: [
              for (final b in _banks)
                DropdownMenuItem(
                  value: b,
                  child: Text(b == _otherBank ? l10n.accBankOther : _bankName(b)),
                ),
            ],
            onChanged: (v) => setState(() => _bank = v),
          ),
          if (_bank == _otherBank) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _customBank,
              maxLength: 40,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: l10n.accBankName),
            ),
          ],
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _currency,
            decoration: InputDecoration(labelText: l10n.accCurrency),
            items: [for (final c in _currencies) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: (v) => setState(() => _currency = v ?? 'KZT'),
          ),
          const SizedBox(height: 12),
          MoneyField(
            controller: _opening,
            label: l10n.accOpening,
            suffix: currencySymbol(_currency),
            allowNegative: true,
          ),
          const SizedBox(height: 16),
          Text(l10n.accOwner, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          SegmentedButton<OwnerKind>(
            segments: [
              ButtonSegment(value: OwnerKind.mine, label: Text(l10n.ownerMine)),
              ButtonSegment(value: OwnerKind.shared, label: Text(l10n.ownerShared)),
              ButtonSegment(value: OwnerKind.person, label: Text(l10n.ownerPerson)),
            ],
            selected: {_owner},
            onSelectionChanged: (s) => setState(() => _owner = s.first),
          ),
          if (_owner == OwnerKind.person) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    value: people.any((p) => p.id == _personId) ? _personId : null,
                    decoration: InputDecoration(labelText: l10n.personName),
                    items: [
                      for (final p in people) DropdownMenuItem(value: p.id, child: Text(p.name)),
                    ],
                    onChanged: (v) => setState(() => _personId = v),
                  ),
                ),
                IconButton(onPressed: _addPerson, icon: const Icon(Icons.person_add_alt)),
              ],
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: Text(l10n.actionSave)),
        ],
      ),
    );
  }
}

class LedgerInvalidInput implements Exception {
  const LedgerInvalidInput();
}

class AccountDetailScreen extends ConsumerWidget {
  const AccountDetailScreen({super.key, required this.accountId});

  final int accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
    final found = accounts.where((a) => a.account.id == accountId).firstOrNull;
    if (found == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    final txs = ref.watch(accountTransactionsProvider(accountId));
    final account = found.account;
    final categories = ref.watch(categoriesProvider).valueOrNull ?? const [];
    final categoryOf = {for (final c in categories) c.id: c};
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(account.name),
        actions: [
          IconButton(
            tooltip: l10n.actionEdit,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _editAccount(context, ref, account),
          ),
          IconButton(
            tooltip: l10n.actionDelete,
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await confirm(
                context,
                l10n.accDeleteConfirm,
                l10n.actionDelete,
                l10n.actionCancel,
              );
              if (!ok) {
                return;
              }
              await ref.read(ledgerServiceProvider).deleteAccount(accountId);
              final filter = ref.read(operationsAccountFilterProvider.notifier);
              if (filter.state == accountId) {
                filter.state = null;
              }
              ref.bump();
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'account-add-operation',
        onPressed: () => openOperationForm(context, accountId: accountId),
        child: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HeroCard(
                  label: l10n.accBalance,
                  value: formatMoney(context, found.balance.minor, account.currency),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(l10n.accReconcile),
                  onPressed: () => _reconcile(context, ref, account, found.balance),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(l10n.accImportHere),
                  onPressed: () => _push<void>(context, ImportScreen(accountId: accountId)),
                ),
              ],
            ),
          ),
          ...txs.maybeWhen(
            data: (rows) => [
              if (rows.isNotEmpty)
                Card(
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final t in rows)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                          leading: IconBadge(
                            icon: t.transferGroupId != null
                                ? Icons.swap_horiz
                                : categoryIcon(categoryOf[t.categoryId]),
                          ),
                          title: Text(
                            t.transferGroupId != null
                                ? l10n.opTransfer
                                : (t.categoryId == null && t.note.isNotEmpty
                                    ? t.note
                                    : categoryTitle(l10n, categoryOf[t.categoryId])),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(formatDay(context, t.occurredAt)),
                          trailing: Text(
                            '${t.type == TxType.income || t.type == TxType.transferIn ? '+' : '−'}'
                            '${formatMoney(context, t.amountMinor, account.currency)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: t.type == TxType.income
                                  ? context.appColors.income
                                  : null,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onTap: () => openOperationForm(context, transaction: t),
                        ),
                    ],
                  ),
                ),
            ],
            orElse: () => const <Widget>[],
          ),
        ],
      ),
    );
  }

  Future<void> _editAccount(BuildContext context, WidgetRef ref, AccountRow account) async {
    final l10n = AppLocalizations.of(context);
    final name = TextEditingController(text: account.name);
    final minor = account.openingMinor;
    final abs = minor.abs();
    final opening = TextEditingController(
      text: '${minor < 0 ? '-' : ''}${abs ~/ 100},${(abs % 100).toString().padLeft(2, '0')}',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.actionEdit),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              maxLength: 80,
              decoration: InputDecoration(labelText: l10n.accName),
            ),
            MoneyField(
              controller: opening,
              label: l10n.accOpening,
              suffix: currencySymbol(account.currency),
              allowNegative: true,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.actionSave)),
        ],
      ),
    );
    if (ok != true || !context.mounted) {
      return;
    }
    final money = Money.tryParse(opening.text);
    if (money == null) {
      showMessage(context, l10n.errInvalidAmount);
      return;
    }
    try {
      await ref
          .read(ledgerServiceProvider)
          .updateAccount(account.id, name: name.text, opening: money);
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }

  Future<void> _reconcile(
    BuildContext context,
    WidgetRef ref,
    AccountRow account,
    Money calculated,
  ) async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final actual = Money.tryParse(controller.text);
          final diff = actual == null ? null : actual.minor - calculated.minor;
          return AlertDialog(
            scrollable: true,
            title: Text(l10n.accReconcile),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l10n.accCalculated}: ${formatMoney(ctx, calculated.minor, account.currency)}'),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  inputFormatters: [ThousandsFormatter(allowNegative: true)],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(labelText: l10n.accActual),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                if (diff != null)
                  Text(
                    diff == 0
                        ? l10n.accReconcileOk
                        : '${l10n.accDifference}: ${formatMoney(ctx, diff, account.currency)}',
                  ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.actionCancel)),
              if (diff != null && diff != 0)
                FilledButton(
                  onPressed: () async {
                    await ref.read(reportServiceProvider).adjustToActual(
                          account.id,
                          actual!,
                          note: l10n.accAdjustNote,
                        );
                    ref.bump();
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                    }
                  },
                  child: Text(l10n.accReconcileFix),
                ),
            ],
          );
        },
      ),
    );
  }
}
