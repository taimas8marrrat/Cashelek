import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/recap.dart';
import '../../data/transfer_people.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import 'recap_card.dart';

enum _Period { month, year, custom }

typedef _Data = ({
  List<TransactionRow> transactions,
  List<AccountRow> accounts,
  Map<int, CategoryRow> categories,
  Recap Function(DateTime from, DateTime to, DateTime previousFrom, Set<String?>? banks) recap,
  int goalsCount,
  int goalsPercent,
});

final _recapDataProvider = FutureProvider.autoDispose<_Data>((ref) async {
  ref.watch(revisionProvider);
  final db = ref.watch(appDatabaseProvider);
  final planning = ref.watch(planningServiceProvider);
  final transactions = await db.select(db.transactions).get();
  final accounts = await db.select(db.accounts).get();
  final categories = await db.select(db.categories).get();
  final converter = await planning.converter();
  final people = await TransferPeople.load(db);
  final goals = await planning.listGoals();
  final percent = goals.isEmpty
      ? 0
      : (goals.fold<double>(0, (s, g) => s + g.ratio) * 100 / goals.length).round();
  return (
    transactions: transactions,
    accounts: accounts,
    categories: {for (final c in categories) c.id: c},
    recap: (DateTime from, DateTime to, DateTime previousFrom, Set<String?>? banks) => buildRecap(
          transactions: transactions,
          accounts: accounts,
          converter: converter,
          from: from,
          to: to,
          previousFrom: previousFrom,
          banks: banks,
          people: people,
        ),
    goalsCount: goals.length,
    goalsPercent: percent,
  );
});

/// "Totals": builds the picture for social networks and shares it.
class RecapScreen extends ConsumerStatefulWidget {
  const RecapScreen({super.key});

  @override
  ConsumerState<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends ConsumerState<RecapScreen> {
  final _picture = GlobalKey();
  var _period = _Period.month;
  var _month = DateTime(DateTime.now().year, DateTime.now().month);
  var _year = DateTime.now().year;
  DateTimeRange? _range;
  var _format = RecapFormat.story;
  var _showAmounts = false;
  final _excluded = <String?>{};
  var _busy = false;

  /// First day of the period, first day after it, start of the one before.
  (DateTime, DateTime, DateTime) get _bounds {
    switch (_period) {
      case _Period.month:
        return (
          _month,
          DateTime(_month.year, _month.month + 1),
          DateTime(_month.year, _month.month - 1),
        );
      case _Period.year:
        return (DateTime(_year), DateTime(_year + 1), DateTime(_year - 1));
      case _Period.custom:
        final r = _range!;
        final from = DateUtils.dateOnly(r.start);
        final to = DateTime(r.end.year, r.end.month, r.end.day + 1);
        final days = DateTime.utc(to.year, to.month, to.day)
            .difference(DateTime.utc(from.year, from.month, from.day))
            .inDays;
        return (from, to, DateTime(from.year, from.month, from.day - days));
    }
  }

  String _title(BuildContext context) {
    final locale = Localizations.localeOf(context).toString();
    String capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
    switch (_period) {
      case _Period.month:
        return capital(DateFormat('LLLL y', locale).format(_month));
      case _Period.year:
        return '$_year';
      case _Period.custom:
        final f = DateFormat('dd.MM.yy', locale);
        return '${f.format(_range!.start)} – ${f.format(_range!.end)}';
    }
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2015),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _range,
    );
    if (picked != null && mounted) {
      setState(() {
        _range = picked;
        _period = _Period.custom;
      });
    }
  }

  void _step(int direction) => setState(() {
        if (_period == _Period.month) {
          _month = DateTime(_month.year, _month.month + direction);
        } else {
          _year += direction;
        }
      });

  Future<void> _share() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    final name = 'cashelek_${_format == RecapFormat.story ? 'story' : 'post'}.png';
    try {
      final boundary = _picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      image.dispose();
      if (kIsWeb) {
        await Share.shareXFiles(
          [XFile.fromData(bytes, mimeType: 'image/png')],
          fileNameOverrides: [name],
        );
      } else {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/$name');
        await file.writeAsBytes(bytes);
        try {
          await Share.shareXFiles([XFile(file.path, mimeType: 'image/png')]);
        } finally {
          if (await file.exists()) {
            await file.delete();
          }
        }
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final data = ref.watch(_recapDataProvider);
    return Scaffold(
      appBar: AppBar(title: FitText(l10n.recapTitle)),
      body: AsyncBody<_Data>(
        value: data,
        builder: (d) {
          final allBanks = {
            for (final a in d.accounts)
              if (a.deletedAt == null) a.bankKey,
          }.toList();
          final banks = _excluded.isEmpty
              ? null
              : {for (final b in allBanks) if (!_excluded.contains(b)) b};
          final (from, to, previous) = _bounds;
          final recap = d.recap(from, to, previous, banks);
          final card = RecapCardData(
            recap: recap,
            periodTitle: _title(context),
            categoryNames: [
              for (final c in recap.topExpenses)
                categoryTitle(l10n, c.categoryId == null ? null : d.categories[c.categoryId]),
            ],
            showAmounts: _showAmounts,
            goalsCount: d.goalsCount,
            goalsPercent: d.goalsPercent,
          );
          final empty = recap.incomeMinor == 0 && recap.expenseMinor == 0;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: Text(l10n.recapMonth),
                    selected: _period == _Period.month,
                    onSelected: (_) => setState(() => _period = _Period.month),
                  ),
                  ChoiceChip(
                    label: Text(l10n.recapYear),
                    selected: _period == _Period.year,
                    onSelected: (_) => setState(() => _period = _Period.year),
                  ),
                  ChoiceChip(
                    label: Text(l10n.recapCustom),
                    selected: _period == _Period.custom,
                    onSelected: (_) => _pickRange(),
                  ),
                ],
              ),
              if (_period != _Period.custom)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: l10n.recapPrevious,
                      onPressed: () => _step(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Flexible(
                      child: Text(
                        _title(context),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.recapNext,
                      onPressed: () => _step(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              if (allBanks.length > 1) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final b in allBanks)
                      FilterChip(
                        label: Text(recapBankName(l10n, b)),
                        selected: !_excluded.contains(b),
                        onSelected: (on) => setState(() {
                          if (on) {
                            _excluded.remove(b);
                          } else if (_excluded.length < allBanks.length - 1) {
                            _excluded.add(b);
                          }
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              SegmentedButton<RecapFormat>(
                segments: [
                  for (final f in RecapFormat.values)
                    ButtonSegment(value: f, label: Text(f.label)),
                ],
                selected: {_format},
                onSelectionChanged: (s) => setState(() => _format = s.first),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.recapShowAmounts),
                value: _showAmounts,
                onChanged: (v) => setState(() => _showAmounts = v),
              ),
              if (recap.missingRates.isNotEmpty)
                Text(
                  l10n.labelMissingRates(recap.missingRates.join(', ')),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              if (empty)
                EmptyState(icon: Icons.insights_outlined, text: l10n.recapEmpty)
              else ...[
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: _format.size.width),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        // The saved picture is what is inside the boundary:
                        // square corners.
                        child: RepaintBoundary(
                          key: _picture,
                          child: RecapCard(data: card, format: _format),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                HintText(l10n.recapTransfersHint),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _share,
                  icon: const Icon(Icons.ios_share),
                  label: Text(l10n.recapShare),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
