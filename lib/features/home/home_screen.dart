import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../capture/capture_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/brand/brand_mark.dart';
import '../../data/outlook.dart';
import '../../data/planning_service.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../accounts/accounts_screen.dart';
import '../budgets/budgets_screen.dart';
import '../capture/review_screen.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import '../import/import_screen.dart';
import '../insights/idea_card.dart';
import '../insights/insight_state.dart';
import '../insights/outlook_card.dart';
import '../insights/transfers_screen.dart';
import '../operations/operation_form_screen.dart';
import '../recap/recap_screen.dart';
import '../reports/reports_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final accounts = ref.watch(accountsProvider);

    return Scaffold(
      appBar: AppBar(
        title: FitText(l10n.appTitle),
        actions: [
          IconButton(
            tooltip: l10n.homeReports,
            icon: const Icon(Icons.bar_chart_outlined),
            onPressed: () => Navigator.of(context, rootNavigator: true)
                .push(MaterialPageRoute<void>(builder: (_) => const ReportsScreen())),
          ),
        ],
      ),
      floatingActionButton: (accounts.valueOrNull?.isEmpty ?? true)
          ? null
          : FloatingActionButton(
              heroTag: 'home-add',
              tooltip: l10n.opNew,
              onPressed: () => openOperationForm(context),
              child: const Icon(Icons.add),
            ),
      body: AsyncBody<List<AccountWithBalance>>(
        value: accounts,
        builder: (list) {
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const BrandMark(size: 72),
                    const SizedBox(height: 16),
                    Text(l10n.homeEmptyTitle, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(l10n.homeEmptyBody, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      icon: const Icon(Icons.add),
                      label: Text(l10n.homeAddAccount),
                      onPressed: () => openAccountForm(context),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
            children: [
              const OutlookCard(),
              const SizedBox(height: 8),
              const _ActionSlot(),
              const _Upcoming(),
              const _GoalCard(),
              const _TransfersRow(),
              const SizedBox(height: 8),
              // The figures stay close, but they no longer come first.
              Card(
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  shape: const Border(),
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(l10n.homeDetails),
                  childrenPadding: const EdgeInsets.all(12),
                  children: [
                    const _BalanceCard(),
                    const SizedBox(height: 8),
                    _AccountStrip(accounts: list),
                    const SizedBox(height: 8),
                    const _MonthCard(),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.auto_awesome_outlined),
                        label: Text(l10n.recapOpen),
                        onPressed: () => Navigator.of(context, rootNavigator: true)
                            .push(MaterialPageRoute<void>(builder: (_) => const RecapScreen())),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file_outlined),
                label: Text(l10n.homeImport),
                onPressed: () => Navigator.of(context, rootNavigator: true)
                    .push(MaterialPageRoute<void>(builder: (_) => const ImportScreen())),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One thing to do at a time: an overdue payment is already in the list
/// below, so first come operations to check, then a question, then an idea.
class _ActionSlot extends ConsumerWidget {
  const _ActionSlot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if ((ref.watch(captureInboxProvider).valueOrNull?.toReview.length ?? 0) > 0) {
      return const _ReviewCard();
    }
    final insights = ref.watch(insightsProvider).valueOrNull;
    // The main card is asking something already.
    if (insights == null || insights.outlook.state == OutlookState.unknown) {
      return const SizedBox.shrink();
    }
    final question = insights.question;
    if (question != null) {
      return TransferQuestionCard(question);
    }
    final idea = insights.idea;
    return idea == null ? const SizedBox.shrink() : IdeaCard(idea);
  }
}

class _TransfersRow extends ConsumerWidget {
  const _TransfersRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = DateTime.now();
    final stats =
        ref.watch(transferStatsProvider(DateTime(now.year, now.month))).valueOrNull?.stats;
    if (stats == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: const IconBadge(icon: Icons.send_outlined),
          title: Text(l10n.trTitle),
          subtitle: Text(
            stats.count == 0
                ? l10n.trEmpty
                : l10n.trMonth(formatWhole(context, stats.totalMinor)),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            ref.read(selectedMonthProvider.notifier).state = DateTime(now.year, now.month);
            Navigator.of(context, rootNavigator: true)
                .push(MaterialPageRoute<void>(builder: (_) => const TransfersScreen()));
          },
        ),
      ),
    );
  }
}

class _BalanceCard extends ConsumerWidget {
  const _BalanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final balance = ref.watch(totalBalanceProvider).valueOrNull;
    final notes = [
      if (balance != null && balance.missingRates.isNotEmpty)
        l10n.labelMissingRates(balance.missingRates.join(', ')),
      if (balance != null && balance.hasOthers) l10n.homeWithoutOthers,
    ];
    return HeroCard(
      label: l10n.homeTotalBalance,
      value: formatShort(context, balance?.totalMinor ?? 0),
      note: notes.isEmpty ? null : notes.join('\n'),
    );
  }
}

/// Payments from notifications that wait for a category.
class _ReviewCard extends ConsumerWidget {
  const _ReviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(captureInboxProvider).valueOrNull?.toReview.length ?? 0;
    if (count == 0) {
      return const SizedBox.shrink();
    }
    final colors = context.appColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: IconBadge(
            icon: Icons.fact_check_outlined,
            color: colors.warning,
            background: colors.warningContainer,
          ),
          title: Text(AppLocalizations.of(context).reviewHome(count)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openReview(context),
        ),
      ),
    );
  }
}

