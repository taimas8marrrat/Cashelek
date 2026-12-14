import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/brand/brand_mark.dart';
import '../../core/theme/app_theme.dart';
import '../../data/recap.dart';
import '../../l10n/gen/app_localizations.dart';

/// The two picture shapes; the card is drawn at these sizes and saved three
/// times larger (1080 x 1920 and 1080 x 1350).
enum RecapFormat {
  story(Size(360, 640), '9:16'),
  post(Size(360, 450), '4:5');

  const RecapFormat(this.size, this.label);

  final Size size;
  final String label;
}

/// Everything the picture shows, already turned into words.
class RecapCardData {
  const RecapCardData({
    required this.recap,
    required this.periodTitle,
    required this.categoryNames,
    required this.showAmounts,
    this.goalsCount = 0,
    this.goalsPercent = 0,
  });

  final Recap recap;
  final String periodTitle;

  /// Names for [Recap.topExpenses], in the same order.
  final List<String> categoryNames;
  final bool showAmounts;
  final int goalsCount;
  final int goalsPercent;
}

const _mint = Color(0xFF7FE3C9);
const _amber = BrandMark.accent;
const _coral = Color(0xFFFF9F8F);
const _muted = Color(0xFFB9DAD4);
const _palette = [_mint, _amber, Color(0xFF9CC7FF), Color(0xFF5B8F88)];

String recapBankName(AppLocalizations l10n, String? key) => switch (key) {
      'kaspi' => 'Kaspi',
      'halyk' => 'Halyk',
      'freedom' => 'Freedom',
      null => l10n.recapNoBank,
      _ => key,
    };

class RecapCard extends StatelessWidget {
  const RecapCard({super.key, required this.data, required this.format});

  final RecapCardData data;
  final RecapFormat format;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final story = format == RecapFormat.story;
    final r = data.recap;
    final percent = r.savedPercent;
    final negative = (percent ?? 0) < 0;
    final accent = negative ? _coral : _mint;

    // The picture looks the same whatever the phone's text size is.
    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: format.size,
        child: DefaultTextStyle(
          style: const TextStyle(
            fontFamily: AppTheme.fontFamily,
            color: Colors.white,
            fontSize: 12,
            height: 1.2,
            decoration: TextDecoration.none,
          ),
          child: ClipRect(
            child: CustomPaint(
              painter: _Background(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, story ? 26 : 16, 20, story ? 18 : 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(l10n),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: _ring(l10n, percent, accent, story ? 168 : 124)),
                          if (data.showAmounts) _amounts(l10n, r),
                          _categories(l10n, r),
                          if (r.incomeByBank.isNotEmpty) _banks(l10n, r),
                          if (story) _trend(context, l10n, r),
                          if (story && data.goalsCount > 0) _goals(l10n),
                        ],
                      ),
                    ),
                    Text(
                      l10n.recapFooter,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: const TextStyle(fontSize: 8.5, color: _muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(AppLocalizations l10n) => Row(
        children: [
          const BrandMark(size: 30),
          const SizedBox(width: 8),
          const Text('Cashelek', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: _glass(14),
                  child: Text(
                    data.periodTitle,
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          ),
        ],
      );

  Widget _ring(AppLocalizations l10n, int? percent, Color accent, double size) {
    final shown = percent == null ? '—' : '${percent.abs()}%';
    final previous = data.recap.previousSavedPercent;
    final delta = percent == null || previous == null ? null : percent - previous;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _Ring((percent ?? 0).abs().clamp(0, 100) / 100, accent),
        child: Padding(
          padding: EdgeInsets.all(size * 0.17),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: size * 0.27,
                child: FittedBox(
                  child: Text(shown, style: TextStyle(fontWeight: FontWeight.w700, color: accent)),
                ),
              ),
              Text(
                (percent ?? 0) < 0 ? l10n.recapOverspent : l10n.recapSavedShare,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(fontSize: size * 0.063, fontWeight: FontWeight.w600),
              ),
              if (delta != null && delta != 0) ...[
                SizedBox(height: size * 0.025),
                FittedBox(
                  child: Text(
                    l10n.recapDelta('${delta > 0 ? '+' : '−'}${delta.abs()}'),
                    style: TextStyle(fontSize: size * 0.055, color: delta > 0 ? _mint : _coral),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _amounts(AppLocalizations l10n, Recap r) {
    Widget tile(String title, int minor, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            decoration: _glass(12),
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(title, style: const TextStyle(fontSize: 9.5, color: _muted)),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    // Whole tenge: the cents would only make it harder to read.
                    '${minor < 0 ? '−' : ''}${NumberFormat.decimalPattern('ru').format((minor.abs() / 100).round())} ₸',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
                  ),
                ),
              ],
            ),
          ),
        );
    return Row(
      children: [
        tile(l10n.recapIncome, r.incomeMinor, _mint),
        const SizedBox(width: 6),
        tile(l10n.recapExpense, r.expenseMinor, _amber),
        const SizedBox(width: 6),
        tile(l10n.recapSaved, r.savedMinor, r.savedMinor < 0 ? _coral : Colors.white),
      ],
    );
  }

  Widget _panel(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
        decoration: _glass(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10.5, color: _muted, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 5),
            ...children,
          ],
        ),
      );

