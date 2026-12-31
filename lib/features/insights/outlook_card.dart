import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/outlook.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/transfer_people.dart';
import '../../l10n/gen/app_localizations.dart';
import '../accounts/accounts_screen.dart';
import '../budgets/plan_dialogs.dart';
import '../common/format.dart';
import '../import/import_screen.dart';
import '../settings/lists_screens.dart';
import 'insight_state.dart';
import 'why_screen.dart';

/// "payments and the goal “Laptop”"; null when nothing is planned.
String? planText(AppLocalizations l10n, Outlook o) {
  final bills = o.billsMinor > 0 ? l10n.outPlanBills : null;
  final goal = switch (o.goalsCount) {
    0 => null,
    1 => l10n.outPlanGoal(o.goal!.name),
    _ => l10n.outPlanGoals,
  };
  return bills != null && goal != null ? l10n.outPlanBoth(bills, goal) : bills ?? goal;
}

/// The conclusion and the line under it.
({String title, String? hint}) outlookText(BuildContext context, Outlook o) {
  final l10n = AppLocalizations.of(context);
  final plan = planText(l10n, o);
  final until = formatNearDay(context, o.lastDay);
  final counted = plan == null ? l10n.outUntilPlain(until) : l10n.outUntil(until);
  final short = formatWhole(context, roundedUp(o.shortMinor).minor);
  final noFuture = l10n.outNoFuture(formatDay(context, o.billsTo));
  return switch (o.state) {
    OutlookState.noAccounts => (title: l10n.outNoAccounts, hint: l10n.outNoAccountsHint),
    OutlookState.unknown => (title: l10n.outUnknown, hint: gapText(context, o.gap!)),
    OutlookState.nothingPlanned => (
        title: l10n.outNothing(formatWhole(context, roundedDown(o.balanceMinor).minor)),
        hint: l10n.outNothingHint,
      ),
    OutlookState.billsShort => (title: l10n.outBillsShort(short), hint: noFuture),
    OutlookState.usesSavings => (title: l10n.outUsesSavings(short), hint: noFuture),
    OutlookState.goalShort => (
        title: l10n.outGoalShort(short),
        hint: '${l10n.outGoalShortHint} ${l10n.whyNoFuture}',
      ),
    OutlookState.paceShort => (title: l10n.outPaceShort(short), hint: counted),
    OutlookState.tight => (
        title: l10n.outTight(formatWhole(context, roundedDown(o.perDayMinor).minor)),
        hint: counted,
      ),
    OutlookState.fine => (
        title: plan == null ? l10n.outFineNoPlan : l10n.outFine(plan),
        hint: l10n.outUntilPlain(until),
      ),
    OutlookState.free => (
        title: l10n.outFree(formatWhole(context, roundedDown(o.freeMinor).minor)),
        hint: counted,
      ),
  };
}

String gapText(BuildContext context, OutlookGap g) {
  final l10n = AppLocalizations.of(context);
  return switch (g.kind) {
    GapKind.stale => l10n.gapStale(formatDay(context, g.date!)),
    GapKind.billAmount => l10n.gapBillAmount(g.deadline!.title),
    GapKind.rate => l10n.gapRate(g.currency!),
    GapKind.oldBill => l10n.gapOldBill(g.deadline!.title, formatDay(context, g.deadline!.dueDate)),
    GapKind.maybePaid => l10n.gapMaybePaid(
        formatWhole(context, g.transaction!.amountMinor),
        formatDay(context, g.transaction!.occurredAt),
        g.deadline!.title,
      ),
    GapKind.negativeBalance => l10n.gapNegative(g.account!.name),
    GapKind.goalPlace => l10n.gapGoalPlace(g.goal!.name),
  };
}

void _open(BuildContext context, Widget screen) =>
    Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute<void>(builder: (_) => screen));

/// The first thing on the home screen: one conclusion, one picture. The
/// numbers behind it are one tap away.
class OutlookCard extends ConsumerWidget {
  const OutlookCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = context.appColors;
    final value = ref.watch(insightsProvider);
    final o = value.valueOrNull?.outlook;
    final light = theme.textTheme.bodyMedium?.copyWith(color: colors.onHeroMuted);

