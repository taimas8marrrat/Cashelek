import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

/// An amount as the user would type it.
String amountText(int minor) => '${minor ~/ 100}'
    '${minor % 100 == 0 ? '' : ',${(minor % 100).toString().padLeft(2, '0')}'}';

Widget _wrong(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    );

/// Creates a goal, or changes [goal]. [name] and [targetMinor] prefill a new
/// one. True when it was saved.
Future<bool> editGoal(
  BuildContext context,
  WidgetRef ref, {
  GoalRow? goal,
  String name = '',
  int? targetMinor,
}) async {
  final l10n = AppLocalizations.of(context);
  final title = TextEditingController(text: goal?.name ?? name);
  final amount = goal?.targetMinor ?? targetMinor;
  final target = TextEditingController(text: amount == null ? '' : amountText(amount));
  var due = goal?.dueDate;
  var wrong = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        scrollable: true,
        title: Text(goal == null ? l10n.goalNew : l10n.goalEdit),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              maxLength: 80,
              decoration: InputDecoration(labelText: l10n.goalName),
            ),
            const SizedBox(height: 12),
            MoneyField(
              controller: target,
              label: l10n.goalTarget,
              suffix: currencySymbol(goal?.currency ?? 'KZT'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.goalDue),
              subtitle: Text(due == null ? l10n.goalNoDue : formatDay(ctx, due!)),
              trailing: due == null
                  ? null
                  : IconButton(
                      tooltip: l10n.goalNoDue,
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => due = null),
                    ),
              onTap: () async {
                final picked = await pickDate(ctx, due ?? DateTime.now());
                if (picked != null) {
                  setState(() => due = picked);
                }
              },
            ),
            if (wrong)
              _wrong(ctx, title.text.trim().isEmpty ? l10n.errInvalidName : l10n.errInvalidAmount),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
          FilledButton(
            onPressed: () {
              if (title.text.trim().isNotEmpty && (Money.tryParse(target.text)?.minor ?? 0) > 0) {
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
  if (ok != true || !context.mounted) {
    return false;
  }
  final planning = ref.read(planningServiceProvider);
  final money = Money.tryParse(target.text) ?? Money.zero;
  try {
    if (goal == null) {
      await planning.createGoal(name: title.text, target: money, dueDate: due);
    } else {
      await planning.updateGoal(goal.id, name: title.text, target: money, dueDate: due);
    }
    ref.bump();
    return true;
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
    return false;
  }
}

/// Creates a planned payment, or changes or deletes [deadline].
Future<void> editDeadline(BuildContext context, WidgetRef ref, {DeadlineRow? deadline}) async {
  final l10n = AppLocalizations.of(context);
  final title = TextEditingController(text: deadline?.title);
  final minor = deadline?.amountMinor;
  final amount = TextEditingController(text: minor == null ? '' : amountText(minor));
  var due = deadline?.dueDate ?? DateTime.now().add(const Duration(days: 7));
  var repeat = deadline?.repeatMonthly ?? false;
  var wrong = false;
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        scrollable: true,
        title: Text(deadline == null ? l10n.dlNew : l10n.dlEdit),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              maxLength: 80,
              decoration: InputDecoration(labelText: l10n.dlTitle),
            ),
            const SizedBox(height: 12),
            MoneyField(
              controller: amount,
              label: l10n.dlAmount,
              suffix: currencySymbol(deadline?.currency ?? 'KZT'),
            ),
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
              _wrong(ctx, title.text.trim().isEmpty ? l10n.errInvalidName : l10n.errInvalidAmount),
          ],
        ),
        actions: [
          if (deadline != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: Text(l10n.actionDelete),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.actionCancel)),
          FilledButton(
            onPressed: () {
              if (title.text.trim().isNotEmpty &&
                  (amount.text.trim().isEmpty || (Money.tryParse(amount.text)?.minor ?? 0) > 0)) {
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
  if (action == null || !context.mounted) {
    return;
  }
  final planning = ref.read(planningServiceProvider);
  final money = amount.text.trim().isEmpty ? null : Money.tryParse(amount.text);
  try {
    if (action == 'delete') {
      if (!await confirm(
        context,
        l10n.confirmDelete(deadline!.title),
        l10n.actionDelete,
        l10n.actionCancel,
      )) {
        return;
      }
      await planning.deleteDeadline(deadline.id);
    } else if (deadline == null) {
      await planning.createDeadline(
        title: title.text,
        dueDate: due,
        amount: money,
        repeatMonthly: repeat,
      );
    } else {
      await planning.updateDeadline(
        deadline.id,
        title: title.text,
        dueDate: due,
        amount: money,
        repeatMonthly: repeat,
      );
    }
    ref.bump();
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

/// Marks [deadline] as paid. With an amount it asks where the money came
/// from: a paid bill without an expense would look like free money.
Future<void> payDeadline(
  BuildContext context,
  WidgetRef ref,
  DeadlineRow deadline, {
  TransactionRow? paidBy,
}) async {
  final l10n = AppLocalizations.of(context);
  final planning = ref.read(planningServiceProvider);
  final ledger = ref.read(ledgerServiceProvider);
  // The caller may be gone when "undo" is tapped.
  final revision = ref.read(revisionProvider.notifier);
  final amount = deadline.amountMinor;
  var transactionId = paidBy?.id;
  int? recorded;
  try {
    if (paidBy == null && amount != null) {
      final accounts = [
        for (final a in await ledger.listAccounts())
          if (!a.isArchived && a.currency == deadline.currency) a,
      ];
      final due = deadline.dueDate;
      final same = [
        for (final t in await ledger.listTransactions(
          from: DateTime(due.year, due.month, due.day - 7),
          to: DateTime(due.year, due.month, due.day + 8),
        ))
          if (t.type == TxType.expense &&
              !t.isAdjustment &&
              t.deadlineId == null &&
              t.amountMinor == amount &&
              accounts.any((a) => a.id == t.accountId))
            t,
      ];
      if (accounts.isNotEmpty) {
        if (!context.mounted) {
          return;
        }
        final choice = await showModalBottomSheet<Object>(
          context: context,
          isScrollControlled: true,
          builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(l10n.payHow, style: Theme.of(sheet).textTheme.titleMedium),
                  ),
                  for (final t in same.take(3))
                    ListTile(
                      leading: const Icon(Icons.link),
                      title: Text(l10n.payLink(
                        formatMoney(sheet, t.amountMinor, deadline.currency),
                        formatDay(sheet, t.occurredAt),
                      )),
                      onTap: () => Navigator.pop(sheet, t),
                    ),
                  for (final a in accounts)
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: Text(l10n.payRecord(a.name)),
                      onTap: () => Navigator.pop(sheet, a),
                    ),
                  ListTile(
                    leading: const Icon(Icons.check),
                    title: Text(l10n.payElsewhere),
                    onTap: () => Navigator.pop(sheet, true),
                  ),
                ],
              ),
            ),
          ),
        );
        if (choice == null) {
          return;
        }
        if (choice is TransactionRow) {
          transactionId = choice.id;
        } else if (choice is AccountRow) {
          transactionId = recorded = await ledger.addTransaction(
            accountId: choice.id,
            type: TxType.expense,
            amount: Money(amount),
            occurredAt: DateTime.now(),
            note: deadline.title,
          );
        }
      }
    }
    await planning.completeDeadline(deadline.id, transactionId: transactionId);
    revision.state++;
  } catch (e) {
    revision.state++;
    if (context.mounted) {
      showError(context, e);
    }
    return;
  }
  if (context.mounted) {
    showMessage(
      context,
      l10n.dlMarkedPaid,
      action: SnackBarAction(
        label: l10n.actionUndo,
        onPressed: () async {
          await planning.reopenDeadline(deadline, transactionId: transactionId);
          if (recorded != null) {
            await ledger.deleteTransaction(recorded);
          }
          revision.state++;
        },
      ),
    );
  }
}