  Widget _categories(AppLocalizations l10n, Recap r) {
    final total = r.expenseMinor;
    int share(int v) => total == 0 ? 0 : (v * 100 / total).round();
    final rows = [
      for (var i = 0; i < r.topExpenses.length; i++)
        (name: data.categoryNames[i], value: r.topExpenses[i].totalMinor),
    ];
    return _panel(l10n.recapCategories, [
      if (rows.isEmpty) Text(l10n.recapNoExpenses),
      for (var i = 0; i < rows.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              SizedBox(
                width: 108,
                child: Text(rows[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 8),
              Expanded(child: _bar(share(rows[i].value) / 100, _palette[i])),
              SizedBox(
                width: 38,
                child: Text(
                  '${share(rows[i].value)}%',
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
    ]);
  }

  Widget _banks(AppLocalizations l10n, Recap r) {
    // Four parts at most; the smaller banks go into "other".
    final list = r.incomeByBank.length <= 4 ? r.incomeByBank : r.incomeByBank.sublist(0, 3);
    final parts = [
      for (final b in list) (name: recapBankName(l10n, b.bank), value: b.totalMinor),
      if (r.incomeByBank.length > 4)
        (
          name: l10n.recapOther,
          value: r.incomeByBank.skip(3).fold<int>(0, (s, b) => s + b.totalMinor),
        ),
    ];
    final total = parts.fold<int>(0, (s, p) => s + p.value);
    return _panel(l10n.recapBanks, [
      ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: SizedBox(
          height: 10,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < parts.length; i++)
                Expanded(
                  flex: math.max(1, (parts[i].value * 1000 / total).round()),
                  child: ColoredBox(color: _palette[i]),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 6),
      Wrap(
        spacing: 10,
        runSpacing: 3,
        children: [
          for (var i = 0; i < parts.length; i++)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: _palette[i], shape: BoxShape.circle),
                ),
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 90),
                  child: Text(parts[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                Text(
                  ' ${(parts[i].value * 100 / total).round()}%',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
        ],
      ),
    ]);
  }

  Widget _trend(BuildContext context, AppLocalizations l10n, Recap r) {
    final locale = Localizations.localeOf(context).toString();
    // The tallest month fills the chart, so that the difference is visible.
    final top = r.months.fold<int>(
        1, (v, m) => math.max(v, (m.savedPercent ?? 0).abs().clamp(0, 100)));
    return _panel(l10n.recapTrend, [
      SizedBox(
        height: 62,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final m in r.months)
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      m.savedPercent == null ? '' : '${m.savedPercent!.clamp(-999, 100)}%',
                      maxLines: 1,
                      style: const TextStyle(fontSize: 9),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      width: 20,
                      height: 3 + 34 * (m.savedPercent ?? 0).abs().clamp(0, 100) / top,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: (m.savedPercent ?? 0) < 0
                              ? const [_coral, Color(0xFF9B4A3F)]
                              : const [_mint, Color(0xFF2C8A76)],
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      DateFormat.MMM(locale).format(m.month),
                      maxLines: 1,
                      style: const TextStyle(fontSize: 9, color: _muted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _goals(AppLocalizations l10n) => _panel(l10n.recapGoals(data.goalsCount), [
        Row(
          children: [
            Expanded(child: _bar(data.goalsPercent / 100, _amber)),
            const SizedBox(width: 8),
            Text('${data.goalsPercent}%', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ]);

  static Widget _bar(double value, Color color) => Container(
        height: 7,
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
        ),
        child: FractionallySizedBox(
          widthFactor: value.clamp(0.02, 1),
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
          ),
        ),
      );

  static BoxDecoration _glass(double radius) => BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.16),
            Colors.white.withValues(alpha: 0.06),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      );
}

/// Deep teal with soft light and a few coins floating at different depths.
class _Background extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(
      all,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF146B62), Color(0xFF0B3F3C), Color(0xFF061F22)],
        ).createShader(all),
    );
    void glow(Offset at, double radius, Color color) {
      canvas.drawCircle(
        at,
        radius,
        Paint()
          ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: at, radius: radius)),
      );
    }

    glow(Offset(size.width * 0.95, size.height * 0.08), 190, const Color(0x6637D6B4));
    glow(Offset(0, size.height * 0.62), 210, const Color(0x40F2B84B));
    glow(Offset(size.width, size.height), 200, const Color(0x5524B39A));

    void coin(Offset at, double radius, Color light, Color dark, double blur) {
      final rect = Rect.fromCircle(center: at, radius: radius);
      final soft = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;
      canvas.drawCircle(
        at + Offset(radius * 0.25, radius * 0.45),
        radius,
        Paint()
          ..color = const Color(0x55000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.35),
      );
      canvas.drawCircle(
        at,
        radius,
        Paint()
          ..maskFilter = soft
          ..shader = RadialGradient(
            center: const Alignment(-0.45, -0.5),
            radius: 1.1,
            colors: [light, dark],
          ).createShader(rect),
      );
      canvas.drawCircle(
        at,
        radius * 0.68,
        Paint()
          ..maskFilter = soft
          ..style = PaintingStyle.stroke
          ..strokeWidth = radius * 0.09
          ..color = Colors.white.withValues(alpha: 0.35),
      );
    }

    const gold = Color(0xFFFFE0A0);
    const bronze = Color(0xFFB8761F);
    coin(Offset(size.width - 8, size.height * 0.19), 30, gold, bronze, 0);
    coin(Offset(10, size.height * 0.29), 17, gold, bronze, 1.5);
    coin(Offset(size.width - 2, size.height * 0.74), 14, const Color(0xFFA8F0DC),
        const Color(0xFF1B6F60), 2);
    coin(Offset(4, size.height * 0.9), 36, const Color(0xFF8FE8D0), const Color(0xFF0E4C45), 3);
  }

  @override
  bool shouldRepaint(_Background old) => false;
}

class _Ring extends CustomPainter {
  const _Ring(this.value, this.color);

  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final width = size.width * 0.095;
    final radius = size.width / 2 - width / 2;
    final rect = Rect.fromCircle(center: centre, radius: radius);
    canvas.drawCircle(
      centre + Offset(0, size.width * 0.05),
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = const Color(0x55000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.drawCircle(centre, radius - width / 2, Paint()..color = const Color(0x2FFFFFFF));
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = const Color(0x33FFFFFF),
    );
    if (value <= 0) {
      return;
    }
    final sweep = 2 * math.pi * value;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width
        ..color = color,
    );
    // A thin highlight makes the arc look raised.
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: radius + width * 0.22),
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width * 0.16
        ..color = Colors.white.withValues(alpha: 0.5),
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value || old.color != color;
}
