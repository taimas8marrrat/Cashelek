import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    final categories = ref.watch(categoriesProvider).valueOrNull ?? const [];
    final categoryOf = {for (final c in categories) c.id: c};
    return Scaffold(
      appBar: AppBar(title: Text(l10n.reportsTitle)),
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
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            Text(formatMoney(context, total), style: theme.textTheme.titleMedium),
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
                    Text(categoryTitle(l10n, r.categoryId == null ? null : categoryOf[r.categoryId])),
                    Text(formatMoney(context, r.totalMinor)),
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
      appBar: AppBar(title: Text(l10n.auditTitle)),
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
              final details = _short(r.detailsJson);
              return ListTile(
                dense: true,
                title: Text('${r.entityType} #${r.entityRef} · ${r.action}'),
                subtitle: details.isEmpty ? null : Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Text(
                  '${r.createdAt.day.toString().padLeft(2, '0')}.${r.createdAt.month.toString().padLeft(2, '0')} '
                  '${r.createdAt.hour.toString().padLeft(2, '0')}:${r.createdAt.minute.toString().padLeft(2, '0')}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              );
            },
          );
        },
      ),
    );
  }

  String _short(String json) {
    try {
      final data = jsonDecode(json);
      if (data is Map && data.isNotEmpty) {
        return data.entries.map((e) => '${e.key}: ${e.value}').join(', ');
      }
    } on FormatException {
      return '';
    }
    return '';
  }
}
