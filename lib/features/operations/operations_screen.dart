import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import 'operation_form_screen.dart';

class OperationsScreen extends ConsumerWidget {
  const OperationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final txs = ref.watch(monthTransactionsProvider);
    final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
    final categories = ref.watch(allCategoriesProvider).valueOrNull ?? const [];
    final filter = ref.watch(operationsAccountFilterProvider);

    final accountOf = <int, AccountRow>{
      for (final a in ref.watch(allAccountsProvider).valueOrNull ?? const <AccountRow>[])
        a.id: a,
    };
    final categoryOf = {for (final c in categories) c.id: c};

    void select(int? id) =>
        ref.read(operationsAccountFilterProvider.notifier).state = id;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.navOperations)),
      floatingActionButton: FloatingActionButton(
        heroTag: 'operations-add',
        tooltip: l10n.opNew,
        onPressed: () => openOperationForm(context, accountId: filter),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          const MonthSwitcher(),
          if (accounts.length > 1)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(l10n.opAllAccounts),
                      selected: filter == null,
                      onSelected: (_) => select(null),
                    ),
                  ),
                  for (final a in accounts)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(a.account.name),
                        selected: filter == a.account.id,
                        onSelected: (_) => select(a.account.id),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: AsyncBody<List<TransactionRow>>(
              value: txs,
              builder: (rows) {
                if (rows.isEmpty) {
                  return EmptyState(
                    icon: Icons.receipt_long_outlined,
                    text: l10n.opEmpty,
                  );
                }
                final days = _byDay(rows);
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                  itemCount: days.length,
                  itemBuilder: (context, i) => _DayGroup(
                    day: days[i].$1,
                    rows: days[i].$2,
                    all: rows,
                    accountOf: accountOf,
                    categoryOf: categoryOf,
                    oneAccount: filter != null || accounts.length < 2,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Rows arrive newest first. When all accounts are shown, the incoming leg
  /// of a transfer is folded into the outgoing one.
  static List<(DateTime, List<TransactionRow>)> _byDay(
    List<TransactionRow> rows,
  ) {
    final outGroups = {
      for (final t in rows)
        if (t.type == TxType.transferOut) t.transferGroupId,
    };
    final days = <(DateTime, List<TransactionRow>)>[];
    for (final t in rows) {
      if (t.type == TxType.transferIn && outGroups.contains(t.transferGroupId)) {
        continue;
      }
      final day = DateUtils.dateOnly(t.occurredAt);
      if (days.isEmpty || days.last.$1 != day) {
        days.add((day, []));
      }
      days.last.$2.add(t);
    }
    return days;
  }
}

class _DayGroup extends StatelessWidget {
  const _DayGroup({
    required this.day,
    required this.rows,
    required this.all,
    required this.accountOf,
    required this.categoryOf,
    required this.oneAccount,
  });

  final DateTime day;
  final List<TransactionRow> rows;
  final List<TransactionRow> all;
  final Map<int, AccountRow> accountOf;
  final Map<int, CategoryRow> categoryOf;

  /// Every row is from the same account, so its name says nothing new.
  final bool oneAccount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text(
            formatDay(context, day),
            style: theme.textTheme.titleSmall,
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const Divider(indent: 68),
                _row(context, rows[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, TransactionRow t) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = context.appColors;
    final account = accountOf[t.accountId];
    final currency = account?.currency ?? 'KZT';
    final isTransfer = t.transferGroupId != null;
    final isIn = t.type == TxType.income || t.type == TxType.transferIn;
    final category = t.categoryId == null ? null : categoryOf[t.categoryId];

    final isOwn = !isTransfer && t.meaning == TransferMeaning.own;

    // The other leg of a transfer, when both are in the list.
    final pair = isTransfer
        ? all
            .where((x) => x.transferGroupId == t.transferGroupId && x.id != t.id)
            .firstOrNull
        : null;
    final pairAccount = pair == null ? null : accountOf[pair.accountId];
    final folded = t.type == TxType.transferOut && pairAccount != null;

    final title = isTransfer
        ? l10n.opTransfer
        : (t.note.isNotEmpty ? t.note : categoryTitle(l10n, category));
    final details = [
      if (isOwn) l10n.opOwnMoney else if (!isTransfer && t.note.isNotEmpty) categoryTitle(l10n, category),
      if (folded)
        '${account?.name ?? ''} → ${pairAccount.name}'
      else if (account != null && !oneAccount)
        account.name,
      if (isTransfer && t.note.isNotEmpty) t.note,
    ].join(' · ');

    final money = formatShort(context, t.amountMinor, currency);
    final amount = folded ? money : '${isIn ? '+' : '−'}$money';
    final color = isTransfer
        ? theme.colorScheme.onSurfaceVariant
        : (isIn ? colors.income : theme.colorScheme.onSurface);
    final noCategory = !isTransfer && !isOwn && category == null;

    final sum = Text(amount, style: theme.textTheme.titleSmall?.copyWith(color: color));
    final large = hasLargeText(context);
    final caption = details.isEmpty
        ? null
        : Text(details, maxLines: large ? 2 : 1, overflow: TextOverflow.ellipsis);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: IconBadge(
        icon: isTransfer || isOwn ? Icons.swap_horiz : categoryIcon(category),
        color: noCategory ? colors.warning : null,
        background: noCategory ? colors.warningContainer : null,
      ),
      title: Text(title, maxLines: large ? 2 : 1, overflow: TextOverflow.ellipsis),
      subtitle: large
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [if (caption != null) caption, sum],
            )
          : caption,
      trailing: large ? null : sum,
      onTap: () => openOperationForm(context, transaction: t),
    );
  }
}
