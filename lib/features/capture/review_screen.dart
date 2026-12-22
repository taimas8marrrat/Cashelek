import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../capture/capture_controller.dart';
import '../../capture/capture_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../import/import_service.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

Future<void> openReview(BuildContext context) => Navigator.of(context, rootNavigator: true)
    .push(MaterialPageRoute<void>(builder: (_) => const ReviewScreen()));

/// Payments recorded from notifications: first those that need a category.
class ReviewScreen extends ConsumerWidget {
  const ReviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.reviewTitle)),
      body: AsyncBody<CaptureInbox>(
        value: ref.watch(captureInboxProvider),
        builder: (inbox) {
          if (inbox.toReview.isEmpty && inbox.recorded.isEmpty && inbox.unrecognised.isEmpty) {
            return EmptyState(icon: Icons.fact_check_outlined, text: l10n.reviewEmpty);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              if (inbox.links.isNotEmpty)
                _Section(l10n.reviewLinks, [
                  for (final link in inbox.links) _LinkTile(link),
                ]),
              if (inbox.toReview.isNotEmpty)
                _Section(l10n.reviewNeedsCategory, [
                  for (final op in inbox.toReview) _OperationTile(op, waiting: true),
                ]),
              if (inbox.unrecognised.isNotEmpty)
                _Section(l10n.reviewUnrecognised, hint: l10n.reviewUnrecognisedHint, [
                  for (final c in inbox.unrecognised) _UnrecognisedTile(c),
                ]),
              if (inbox.recorded.isNotEmpty)
                _Section(l10n.reviewRecorded, [
                  for (final op in inbox.recorded) _OperationTile(op, waiting: false),
                ]),
            ],
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children, {this.hint});

  final String title;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text(title, style: theme.textTheme.titleSmall),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Text(hint!, style: theme.textTheme.bodySmall),
          ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

class _OperationTile extends ConsumerWidget {
  const _OperationTile(this.op, {required this.waiting});

  final CapturedOperation op;
  final bool waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final t = op.transaction;
    final account = (ref.watch(allAccountsProvider).valueOrNull ?? const <AccountRow>[])
        .where((a) => a.id == t.accountId)
        .firstOrNull;
    final category = (ref.watch(allCategoriesProvider).valueOrNull ?? const <CategoryRow>[])
        .where((c) => c.id == t.categoryId)
        .firstOrNull;
    final isTransfer = t.transferGroupId != null;
    final isIn = t.type == TxType.income || t.type == TxType.transferIn;
    final colors = context.appColors;
    final time = TimeOfDay.fromDateTime(t.occurredAt).format(context);
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      leading: IconBadge(
        icon: isTransfer ? Icons.swap_horiz : categoryIcon(category),
        color: waiting ? colors.warning : null,
        background: waiting ? colors.warningContainer : null,
      ),
      title: Text(
        '${isIn ? '+' : '−'}${formatMoney(context, t.amountMinor, account?.currency ?? 'KZT')}',
      ),
      subtitle: Text(
        [
          if (op.maybeRepeat) l10n.reviewMaybeRepeat,
          if (t.note.isNotEmpty) t.note,
          if (!waiting || t.categoryId != null) isTransfer ? l10n.opTransfer : categoryTitle(l10n, category),
          if (account != null) account.name,
          '${formatDay(context, t.occurredAt)}, $time',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: l10n.reviewUndo,
        icon: const Icon(Icons.undo),
        onPressed: () => _undo(context, ref),
      ),
      onTap: isTransfer ? null : () => _pickCategory(context, ref),
    );
  }

  Future<void> _undo(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final service = ref.read(captureServiceProvider);
    // The tile is gone when "undo" is tapped.
    final revision = ref.read(revisionProvider.notifier);
    try {
      await service.undo(op);
      revision.state++;
      if (context.mounted) {
        showMessage(
          context,
          l10n.opDeleted,
          action: SnackBarAction(
            label: l10n.actionUndo,
            onPressed: () async {
              await service.redo(op);
              revision.state++;
            },
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }

  Future<void> _pickCategory(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final kind =
        op.transaction.type == TxType.income ? CategoryKind.income : CategoryKind.expense;
    final categories = [
      for (final c in await ref.read(categoriesProvider.future))
        if (c.kind == kind) c,
    ];
    if (!context.mounted) {
      return;
    }
    // A list of one: an empty result means the sheet was closed.
    final picked = await showModalBottomSheet<List<int?>>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.opCategory, style: Theme.of(sheet).textTheme.titleMedium),
              if (op.captured.learnable) ...[
                const SizedBox(height: 4),
                Text(
                  l10n.reviewRemember(op.transaction.note),
                  style: Theme.of(sheet).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final c in <CategoryRow?>[
                    ...categories,
                    if (waiting && op.transaction.categoryId == null) null,
                  ])
                    ChoiceChip(
                      showCheckmark: false,
                      avatar: Icon(categoryIcon(c), size: 18),
                      label: Text(categoryTitle(l10n, c)),
                      selected: (!waiting || op.transaction.categoryId != null) &&
                          c?.id == op.transaction.categoryId,
                      onSelected: (_) => Navigator.pop(sheet, [c?.id]),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) {
      return;
    }
    try {
      await ref.read(captureServiceProvider).confirm(op, picked.single);
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }
}

class _LinkTile extends ConsumerWidget {
  const _LinkTile(this.link);

  final LinkSuggestion link;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      leading: const IconBadge(icon: Icons.swap_horiz),
      title: Text(formatMoney(context, link.amountMinor, link.currency)),
      subtitle: Text(
        '${link.outAccountName} → ${link.inAccountName} · ${formatDay(context, link.date)}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: TextButton(
        onPressed: () async {
          try {
            await ref
                .read(importServiceProvider)
                .linkAsTransfer(link.outTransactionId, link.inTransactionId);
            ref.bump();
          } catch (e) {
            if (context.mounted) {
              showError(context, e);
            }
          }
        },
        child: Text(l10n.reviewLinkYes),
      ),
    );
  }
}

class _UnrecognisedTile extends ConsumerWidget {
  const _UnrecognisedTile(this.item);

  final CapturedRow item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = item.rawText ?? '';
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      title: Text(text, style: Theme.of(context).textTheme.bodyMedium),
      subtitle: Text(formatDay(context, item.postedAt)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l10n.reviewCopy,
            icon: const Icon(Icons.copy_outlined),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                showMessage(context, l10n.reviewCopied);
              }
            },
          ),
          IconButton(
            tooltip: l10n.actionDelete,
            icon: const Icon(Icons.close),
            onPressed: () async {
              await ref.read(captureServiceProvider).dismiss(item.id);
              ref.bump();
            },
          ),
        ],
      ),
    );
  }
}