/// Horizontal strip of accounts. Height follows the text size.
class _AccountStrip extends StatelessWidget {
  const _AccountStrip({required this.accounts});

  final List<AccountWithBalance> accounts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final a in accounts)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SizedBox(
                  width: 176,
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AccountDetailScreen(accountId: a.account.id),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              a.account.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                            const SizedBox(height: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                formatShort(context, a.balance.minor, a.account.currency),
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MonthCard extends ConsumerWidget {
  const _MonthCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = context.appColors;
    final month = DateTime.now();
    final summary = ref.watch(currentMonthSummaryProvider).valueOrNull;
    final budgets = ref.watch(currentMonthBudgetStatusesProvider).valueOrNull ?? const <BudgetStatus>[];
    final income = summary?.incomeMinor ?? 0;
    final expense = summary?.expenseMinor ?? 0;
    final net = summary?.netMinor ?? 0;
    final limit = budgets.fold<int>(0, (sum, b) => sum + b.limitMinor);
    final spent = budgets.fold<int>(0, (sum, b) => sum + b.spentMinor);
    final hot = budgets.where((b) => b.isOver || b.isNearLimit).toList();

    Widget row(String label, String value, {Color? color, bool bold = false}) {
      final style = bold ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: style?.copyWith(color: color, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    String signed(int minor, String sign) =>
        minor == 0 ? formatShort(context, 0) : '$sign${formatShort(context, minor)}';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.homeThisMonth}: ${formatMonth(context, month)}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            row(l10n.homeIncome, signed(income, '+'), color: colors.income),
            row(l10n.homeExpense, signed(expense, '−')),
            const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Divider()),
            row(
              l10n.homeNet,
              net > 0 ? signed(net, '+') : formatShort(context, net),
              bold: true,
            ),
            if (limit > 0) ...[
              const SizedBox(height: 12),
              ProgressLine(value: spent / limit, color: theme.colorScheme.primary),
              const SizedBox(height: 6),
              Text(
                l10n.budgetSpent(formatPlain(context, spent), formatShort(context, limit)),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
            if (hot.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(l10n.homeBudgetsAlert, style: theme.textTheme.titleSmall),
              for (final b in hot)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Icon(
                        b.isOver ? Icons.error_outline : Icons.warning_amber_rounded,
                        size: 20,
                        color: b.isOver ? colors.expense : colors.warning,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(categoryTitle(l10n, b.category))),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          b.isOver
                              ? l10n.budgetOver(formatShort(context, -b.leftMinor))
                              : l10n.budgetLeft(formatShort(context, b.leftMinor)),
                          textAlign: TextAlign.end,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: b.isOver ? colors.expense : colors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Upcoming extends ConsumerWidget {
  const _Upcoming();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final deadlines = ref.watch(deadlinesProvider).valueOrNull ?? const [];
    if (deadlines.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text(l10n.homeNextBill, style: Theme.of(context).textTheme.titleMedium),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [for (final d in deadlines.take(1)) DeadlineTile(deadline: d)],
          ),
        ),
      ],
    );
  }
}

/// The first goal that is not reached yet.
class _GoalCard extends ConsumerWidget {
  const _GoalCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final goals = ref.watch(goalsProvider).valueOrNull ?? const <GoalStatus>[];
    final open = goals.where((g) => !g.isDone).firstOrNull;
    if (open == null) {
      return const SizedBox.shrink();
    }
    final currency = open.goal.currency;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const IconBadge(icon: Icons.savings_outlined),
                  const SizedBox(width: 12),
                  Expanded(child: Text(open.goal.name, style: theme.textTheme.titleSmall)),
                ],
              ),
              const SizedBox(height: 12),
              ProgressLine(value: open.ratio, color: theme.colorScheme.primary),
              const SizedBox(height: 6),
              Text(
                l10n.goalSaved(
                  formatPlain(context, open.savedMinor, currency),
                  formatShort(context, open.goal.targetMinor, currency),
                ),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
