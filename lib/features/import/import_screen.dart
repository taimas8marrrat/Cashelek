import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../import/import_rules.dart';
import '../../import/import_service.dart';
import '../../import/statement_detector.dart';
import '../../import/statement_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

class ImportScreen extends ConsumerStatefulWidget {
  const ImportScreen({super.key, this.accountId});

  final int? accountId;

  @override
  ConsumerState<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends ConsumerState<ImportScreen> {
  int? _accountId;
  ImportPreview? _preview;
  ImportResult? _result;
  List<LinkSuggestion> _links = const [];
  bool _busy = false;
  String? _error;
  bool _setOpening = true;
  bool _canSetOpening = false;
  String? _accountWarning;
  DateTime? _openingAnchor;
  DateTime? _correctedAt;

  @override
  void initState() {
    super.initState();
    _accountId = widget.accountId;
  }

  Future<void> _pick() async {
    final l10n = AppLocalizations.of(context);
    final accountId = _accountId;
    if (accountId == null) {
      return;
    }
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
      // Bytes work both on the phone and in the browser.
      withData: true,
    );
    final bytes = picked?.files.single.bytes;
    if (bytes == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
      _result = null;
    });
    try {
      final lines = await ref.read(pdfTextExtractorProvider).extractLines(bytes);
      if (lines.every((l) => l.trim().isEmpty)) {
        throw const StatementParseException('empty');
      }
      final bank = detectBank(lines);
      if (bank == null) {
        setState(() => _error = l10n.importErrorBank);
        return;
      }
      final statement = parseStatement(lines, bank: bank);
      final service = ref.read(importServiceProvider);
      final preview = await service.preview(statement, accountId);
      final account = (ref.read(accountsProvider).valueOrNull ?? const [])
          .where((a) => a.account.id == accountId)
          .firstOrNull
          ?.account;
      final canSetOpening = await service.canSetOpening(accountId, statement);
      final anchor = await service.openingAnchor(accountId);
      final correction = await service.lastCorrection(accountId);
      setState(() {
        _openingAnchor = anchor;
        _correctedAt = correction?.occurredAt;
        _preview = preview;
        _canSetOpening = canSetOpening;
        _setOpening = canSetOpening;
        _accountWarning = account != null &&
                StatementBank.values.any((b) => b.name == account.bankKey) &&
                account.bankKey != bank.name
            ? l10n.importWrongBank(account.name)
            : null;
      });
    } on StatementParseException {
      setState(() => _error = l10n.importErrorRead);
    } catch (e) {
      setState(() => _error = l10n.importErrorRead);
    } finally {
      // The picker keeps a copy of the statement in the app cache.
      try {
        await FilePicker.platform.clearTemporaryFiles();
      } catch (_) {}
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _update(ImportDraftRow row) {
    final p = _preview!;
    setState(() {
      _preview = p.withRows([
        for (final r in p.rows) r.index == row.index ? row : r,
      ]);
    });
  }

  Future<void> _commit() async {
    final l10n = AppLocalizations.of(context);
    final preview = _preview;
    if (preview == null || _busy) {
      return;
    }
    if (!preview.statement.reconciled) {
      final ok = await confirm(
        context,
        l10n.importMismatchConfirm,
        l10n.actionContinue,
        l10n.actionCancel,
      );
      if (!ok) {
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final service = ref.read(importServiceProvider);
      final result = await service.commit(preview, setOpening: _setOpening);
      ref.bump();
      final links = await service.suggestLinks(batchId: result.batchId);
      setState(() {
        _result = result;
        _links = links;
        _preview = null;
      });
      if (mounted) {
        showMessage(context, l10n.importDone(result.imported));
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _undoEarlier(ImportBatchRow batch) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(context, l10n.importUndoConfirm, l10n.importUndo, l10n.actionCancel);
    if (!ok) {
      return;
    }
    try {
      await ref.read(importServiceProvider).undoBatch(batch.id);
      ref.bump();
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  Future<void> _undo() async {
    final l10n = AppLocalizations.of(context);
    final result = _result;
    if (result == null) {
      return;
    }
    if (_busy) {
      return;
    }
    _busy = true;
    try {
      await ref.read(importServiceProvider).undoBatch(result.batchId);
      ref.bump();
      setState(() {
        _result = null;
        _links = const [];
      });
      if (mounted) {
        showMessage(context, l10n.importUndone);
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _link(LinkSuggestion s) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref
          .read(importServiceProvider)
          .linkAsTransfer(s.outTransactionId, s.inTransactionId);
      ref.bump();
      setState(() => _links = _links.where((x) => x != s).toList());
      if (mounted) {
        showMessage(context, l10n.importLinked);
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
    final categories = ref.watch(categoriesProvider).valueOrNull ?? const [];
    final preview = _preview;
    if (_accountId == null && accounts.length == 1) {
      _accountId = accounts.first.account.id;
    }

    return Scaffold(
      appBar: AppBar(title: FitText(l10n.importTitle)),
      bottomNavigationBar: preview == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  onPressed: !_busy && preview.rows.any((r) => r.include && r.status == ImportRowStatus.fresh)
                      ? _commit
                      : null,
                  child: Text(l10n.importCommit(
                    preview.rows.where((r) => r.include && r.status == ImportRowStatus.fresh).length,
                  )),
                ),
              ),
            ),
      body: accounts.isEmpty
          ? EmptyState(icon: Icons.account_balance_wallet_outlined, text: l10n.importNoAccount)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _Steps(current: _result != null ? 2 : (preview != null ? 1 : 0)),
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  style: Theme.of(context).textTheme.bodyLarge,
                  isExpanded: true,
                  value: accounts.any((a) => a.account.id == _accountId) ? _accountId : null,
                  decoration: InputDecoration(labelText: l10n.importIntoAccount),
                  items: [
                    for (final a in accounts)
                      DropdownMenuItem(
                        value: a.account.id,
                        child: Text('${a.account.name} · ${a.account.currency}'),
                      ),
                  ],
                  onChanged: preview != null ? null : (v) => setState(() => _accountId = v),
                ),
                const SizedBox(height: 12),
                if (preview == null)
                  FilledButton.icon(
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: Text(l10n.importPick),
                    onPressed: _accountId == null || _busy ? null : _pick,
                  ),
                // Helps to choose a file; later it is only in the way.
                if (preview == null && _result == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: HintText(l10n.importBanks),
                  ),
                if (_busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Column(
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 8),
                        Text(l10n.importReading),
                      ],
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                if (preview != null) ..._previewBody(context, preview, categories),
                if (_result != null) ..._resultBody(context, accounts),
                if (preview == null && _result == null) ..._history(context, accounts),
              ],
            ),
    );
  }

  List<Widget> _previewBody(
    BuildContext context,
    ImportPreview preview,
    List<CategoryRow> categories,
  ) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = preview.statement;
    final currency = preview.rows.isEmpty ? 'KZT' : preview.rows.first.row.currency;
    // The bank does not say whose the other card is.
    final betweenCards = [
      for (final r in preview.rows)
        if (r.status == ImportRowStatus.fresh && r.include && r.hint == TransferHint.ownAccount) r,
    ];
    return [
      const SizedBox(height: 16),
      Text(l10n.importFound(preview.rows.length), style: theme.textTheme.titleMedium),
      if (preview.duplicateCount > 0) Text(l10n.importDuplicates(preview.duplicateCount)),
      if (preview.rows.any((r) => r.matchesManual))
        Text(l10n.importManualMatches(preview.rows.where((r) => r.matchesManual).length)),
      if (_accountWarning != null)
        Text(_accountWarning!, style: TextStyle(color: theme.colorScheme.error)),
      if (_openingAnchor != null &&
          preview.rows.any((r) =>
              r.status == ImportRowStatus.fresh && r.row.date.isBefore(_openingAnchor!)))
        Text(l10n.importOpeningAdjust),
      if (_correctedAt != null &&
          preview.rows.any((r) =>
              r.status == ImportRowStatus.fresh && !r.row.date.isAfter(_correctedAt!)))
        Text(l10n.importAfterCorrection(formatDay(context, _correctedAt!))),
      if (betweenCards.length > 1)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(l10n.importAllOwn(betweenCards.length)),
          subtitle: Text(l10n.importAllOwnHint),
          value: betweenCards.every((r) => r.ownMoney),
          onChanged: (v) => setState(() {
            _preview = preview.withRows([
              for (final r in preview.rows)
                betweenCards.contains(r) ? r.copyWith(ownMoney: v ?? false) : r,
            ]);
          }),
        ),
      if (_canSetOpening)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(l10n.importSetOpening(
            formatShort(context, preview.statement.openingMinor!, currency),
          )),
          value: _setOpening,
          onChanged: (v) => setState(() => _setOpening = v ?? false),
        ),
      if (preview.needsCategoryCount > 0) Text(l10n.importNeedCategory(preview.needsCategoryCount)),
      const SizedBox(height: 8),
      if (s.checks.isNotEmpty)
      Card(
        color: s.reconciled
            ? context.appColors.incomeContainer
            : context.appColors.warningContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              if (s.reconciled)
                Row(children: [
                  Icon(Icons.check_circle_outline, color: context.appColors.income),
                  const SizedBox(width: 12),
                  Expanded(child: Text(l10n.importReconciled)),
                ])
              else
                for (final c in s.failedChecks)
                  Row(children: [
                    Icon(Icons.warning_amber_rounded, color: context.appColors.warning),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(l10n.importMismatch(
                        _checkName(l10n, c.label),
                        formatShort(context, c.differenceMinor, _checkCurrency(s, currency)),
                      )),
                    ),
                  ]),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      for (final r in preview.rows) _rowTile(context, r, categories),
    ];
  }

