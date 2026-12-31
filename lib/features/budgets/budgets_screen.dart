import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/planning_service.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import 'plan_dialogs.dart';

class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: FitText(l10n.navBudgets),
          bottom: TabBar(
            // Large names scroll instead of being cut off.
            isScrollable: hasLargeText(context),
            tabs: [
              Tab(text: l10n.tabBudgets),
              Tab(text: l10n.tabGoals),
              Tab(text: l10n.tabDeadlines),
            ],
          ),
        ),
        body: const TabBarView(children: [_BudgetsTab(), _GoalsTab(), _DeadlinesTab()]),
      ),
    );
  }
}

Color _barColor(BuildContext context, BudgetStatus s) {
  if (s.isOver) {
    return Theme.of(context).colorScheme.error;
  }
  if (s.isNearLimit) {
    return context.appColors.warning;
  }
  return Theme.of(context).colorScheme.primary;
}

// ------------------------------------------------------------------ budgets

class _BudgetsTab extends ConsumerWidget {
  const _BudgetsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final statuses = ref.watch(budgetStatusesProvider);
    final categories = ref.watch(categoriesProvider).valueOrNull ?? const [];
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(context, ref, null, categories),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          const MonthSwitcher(),
          Expanded(
            child: AsyncBody<List<BudgetStatus>>(
              value: statuses,
              builder: (list) {
                if (list.isEmpty) {
                  return EmptyState(icon: Icons.pie_chart_outline, text: l10n.budgetEmpty);
                }
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                  children: [
                    for (final s in list) _BudgetCard(
                      status: s,
                      onTap: () => _edit(context, ref, s, categories),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    BudgetStatus? current,
    List<CategoryRow> categories,
  ) async {
    final l10n = AppLocalizations.of(context);
    final used = (ref.read(budgetStatusesProvider).valueOrNull ?? const [])
        .map((s) => s.category.id)
        .toSet();
    final options = categories
        .where((c) => c.kind == CategoryKind.expense && (current != null || !used.contains(c.id)))
        .toList();
    if (options.isEmpty) {
      showMessage(context, l10n.budgetAllSet);
      return;
    }
    int? categoryId = current?.category.id ?? options.firstOrNull?.id;
    final limit = TextEditingController(
      text: current == null
          ? ''
          : '${current.limitMinor ~/ 100}'
              '${current.limitMinor % 100 == 0 ? '' : ',${(current.limitMinor % 100).toString().padLeft(2, '0')}'}',
    );
    var wrong = false;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          scrollable: true,
          title: Text(l10n.budgetNew),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                style: Theme.of(context).textTheme.bodyLarge,
                isExpanded: true,
                value: categoryId,
                decoration: InputDecoration(labelText: l10n.opCategory),
                items: [
                  for (final c in options)
                    DropdownMenuItem(value: c.id, child: Text(categoryTitle(l10n, c))),
                ],
                onChanged: current != null ? null : (v) => setState(() => categoryId = v),
              ),
              const SizedBox(height: 12),
              MoneyField(controller: limit, label: l10n.budgetLimit, suffix: '₸'),
              if (wrong)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.errInvalidAmount, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
            ],
          ),
          actions: [
            if (current != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'delete'),
                child: Text(l10n.actionDelete),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.actionCancel)),
            FilledButton(
              onPressed: () {
                if ((Money.tryParse(limit.text)?.minor ?? 0) > 0) {
                  Navigator.pop(ctx, 'save');
                } else {
                  setState(() => wrong = true);
                }
              },
              child: Text(l10n.actionSave),
            ),
          ],
        ),
      ),
    );
    final amount = Money.tryParse(limit.text);
    if (action == null || !context.mounted) {
      return;
    }
    final planning = ref.read(planningServiceProvider);
    try {
      if (action == 'delete' && current != null) {
        await planning.removeBudget(current.budget.id);
      } else if (categoryId != null) {
        await planning.setBudget(categoryId!, amount ?? Money.zero);
      }
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.status, required this.onTap});

  final BudgetStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = status;
    final caption =
        theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBadge(icon: categoryIcon(s.category)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(categoryTitle(l10n, s.category), style: theme.textTheme.titleSmall),
                        // Under the name, so that a long sum is never split.
                        Text(
                          s.isOver
                              ? l10n.budgetOver(formatShort(context, -s.leftMinor))
                              : l10n.budgetLeft(formatShort(context, s.leftMinor)),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: s.isOver ? theme.colorScheme.error : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: s.ratio.clamp(0, 1).toDouble(),
                color: _barColor(context, s),
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.budgetSpent(
                  formatPlain(context, s.spentMinor),
                  formatShort(context, s.limitMinor),
                ),
                style: caption,
              ),
              if (s.missingRates.isNotEmpty)
                Text(
                  l10n.labelMissingRates(s.missingRates.join(', ')),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------- goals

class _GoalsTab extends ConsumerWidget {
  const _GoalsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final goals = ref.watch(goalsProvider);
    final theme = Theme.of(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: () => editGoal(context, ref),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody<List<GoalStatus>>(
        value: goals,
        builder: (list) {
          if (list.isEmpty) {
            return EmptyState(icon: Icons.flag_outlined, text: l10n.goalEmpty);
          }
          final now = DateTime.now();
          // What is left to do for the goal, in one line.
          String? plan(GoalStatus g) {
            final due = g.goal.dueDate;
            final monthly = g.monthlyNeededMinor(now);
            if (g.isDone) {
              return l10n.goalReached;
            }
            if (due == null) {
              return null;
            }
            if (monthly == null) {
              return '${l10n.goalDue}: ${formatDay(context, due)}';
            }
            // Whole units, rounded up: rounding down would miss the goal.
            final whole = (monthly / 100).ceil() * 100;
            return l10n.goalMonthly(
              formatShort(context, whole, g.goal.currency),
              formatDay(context, due),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
            children: [
              for (final g in list)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(g.goal.name, style: theme.textTheme.titleMedium)),
                            IconButton(
                              tooltip: l10n.goalEdit,
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => editGoal(context, ref, goal: g.goal),
                            ),
                            IconButton(
                              tooltip: l10n.actionDelete,
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                final ok = await confirm(
                                  context,
                                  l10n.confirmDelete(g.goal.name),
                                  l10n.actionDelete,
                                  l10n.actionCancel,
                                );
                                if (!ok) {
                                  return;
                                }
                                await ref.read(planningServiceProvider).deleteGoal(g.goal.id);
                                ref.bump();
                              },
                            ),
                          ],
                        ),
                        LinearProgressIndicator(
                          value: g.ratio.toDouble(),
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l10n.goalSaved(
                            formatPlain(context, g.savedMinor, g.goal.currency),
                            formatShort(context, g.goal.targetMinor, g.goal.currency),
                          ),
                          style: theme.textTheme.titleSmall,
                        ),
                        if (plan(g) case final text?)
                          Text(
                            text,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: () => _contribute(context, ref, g, 1),
                              child: Text(l10n.goalAdd),
                            ),
                            OutlinedButton(
                              onPressed: g.savedMinor == 0 ? null : () => _contribute(context, ref, g, -1),
                              child: Text(l10n.goalWithdraw),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _contribute(BuildContext context, WidgetRef ref, GoalStatus g, int sign) async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    var wrong = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          scrollable: true,
          title: Text(sign > 0 ? l10n.goalAdd : l10n.goalWithdraw),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MoneyField(
                controller: controller,
                label: l10n.opAmount,
                suffix: currencySymbol(g.goal.currency),
              ),
              if (wrong)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.errInvalidAmount, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
            FilledButton(
              onPressed: () {
                final minor = Money.tryParse(controller.text)?.minor ?? 0;
                // Not more can be taken out than has been put aside.
                if (minor > 0 && (sign > 0 || minor <= g.savedMinor)) {
                  Navigator.pop(ctx, true);
                } else {
                  setState(() => wrong = true);
                }
              },
              child: Text(l10n.actionSave),
            ),
          ],
        ),
      ),
    );
    final amount = Money.tryParse(controller.text);
    if (ok != true || !context.mounted) {
      return;
    }
    if (amount == null || amount.minor <= 0) {
      showMessage(context, l10n.errInvalidAmount);
      return;
    }
    try {
      await ref.read(planningServiceProvider).addToGoal(
            g.goal.id,
            Money(amount.minor * sign),
          );
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }
}

// ---------------------------------------------------------------- deadlines

class _DeadlinesTab extends ConsumerWidget {
  const _DeadlinesTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final deadlines = ref.watch(deadlinesProvider);
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: () => editDeadline(context, ref),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody<List<DeadlineRow>>(
        value: deadlines,
        builder: (list) {
          if (list.isEmpty) {
            return EmptyState(icon: Icons.event_available_outlined, text: l10n.dlEmpty);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
            children: [
              for (final d in list)
                Card(clipBehavior: Clip.antiAlias, child: DeadlineTile(deadline: d)),
            ],
          );
        },
      ),
    );
  }
}

