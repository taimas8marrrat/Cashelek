import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/queries.dart';
import '../../data/report_service.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final summary = ref.watch(monthSummaryProvider);
    final categories = ref.watch(allCategoriesProvider).valueOrNull ?? const [];
    final categoryOf = {for (final c in categories) c.id: c};
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.reportsTitle)),
      body: Column(
        children: [
          const MonthSwitcher(),
          Expanded(
            child: AsyncBody<MonthSummary>(
              value: summary,
              builder: (s) {
                if (s.expenseByCategory.isEmpty && s.incomeByCategory.isEmpty) {
                  return EmptyState(icon: Icons.bar_chart_outlined, text: l10n.reportsEmpty);
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (s.missingRates.isNotEmpty)
                      Text(
                        l10n.labelMissingRates(s.missingRates.join(', ')),
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    _Section(
                      title: l10n.reportsByCategory,
                      total: s.expenseMinor,
                      rows: s.expenseByCategory,
                      categoryOf: categoryOf,
                    ),
                    const SizedBox(height: 16),
                    _Section(
                      title: l10n.reportsIncomeByCategory,
                      total: s.incomeMinor,
                      rows: s.incomeByCategory,
                      categoryOf: categoryOf,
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

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.total,
    required this.rows,
    required this.categoryOf,
  });

  final String title;
  final int total;
  final List<CategoryTotal> rows;
  final Map<int, CategoryRow> categoryOf;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasLargeText(context)) ...[
          Text(title, style: theme.textTheme.titleMedium),
          Text(formatShort(context, total), style: theme.textTheme.titleMedium),
        ] else
          Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
              const SizedBox(width: 8),
              Text(formatShort(context, total), style: theme.textTheme.titleMedium),
            ],
          ),
        const SizedBox(height: 8),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(categoryTitle(l10n, r.categoryId == null ? null : categoryOf[r.categoryId])),
                    ),
                    const SizedBox(width: 8),
                    Text(formatShort(context, r.totalMinor), style: theme.textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: total == 0 ? 0 : (r.totalMinor / total).clamp(0, 1).toDouble(),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class AuditScreen extends ConsumerWidget {
  const AuditScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final audit = ref.watch(auditProvider);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.auditTitle)),
      body: AsyncBody<List<AuditRow>>(
        value: audit,
        builder: (rows) {
          if (rows.isEmpty) {
            return EmptyState(icon: Icons.history, text: l10n.auditEmpty);
          }
          return ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final r = rows[i];
              final entity = switch (r.entityType) {
                'account' => l10n.auditAccount,
                'transaction' => l10n.auditOperation,
                'transfer' => l10n.opTransfer,
                'category' => l10n.opCategory,
                'person' => l10n.personName,
                'import' => l10n.importTitle,
                'budget' => l10n.tabBudgets,
                'goal' => l10n.tabGoals,
                'deadline' => l10n.tabDeadlines,
                'rule' => l10n.auditRule,
                'counterparty' => l10n.trTitle,
                'rate' => l10n.ratesTitle,
                'backup' => l10n.auditBackup,
                _ => r.entityType,
              };
              final action = switch (r.action) {
                'create' => l10n.auditCreated,
                'update' => l10n.auditChanged,
                'delete' => l10n.auditDeleted,
                'restore' => l10n.auditRestored,
                'reconcile' => l10n.accReconcile,
                'link' => l10n.importLinkAction,
                'unlink' => l10n.opUnlink,
                'done' => l10n.dlPaid,
                'capture' => l10n.auditCaptured,
                'contribute' => l10n.auditChanged,
                _ => r.action,
              };
              final details = _short(context, r.detailsJson);
              String two(int v) => v.toString().padLeft(2, '0');
              final t = r.createdAt;
              return ListTile(
                title: Text('$entity · $action'),
                subtitle: details.isEmpty ? null : Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Text(
                  '${two(t.day)}.${two(t.month)}.${t.year}\n${two(t.hour)}:${two(t.minute)}',
                  textAlign: TextAlign.end,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// Name and amount of a change, without internal field names.
  String _short(BuildContext context, String json) {
    try {
      final data = jsonDecode(json);
      if (data is! Map) {
        return '';
      }
      final amount = data['amountMinor'] ?? data['targetMinor'] ?? data['fromMinor'];
      final money = amount is Map ? amount['to'] : amount;
      final text = data['name'] ?? data['title'] ?? data['note'] ?? data['matchKey'];
      return [
        if (text is String && text.isNotEmpty) text,
        if (money is int) Money(money).format(locale: Localizations.localeOf(context).toString(), symbol: '').trim().replaceFirst(RegExp(r'[.,]00$'), ''),
      ].join(' · ');
    } on FormatException {
      return '';
    }
  }
}
