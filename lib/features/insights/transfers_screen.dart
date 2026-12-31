import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/transfer_people.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import 'insight_state.dart';

String meaningText(AppLocalizations l10n, TransferMeaning? m) => switch (m) {
      TransferMeaning.help => l10n.trHelp,
      TransferMeaning.shared => l10n.trShared,
      TransferMeaning.purchase => l10n.trPurchase,
      TransferMeaning.lent => l10n.trLentChoice,
      TransferMeaning.own => l10n.trOwn,
      TransferMeaning.other => l10n.trOther,
      null => l10n.trNoMeaning,
    };

/// How many transfers went to people, to whom and what they were. It only
/// describes: helping someone is not a leak to be closed.
class TransfersScreen extends ConsumerWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.trTitle)),
      body: Column(
        children: [
          const MonthSwitcher(),
          Expanded(
            child: AsyncBody<({TransferStats stats, TransferPeople people})>(
              value: ref.watch(transferStatsProvider(ref.watch(selectedMonthProvider))),
              builder: (data) {
                final s = data.stats;
                if (s.count == 0 && s.people.isEmpty) {
                  return EmptyState(icon: Icons.send_outlined, text: l10n.trEmpty);
                }
                final frequent = s.mostFrequent;
                final top = s.people.isEmpty ? 1 : s.people.first.totalMinor;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  children: [
                    Text(
                      l10n.trSummary(l10n.trCount(s.count), formatWhole(context, s.totalMinor)),
                      style: theme.textTheme.titleLarge,
                    ),
                    // The list below starts with the largest sum: one line less when it
                    // is the same person.
                    if (frequent != null && frequent.key != s.people.firstOrNull?.key)
                      HintText(l10n.trFrequent(frequent.label, l10n.trCount(frequent.count))),
                    if (s.lentMinor > 0) HintText(l10n.trLent(formatWhole(context, s.lentMinor))),
                    if (s.missingRates.isNotEmpty)
                      Text(l10n.labelMissingRates(s.missingRates.join(', '))),
                    const SizedBox(height: 12),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final p in s.people)
                            SumTile(
                              title: p.label,
                              caption: '${l10n.trCount(p.count)} · '
                                  '${meaningText(l10n, data.people.meaningOf(p.operations.first))}',
                              sum: formatWhole(context, p.totalMinor),
                              extra: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: ExcludeSemantics(
                                  child: ProgressLine(
                                    value: p.totalMinor / top,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                              onTap: () => askMeaning(context, ref, p),
                            ),
                          if (s.unknownCount > 0)
                            SumTile(
                              title: l10n.trUnknown,
                              caption: l10n.trCount(s.unknownCount),
                              sum: formatWhole(context, s.unknownMinor),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: HintText(l10n.trOwnHint),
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
}

/// One question about one person; the answer can be changed any time.
Future<void> askMeaning(BuildContext context, WidgetRef ref, PersonTransfers person) async {
  final l10n = AppLocalizations.of(context);
  final total = formatWhole(context, person.totalMinor);
  // A list of one: null inside means "do not ask".
  final picked = await showModalBottomSheet<List<TransferMeaning?>>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(person.label, style: Theme.of(sheet).textTheme.titleLarge),
            HintText(l10n.trSummary(l10n.trCount(person.count), total)),
            const SizedBox(height: 12),
            Text(l10n.trWhat, style: Theme.of(sheet).textTheme.titleMedium),
            for (final m in TransferMeaning.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(meaningText(l10n, m)),
                onTap: () => Navigator.pop(sheet, [m]),
              ),
            TextButton(
              onPressed: () => Navigator.pop(sheet, [null]),
              child: Text(l10n.trSkip),
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) {
    return;
  }
  final meaning = picked.single;
  final revision = ref.read(revisionProvider.notifier);
  final importer = ref.read(importServiceProvider);
  try {
    await ref.read(transferPeopleServiceProvider).answer(person.key, meaning, person.operations);
    if (meaning == TransferMeaning.own) {
      final ids = {for (final t in person.operations) t.id};
      final pairs = [
        for (final s in await importer.suggestLinks())
          if (s.unique && ids.contains(s.outTransactionId)) s,
      ];
      if (pairs.isNotEmpty &&
          context.mounted &&
          await confirm(
            context,
            l10n.trLinkAsk(pairs.length),
            l10n.answerYes,
            l10n.answerNo,
          )) {
        for (final s in pairs) {
          await importer.linkAsTransfer(s.outTransactionId, s.inTransactionId);
        }
      }
    }
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
  revision.state++;
}