/// One open deadline with a "paid" button. Used here and on the home screen.
class DeadlineTile extends ConsumerWidget {
  const DeadlineTile({super.key, required this.deadline});

  final DeadlineRow deadline;

  /// When "paid" was last tapped, so that a double tap does not skip a month.
  static final _lastPaid = <int, DateTime>{};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final today = DateTime.now();
    final days = DateTime(deadline.dueDate.year, deadline.dueDate.month, deadline.dueDate.day)
        .difference(DateTime(today.year, today.month, today.day))
        .inDays;
    final label = days < 0
        ? l10n.dlOverdue
        : (days == 0 ? l10n.dlDueToday : (days == 1 ? l10n.dlTomorrow : null));
    final date = formatNearDay(context, deadline.dueDate);
    final when = label == null ? date : '$label, $date';
    final amount = deadline.amountMinor == null
        ? null
        : formatShort(context, deadline.amountMinor!, deadline.currency);
    final large = hasLargeText(context);
    return ListTile(
      leading: Icon(
        days < 0 ? Icons.warning_amber_rounded : Icons.event_outlined,
        color: days < 0 ? theme.colorScheme.error : null,
      ),
      title: Text(deadline.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: large && amount != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(when), Text(amount, style: theme.textTheme.titleSmall)],
            )
          : Text(when),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!large && amount != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(amount),
              ),
            ),
          IconButton(
            tooltip: l10n.dlPaid,
            icon: const Icon(Icons.check_circle_outline),
            onPressed: () async {
              final now = DateTime.now();
              final last = _lastPaid[deadline.id];
              if (last != null && now.difference(last) < const Duration(seconds: 1)) {
                return;
              }
              _lastPaid[deadline.id] = now;
              await payDeadline(context, ref, deadline);
            },
          ),
        ],
      ),
      onTap: () => editDeadline(context, ref, deadline: deadline),
    );
  }
}
