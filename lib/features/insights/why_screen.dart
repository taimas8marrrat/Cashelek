import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/app_database.dart';
import '../../data/outlook.dart';
import '../../data/planning_service.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import 'insight_state.dart';

/// How the conclusion was made, and the answers that change it.
class WhyScreen extends ConsumerWidget {
  const WhyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.outWhy)),
      body: AsyncBody<Insights>(
        value: ref.watch(insightsProvider),
        builder: (data) => _body(context, ref, data.outlook),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, Outlook o) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final planning = ref.read(planningServiceProvider);
    final answers = ref.read(insightAnswersProvider.notifier);
    final accounts = [
      for (final a in ref.watch(accountsProvider).valueOrNull ?? const <AccountWithBalance>[])
        if (!a.account.isArchived &&
            a.account.ownerKind == OwnerKind.mine &&
            a.account.currency == baseCurrency)
          a.account,
    ];
    final goals = [
      for (final g in ref.watch(goalsProvider).valueOrNull ?? const <GoalStatus>[])
        if (g.savedMinor > 0) g,
    ];

    Widget line(String label, int minor, {String sign = '', bool bold = false}) {
      final style = (bold ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge)
          ?.copyWith(fontWeight: bold ? FontWeight.w700 : null);
      final sum = '$sign${formatWhole(context, minor)}';
      if (hasLargeText(context)) {
        // Beside the name a long sum would break in two.
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(label, style: style), Text(sum, style: theme.textTheme.titleMedium)],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: Text(label, style: style)),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: Text(
                sum,
                textAlign: TextAlign.end,
                style: style,
              ),
            ),
          ],
        ),
      );
    }

    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 4),
          child: Text(title, style: theme.textTheme.titleMedium),
        );
    final next = o.nextBill;
    final until = formatNearDay(context, o.lastDay);
    final notes = [
      // A half-made sum would look like a result.
      if (o.gap == null && o.freeMinor > 0)
        l10n.whyPerDay(formatWhole(context, o.perDayMinor), until),
      o.paceMinor == null
          ? l10n.whyNoPace
          : l10n.whyPace(formatWhole(context, o.paceMinor!)),
      l10n.whyNoFuture,
      if (next != null) l10n.whyNextBill(next.title, formatNearDay(context, next.dueDate)),
      for (final g in o.pastGoals) l10n.whyPastGoal(g.name),
      for (final a in o.balanceDoubt) l10n.whyDoubt(a.name),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                line(l10n.whyBalance, o.balanceMinor),
                if (o.billsMinor > 0)
                  line(l10n.whyBills(formatNearDay(context, o.billsTo)), o.billsMinor, sign: '−'),
                if (o.savedMinor > 0) line(l10n.whySaved, o.savedMinor, sign: '−'),
                if (o.contributionMinor > 0)
                  line(l10n.whyContribution, o.contributionMinor, sign: '−'),
                const Divider(),
                line(
                  o.freeMinor < 0 ? l10n.whyMissing : l10n.partFree,
                  o.freeMinor.abs(),
                  bold: true,
                ),
                if (o.gap != null) ...[
                  const SizedBox(height: 8),
                  Text(l10n.outUnknown, style: theme.textTheme.bodyMedium),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: HintText(n),
          ),
        const SizedBox(height: 12),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.event_outlined),
            title: Text(l10n.whyIncomeDate),
            subtitle: Text(
              o.incomeDateKnown
                  ? formatNearDay(context, ref.watch(insightAnswersProvider).incomeDate!)
                  : (o.askIncomeDate ? l10n.whyIncomePassed : l10n.whyIncomeNone),
            ),
            trailing: o.incomeDateKnown
                ? IconButton(
                    tooltip: l10n.whyIncomeClear,
                    icon: const Icon(Icons.close),
                    onPressed: () => answers.setIncomeDate(null),
                  )
                : const Icon(Icons.chevron_right),
            onTap: () async {
              final now = DateTime.now();
              final saved = ref.read(insightAnswersProvider).incomeDate;
              final first = DateTime(now.year, now.month, now.day + 1);
              final last = DateTime(now.year, now.month, now.day + 45);
              final picked = await showDatePicker(
                context: context,
                initialDate: saved != null && !saved.isBefore(first) && !saved.isAfter(last)
                    ? saved
                    : first,
                firstDate: first,
                lastDate: last,
              );
              if (picked != null) {
                await answers.setIncomeDate(picked);
              }
            },
          ),
        ),
        if (accounts.isNotEmpty) ...[
          section(l10n.whyAccounts),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final a in accounts)
                  SwitchListTile(
                    title: Text(a.name),
                    value: a.forSpending != false,
                    onChanged: (v) async {
                      await planning.setAccountForSpending(a.id, v);
                      ref.bump();
                    },
                  ),
              ],
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: HintText(l10n.whyOnlyOwn),
        ),
        if (goals.isNotEmpty) ...[
          section(l10n.whyGoals),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final g in goals)
                  SwitchListTile(
                    title: Text(g.goal.name),
                    subtitle: Text(formatShort(context, g.savedMinor, g.goal.currency)),
                    value: g.goal.inAccounts ?? g.goal.currency == baseCurrency,
                    onChanged: (v) async {
                      await planning.setGoalInAccounts(g.goal.id, v);
                      ref.bump();
                    },
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