  static String _checkName(AppLocalizations l10n, String label) => switch (label) {
        'balance' => l10n.checkBalance,
        'income' => l10n.homeIncome,
        'expense' => l10n.homeExpense,
        'Покупка' || 'Покупки' => l10n.checkPurchases,
        'Перевод' || 'Переводы' => l10n.checkTransfers,
        'Пополнение' || 'Пополнения' => l10n.checkTopUps,
        'Снятие' || 'Снятия' => l10n.checkWithdrawals,
        _ => label,
      };

  /// Freedom totals are always in tenge, whatever the first row is.
  String _checkCurrency(ParsedStatement s, String fallback) {
    if (s.bank == StatementBank.freedom) {
      return 'KZT';
    }
    final accounts = ref.read(accountsProvider).valueOrNull ?? const [];
    return accounts.where((a) => a.account.id == _accountId).firstOrNull?.account.currency ??
        fallback;
  }

  Widget _rowTile(BuildContext context, ImportDraftRow r, List<CategoryRow> categories) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isFresh = r.status == ImportRowStatus.fresh;
    final kind = r.row.isIncome ? CategoryKind.income : CategoryKind.expense;
    final options = categories.where((c) => c.kind == kind).toList();
    final category = categories.where((c) => c.id == r.categoryId).firstOrNull;
    final colors = context.appColors;
    final badge = switch (r.status) {
      ImportRowStatus.duplicate => StatusBadge(
          icon: Icons.copy_outlined,
          label: l10n.importDuplicate,
          color: theme.colorScheme.onSurfaceVariant,
          background: theme.colorScheme.surfaceContainerHighest,
        ),
      ImportRowStatus.otherCurrency => StatusBadge(
          icon: Icons.currency_exchange,
          label: l10n.importOtherCurrency,
          color: colors.warning,
          background: colors.warningContainer,
        ),
      ImportRowStatus.fresh when r.matchesManual => StatusBadge(
          icon: Icons.copy_outlined,
          label: l10n.importAlreadyEntered,
          color: colors.warning,
          background: colors.warningContainer,
        ),
      ImportRowStatus.fresh => r.needsCategory
          ? StatusBadge(
              icon: Icons.error_outline,
              label: l10n.importCategoryMissing,
              color: colors.warning,
              background: colors.warningContainer,
            )
          : StatusBadge(
              icon: Icons.add_circle_outline,
              label: l10n.importStatusNew,
              color: colors.income,
              background: colors.incomeContainer,
            ),
    };
    final large = hasLargeText(context);
    final sum = Text(
      formatShort(context, r.row.amountMinor, r.row.currency),
      style: theme.textTheme.titleSmall?.copyWith(
        color: r.row.isIncome ? context.appColors.income : null,
      ),
    );
    return Opacity(
      opacity: r.include ? 1 : 0.5,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (isFresh)
                    Checkbox(
                      value: r.include,
                      onChanged: (v) => _update(r.copyWith(include: v ?? false)),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        if (large) sum,
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            HintText(formatDay(context, r.row.date)),
                            badge,
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (!large) ...[const SizedBox(width: 8), sum],
                ],
              ),
              if (isFresh && r.include && r.hint != TransferHint.none)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(l10n.opOwnMoney),
                  subtitle: Text(l10n.opOwnMoneyHint),
                  value: r.ownMoney,
                  onChanged: (v) => _update(r.copyWith(ownMoney: v ?? false)),
                ),
              if (isFresh && r.include && !r.ownMoney) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<int?>(
                  style: Theme.of(context).textTheme.bodyLarge,
                  isExpanded: true,
                  value: options.any((c) => c.id == r.categoryId) ? r.categoryId : null,
                  isDense: true,
                  decoration: InputDecoration(
                    labelText: r.confidence == Confidence.suggested && category != null
                        ? '${l10n.opCategory} · ${l10n.importSuggested}'
                        : l10n.opCategory,
                  ),
                  items: [
                    DropdownMenuItem<int?>(value: null, child: Text(l10n.labelNone)),
                    for (final c in options)
                      DropdownMenuItem<int?>(value: c.id, child: Text(categoryTitle(l10n, c))),
                  ],
                  onChanged: (v) => _update(
                    v == null ? r.copyWith(clearCategory: true) : r.copyWith(categoryId: v),
                  ),
                ),
                if (r.categoryId != null &&
                    (!r.ruleId.startsWith('user:') || r.categoryId != r.ruleCategoryId))
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(l10n.importLearn, style: theme.textTheme.bodyMedium),
                    value: r.learnRule,
                    onChanged: (v) => _update(r.copyWith(learnRule: v ?? false)),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _history(BuildContext context, List<AccountWithBalance> accounts) {
    final l10n = AppLocalizations.of(context);
    final batches = (ref.watch(importBatchesProvider).valueOrNull ?? const [])
        .where((b) => b.undoneAt == null)
        .toList();
    if (batches.isEmpty) {
      return const [];
    }
    final nameOf = {for (final a in accounts) a.account.id: a.account.name};
    return [
      const SizedBox(height: 24),
      Text(l10n.importHistory, style: Theme.of(context).textTheme.titleMedium),
      for (final b in batches)
        Card(
          child: ListTile(
            title: Text('${nameOf[b.accountId] ?? '—'} · ${l10n.importDone(b.rowCount)}'),
            subtitle: Text(formatDay(context, b.importedAt)),
            trailing: IconButton(
              tooltip: l10n.importUndo,
              icon: const Icon(Icons.undo),
              onPressed: () => _undoEarlier(b),
            ),
          ),
        ),
      TextButton.icon(
        icon: const Icon(Icons.swap_horiz),
        label: Text(l10n.importFindLinks),
        onPressed: () async {
          final links = await ref.read(importServiceProvider).suggestLinks();
          if (!mounted) {
            return;
          }
          if (links.isEmpty) {
            showMessage(this.context, l10n.importNoLinks);
          }
          setState(() => _links = links);
        },
      ),
      ..._linkCards(context),
    ];
  }

  List<Widget> _linkCards(BuildContext context) => [
        for (final s in _links)
          Card(
            child: ListTile(
              title: Text('${s.outAccountName} → ${s.inAccountName}'),
              subtitle: Text(
                '${formatDay(context, s.date)} · ${formatShort(context, s.amountMinor, s.currency)}',
              ),
              trailing: TextButton(
                onPressed: () => _link(s),
                child: Text(AppLocalizations.of(context).importLinkAction),
              ),
            ),
          ),
      ];

  List<Widget> _resultBody(BuildContext context, List<AccountWithBalance> accounts) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final result = _result!;
    return [
      const SizedBox(height: 24),
      Row(children: [
        Icon(Icons.check_circle, color: context.appColors.income),
        const SizedBox(width: 8),
        Expanded(child: Text(l10n.importDone(result.imported), style: theme.textTheme.titleMedium)),
      ]),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: _undo, child: Text(l10n.importUndo)),
      if (_links.isNotEmpty) ...[
        const SizedBox(height: 24),
        Text(l10n.importLinksTitle, style: theme.textTheme.titleMedium),
        ..._linkCards(context),
      ],
    ];
  }
}

/// File, review, result: where the user is in the import.
class _Steps extends StatelessWidget {
  const _Steps({required this.current});

  final int current;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final labels = [l10n.importStepFile, l10n.importStepReview, l10n.importStepResult];
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: i <= current ? theme.colorScheme.primary : context.appColors.track,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 6),
                FitText(
                  '${i + 1}. ${labels[i]}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: i == current ? FontWeight.w700 : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