    Widget content;
    if (o == null) {
      // Never a zero while the numbers are not known.
      content = value.hasError
          ? Text(l10n.errGeneric, style: light)
          : SizedBox(
              height: 72,
              child: Center(child: CircularProgressIndicator(color: colors.onHero)),
            );
    } else {
      final text = outlookText(context, o);
      final actions = _actions(context, ref, o);
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: o.state == OutlookState.free
                ? _FreeTitle(o)
                : Text(
                    text.title,
                    style: theme.textTheme.titleLarge
                        ?.copyWith(color: colors.onHero, fontSize: 22, fontWeight: FontWeight.w700, height: 1.3),
                  ),
          ),
          if (text.hint != null) ...[
            const SizedBox(height: 6),
            Text(text.hint!, style: light),
          ],
          if (o.state != OutlookState.unknown &&
              o.state != OutlookState.noAccounts &&
              o.freeMinor > 0 &&
              o.billsMinor + o.goalPartMinor > 0) ...[
            const SizedBox(height: 16),
            _Parts(o),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final a in actions)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.onHero,
                    foregroundColor: colors.hero,
                  ),
                  onPressed: a.run,
                  child: Text(a.label),
                ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: colors.onHero,
                  padding: actions.isEmpty ? EdgeInsets.zero : null,
                ),
                onPressed: () => _open(context, const WhyScreen()),
                child: Text(l10n.outWhy),
              ),
            ],
          ),
        ],
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      decoration: BoxDecoration(color: colors.hero, borderRadius: BorderRadius.circular(24)),
      child: content,
    );
  }

  List<({String label, VoidCallback run})> _actions(
    BuildContext context,
    WidgetRef ref,
    Outlook o,
  ) {
    final l10n = AppLocalizations.of(context);
    final answers = ref.read(insightAnswersProvider.notifier);
    if (o.state == OutlookState.nothingPlanned) {
      return [(label: l10n.outAddPlans, run: () => editDeadline(context, ref))];
    }
    if (o.state == OutlookState.goalShort && o.goal != null) {
      return [(label: l10n.goalEdit, run: () => editGoal(context, ref, goal: o.goal))];
    }
    final g = o.gap;
    if (o.state != OutlookState.unknown || g == null) {
      return const [];
    }
    Future<void> place(bool inside) async {
      await ref.read(planningServiceProvider).setGoalInAccounts(g.goal!.id, inside);
      ref.bump();
    }

    return switch (g.kind) {
      GapKind.stale => [
          (label: l10n.homeImport, run: () => _open(context, const ImportScreen())),
        ],
      GapKind.billAmount => [
          (label: l10n.gapEnter, run: () => editDeadline(context, ref, deadline: g.deadline)),
        ],
      GapKind.rate => [
          (label: l10n.gapEnter, run: () => _open(context, const RatesScreen())),
        ],
      GapKind.oldBill => [
          (label: l10n.dlPaid, run: () => payDeadline(context, ref, g.deadline!)),
          (label: l10n.actionEdit, run: () => editDeadline(context, ref, deadline: g.deadline)),
        ],
      GapKind.maybePaid => [
          (
            label: l10n.answerYes,
            run: () => payDeadline(context, ref, g.deadline!, paidBy: g.transaction),
          ),
          (
            label: l10n.answerNo,
            run: () => answers.notPayment(g.deadline!.id, g.transaction!.id),
          ),
        ],
      GapKind.negativeBalance => [
          (
            label: l10n.gapOpenAccount,
            run: () => _open(context, AccountDetailScreen(accountId: g.account!.id)),
          ),
        ],
      GapKind.goalPlace => [
          (label: l10n.answerYes, run: () => place(true)),
          (label: l10n.answerApart, run: () => place(false)),
        ],
    };
  }
}

/// The sum first and large, then what it is for.
class _FreeTitle extends StatelessWidget {
  const _FreeTitle(this.o);

  final Outlook o;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final color = context.appColors.onHero;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Stays on one line in every language and text size.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            l10n.outAbout(formatWhole(context, roundedDown(o.freeMinor).minor)),
            style: text.headlineLarge
                ?.copyWith(color: color, fontWeight: FontWeight.w700, height: 1.2),
          ),
        ),
        const SizedBox(height: 2),
        Text(l10n.outFreeRest, style: text.titleMedium?.copyWith(color: color)),
      ],
    );
  }
}

/// Payments, goals and what is free, as parts of one line. Every part has
/// its name and amount in words, so the color is only a help.
class _Parts extends StatelessWidget {
  const _Parts(this.o);

  final Outlook o;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.appColors;
    final parts = [
      (name: l10n.partBills, value: o.billsMinor, color: const Color(0xFF7FB3AC)),
      (name: l10n.partGoals, value: o.goalPartMinor, color: const Color(0xFFF2B84B)),
      // Named in the title already when the title is about free money.
      (
        name: o.state == OutlookState.free ? null : l10n.partFree,
        value: o.freeMinor,
        color: colors.onHero,
      ),
    ].where((p) => p.value > 0).toList();
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onHero);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: SizedBox(
            height: 14,
            child: Row(
              children: [
                for (final (i, p) in parts.indexed) ...[
                  if (i > 0) const SizedBox(width: 3),
                  Expanded(
                    // A small part stays visible.
                    flex: (p.value * 1000 ~/ o.balanceMinor).clamp(30, 1000),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.color,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final p in parts.where((p) => p.name != null))
              Text.rich(
                TextSpan(children: [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(color: p.color, shape: BoxShape.circle),
                    ),
                  ),
                  TextSpan(text: '${p.name} ${formatWhole(context, p.value)}'),
                ]),
                style: style,
              ),
          ],
        ),
      ],
    );
  }
}
