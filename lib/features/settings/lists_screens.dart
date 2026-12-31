import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/currency.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String label,
}) async {
  final l10n = AppLocalizations.of(context);
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: 60,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.actionCancel)),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: Text(l10n.actionSave),
        ),
      ],
    ),
  );
  return result;
}

Future<void> _remove(
  BuildContext context,
  WidgetRef ref,
  String name,
  Future<void> Function() delete,
) async {
  final l10n = AppLocalizations.of(context);
  final ok = await confirm(context, l10n.confirmDelete(name), l10n.actionDelete, l10n.actionCancel);
  if (!ok) {
    return;
  }
  try {
    await delete();
    ref.bump();
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final categories = ref.watch(categoriesProvider);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.catTitle)),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _add(context, ref),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody<List<CategoryRow>>(
        value: categories,
        builder: (list) => ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            for (final kind in CategoryKind.values) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  kind == CategoryKind.expense ? l10n.catExpenses : l10n.catIncomes,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              MenuTiles(children: [
                for (final c in list.where((c) => c.kind == kind))
                  ListTile(
                    leading: Icon(categoryIcon(c)),
                    title: Text(categoryTitle(l10n, c)),
                    trailing: c.nameKey != null
                        ? null
                        : IconButton(
                            tooltip: l10n.actionDelete,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _remove(
                              context,
                              ref,
                              categoryTitle(l10n, c),
                              () => ref.read(ledgerServiceProvider).deleteCategory(c.id),
                            ),
                          ),
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    var kind = CategoryKind.expense;
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          scrollable: true,
          title: Text(l10n.catNew),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<CategoryKind>(
                segments: [
                  ButtonSegment(value: CategoryKind.expense, label: Text(l10n.catExpenses)),
                  ButtonSegment(value: CategoryKind.income, label: Text(l10n.catIncomes)),
                ],
                selected: {kind},
                onSelectionChanged: (s) => setState(() => kind = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(labelText: l10n.catName),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.actionSave)),
          ],
        ),
      ),
    );
    final name = controller.text;
    if (ok != true || !context.mounted) {
      return;
    }
    try {
      await ref.read(ledgerServiceProvider).createCategory(name: name, kind: kind);
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }
}

class PeopleScreen extends ConsumerWidget {
  const PeopleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final people = ref.watch(peopleProvider);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.settingsPeople)),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final name = await _askText(context, title: l10n.personNew, label: l10n.personName);
          if (name == null || !context.mounted) {
            return;
          }
          try {
            await ref.read(ledgerServiceProvider).createPerson(name: name);
            ref.bump();
          } catch (e) {
            if (context.mounted) {
              showError(context, e);
            }
          }
        },
        child: const Icon(Icons.person_add_alt),
      ),
      body: AsyncBody<List<PersonRow>>(
        value: people,
        builder: (list) => ListView(
          children: [
            for (final p in list)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(p.name),
                trailing: IconButton(
                  tooltip: l10n.actionDelete,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _remove(
                    context,
                    ref,
                    p.name,
                    () => ref.read(ledgerServiceProvider).deletePerson(p.id),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class RatesScreen extends ConsumerWidget {
  const RatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final rates = ref.watch(ratesProvider);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.ratesTitle)),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(context, ref, null),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(padding: const EdgeInsets.all(16), child: HintText(l10n.ratesHint)),
          Expanded(
            child: AsyncBody<List<RateRow>>(
              value: rates,
              builder: (list) {
                if (list.isEmpty) {
                  return EmptyState(icon: Icons.currency_exchange, text: l10n.ratesEmpty);
                }
                return ListView(
                  children: [
                    for (final r in list)
                      ListTile(
                        title: Text(r.currency),
                        trailing: Text('${formatRateMicro(r.rateMicro)} ₸'),
                        onTap: () => _edit(context, ref, r),
                        onLongPress: () => _remove(
                          context,
                          ref,
                          r.currency,
                          () => ref.read(planningServiceProvider).deleteRate(r.currency),
                        ),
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

  Future<void> _edit(BuildContext context, WidgetRef ref, RateRow? current) async {
    final l10n = AppLocalizations.of(context);
    final code = TextEditingController(text: current?.currency ?? '');
    final value = TextEditingController(
      text: current == null ? '' : formatRateMicro(current.rateMicro),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.ratesTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: code,
              enabled: current == null,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: l10n.rateCurrency),
            ),
            const SizedBox(height: 12),
            MoneyField(controller: value, label: l10n.rateValue, suffix: '₸'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.actionCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.actionSave)),
        ],
      ),
    );
    final currency = code.text;
    final micro = parseRateMicro(value.text);
    if (ok != true || !context.mounted) {
      return;
    }
    try {
      await ref.read(planningServiceProvider).setRate(currency, micro ?? 0);
      ref.bump();
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }
}
