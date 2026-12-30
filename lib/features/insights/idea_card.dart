import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/outlook.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/transfer_people.dart';
import '../../l10n/gen/app_localizations.dart';
import '../budgets/plan_dialogs.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import 'insight_state.dart';
import 'transfers_screen.dart';

/// A question about transfers or one idea. The person's name stays off the
/// home screen: others may see it.
class PromptCard extends StatelessWidget {
  const PromptCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String text;
  final List<({String label, VoidCallback run})> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBadge(icon: icon),
                  const SizedBox(width: 12),
                  Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
                ],
              ),
              const SizedBox(height: 10),
              Text(text, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  for (final (i, a) in actions.indexed)
                    i == 0
                        ? FilledButton.tonal(onPressed: a.run, child: Text(a.label))
                        : TextButton(onPressed: a.run, child: Text(a.label)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TransferQuestionCard extends ConsumerWidget {
  const TransferQuestionCard(this.person, {super.key});

  final PersonTransfers person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return PromptCard(
      icon: Icons.send_outlined,
      title: l10n.trTitle,
      text: l10n.trAskHome(formatWhole(context, person.totalMinor), l10n.trCount(person.count)),
      actions: [
        (label: l10n.trAnswer, run: () => askMeaning(context, ref, person)),
        (
          label: l10n.trSkip,
          run: () async {
            await ref
                .read(transferPeopleServiceProvider)
                .answer(person.key, null, person.operations);
            ref.bump();
          },
        ),
      ],
    );
  }
}

class IdeaCard extends ConsumerWidget {
  const IdeaCard(this.idea, {super.key});

  final Idea idea;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final amount = formatWhole(context, roundedDown(idea.amountMinor).minor);
    final answers = ref.read(insightAnswersProvider.notifier);
    void done() => answers.answerIdea(idea.key);
    final category = (ref.watch(allCategoriesProvider).valueOrNull ?? const <CategoryRow>[])
        .where((c) => c.id == idea.categoryId)
        .firstOrNull;
    return PromptCard(
      icon: Icons.lightbulb_outline,
      title: l10n.ideaTitle,
      text: switch (idea.kind) {
        IdeaKind.categoryAboveUsual => [
            l10n.ideaCategory(categoryTitle(l10n, category), amount),
            if (idea.goalDays != null) l10n.ideaDays(idea.goalDays!),
          ].join(' '),
        IdeaKind.fees => l10n.ideaFees(amount),
        IdeaKind.cushion => l10n.ideaCushion(amount),
      },
      actions: switch (idea.kind) {
        IdeaKind.categoryAboveUsual => [
            (
              label: l10n.ideaSetLimit,
              run: () async {
                if (await _setLimit(context, ref, category)) {
                  done();
                }
              },
            ),
            (label: l10n.ideaPlanned, run: done),
          ],
        IdeaKind.fees => [(label: l10n.ideaGotIt, run: done)],
        IdeaKind.cushion => [
            (
              label: l10n.ideaCreateGoal,
              run: () async {
                if (await editGoal(
                  context,
                  ref,
                  name: l10n.ideaCushionName,
                  targetMinor: idea.amountMinor,
                )) {
                  done();
                }
              },
            ),
            (label: l10n.ideaNotNow, run: done),
          ],
      },
    );
  }

  Future<bool> _setLimit(BuildContext context, WidgetRef ref, CategoryRow? category) async {
    if (category == null) {
      return false;
    }
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final minor = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('${l10n.budgetNew}: ${categoryTitle(l10n, category)}'),
        content: MoneyField(controller: controller, label: l10n.budgetLimit, suffix: '₸'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.actionCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, readMoney(controller)?.minor ?? 0),
            child: Text(l10n.actionSave),
          ),
        ],
      ),
    );
    if (minor == null) {
      return false;
    }
    try {
      await ref.read(planningServiceProvider).setBudget(category.id, Money(minor));
      ref.bump();
      return true;
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
      return false;
    }
  }
}
