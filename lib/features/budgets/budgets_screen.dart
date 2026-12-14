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

class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.navBudgets),
          bottom: TabBar(tabs: [
            Tab(text: l10n.tabBudgets),
            Tab(text: l10n.tabGoals),
            Tab(text: l10n.tabDeadlines),
          ]),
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
                  Icon(categoryIcon(s.category)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(categoryTitle(l10n, s.category), style: theme.textTheme.titleMedium)),
                  Flexible(
                    child: Text(
                      s.isOver
                          ? l10n.budgetOver(formatMoney(context, -s.leftMinor))
                          : l10n.budgetLeft(formatMoney(context, s.leftMinor)),
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: s.isOver ? theme.colorScheme.error : null,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: s.ratio.clamp(0, 1).toDouble(),
                color: _barColor(context, s),
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.budgetSpent(
                  formatMoney(context, s.spentMinor),
                  formatMoney(context, s.limitMinor),
                ),
                style: theme.textTheme.bodySmall,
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
        onPressed: () => _create(context, ref),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody<List<GoalStatus>>(
        value: goals,
        builder: (list) {
          if (list.isEmpty) {
            return EmptyState(icon: Icons.flag_outlined, text: l10n.goalEmpty);
          }
          final now = DateTime.now();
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
                        Text(l10n.goalSaved(
                          formatMoney(context, g.savedMinor, g.goal.currency),
                          formatMoney(context, g.goal.targetMinor, g.goal.currency),
                        )),
                        if (g.isDone)
                          Text(l10n.goalReached)
                        else if (g.monthlyNeededMinor(now) != null)
                          Text(l10n.goalMonthly(
                            formatMoney(context, g.monthlyNeededMinor(now)!, g.goal.currency),
                          )),
                        if (g.goal.dueDate != null)
                          Text('${l10n.goalDue}: ${formatDay(context, g.goal.dueDate!)}'),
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

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final name = TextEditingController();
    final target = TextEditingController();
    DateTime? due;
    var wrong = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          scrollable: true,
          title: Text(l10n.goalNew),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, maxLength: 80, decoration: InputDecoration(labelText: l10n.goalName)),
              const SizedBox(height: 12),
              MoneyField(controller: target, label: l10n.goalTarget, suffix: '₸'),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.goalDue),
                subtitle: Text(due == null ? '—' : formatDay(ctx, due!)),
                onTap: () async {
                  final picked = await pickDate(ctx, due ?? DateTime.now());
                  if (picked != null) {
                    setState(() => due = picked);
                  }
                },
              ),
              if (wrong)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(name.text.trim().isEmpty ? l10n.errInvalidName : l10n.errInvalidAmount, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isNotEmpty && (Money.tryParse(target.text)?.minor ?? 0) > 0) {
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
    final goalName = name.text;
    final amount = Money.tryParse(target.text);
    if (ok != true || !context.mounted) {
      return;
    }
    try {
      await ref.read(planningServiceProvider).createGoal(
            name: goalName,
            target: amount ?? Money.zero,
            dueDate: due,
          );
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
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
        onPressed: () => _create(context, ref),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody<List<DeadlineRow>>(
        value: deadlines,
        builder: (list) {
          if (list.isEmpty) {
            return EmptyState(icon: Icons.event_available_outlined, text: l10n.dlEmpty);
          }
          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [for (final d in list) DeadlineTile(deadline: d)],
          );
        },
      ),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final title = TextEditingController();
    final amount = TextEditingController();
    DateTime due = DateTime.now().add(const Duration(days: 7));
    var repeat = false;
    var wrong = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(l10n.dlNew),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: title, maxLength: 80, decoration: InputDecoration(labelText: l10n.dlTitle)),
                const SizedBox(height: 12),
                MoneyField(controller: amount, label: l10n.dlAmount, suffix: '₸'),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.dlDue),
                  subtitle: Text(formatDay(ctx, due)),
                  onTap: () async {
                    final picked = await pickDate(ctx, due);
                    if (picked != null) {
                      setState(() => due = picked);
                    }
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.dlRepeat),
                  value: repeat,
                  onChanged: (v) => setState(() => repeat = v),
                ),
              if (wrong)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(title.text.trim().isEmpty ? l10n.errInvalidName : l10n.errInvalidAmount, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
            FilledButton(
              onPressed: () {
                if (title.text.trim().isNotEmpty &&
                    (amount.text.trim().isEmpty || (Money.tryParse(amount.text)?.minor ?? 0) > 0)) {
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
    final text = title.text;
    final money = amount.text.trim().isEmpty ? null : Money.tryParse(amount.text);
    if (ok != true || !context.mounted) {
      return;
    }
    if (amount.text.trim().isNotEmpty && (money == null || money.minor <= 0)) {
      showMessage(context, l10n.errInvalidAmount);
      return;
    }
    try {
      await ref.read(planningServiceProvider).createDeadline(
            title: text,
            dueDate: due,
            amount: money,
            repeatMonthly: repeat,
          );
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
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
        : (days == 0 ? l10n.dlDueToday : l10n.daysLeft(days));
    return ListTile(
      leading: Icon(
        days < 0 ? Icons.warning_amber_rounded : Icons.event_outlined,
        color: days < 0 ? theme.colorScheme.error : null,
      ),
      title: Text(deadline.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${formatDay(context, deadline.dueDate)} · $label'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (deadline.amountMinor != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(formatMoney(context, deadline.amountMinor!, deadline.currency)),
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
              final planning = ref.read(planningServiceProvider);
              // The tile may be gone when "undo" is tapped.
              final revision = ref.read(revisionProvider.notifier);
              await planning.completeDeadline(deadline.id);
              revision.state++;
              if (context.mounted) {
                showMessage(
                  context,
                  l10n.dlMarkedPaid,
                  action: SnackBarAction(
                    label: l10n.actionUndo,
                    onPressed: () async {
                      await planning.reopenDeadline(deadline);
                      revision.state++;
                    },
                  ),
                );
              }
            },
          ),
        ],
      ),
      onTap: () => _remove(context, ref),
      onLongPress: () => _remove(context, ref),
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
        final ok = await confirm(
          context,
          l10n.confirmDelete(deadline.title),
          l10n.actionDelete,
          l10n.actionCancel,
        );
        if (!ok) {
          return;
        }
        await ref.read(planningServiceProvider).deleteDeadline(deadline.id);
        ref.bump();
  }
}
