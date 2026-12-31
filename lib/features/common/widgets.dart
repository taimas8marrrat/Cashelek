import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../core/theme/app_theme.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import 'format.dart';

/// Shows the result of a provider with loading and error states.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.builder});

  final AsyncValue<T> value;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: builder,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(AppLocalizations.of(context).errGeneric)),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
          ],
        ),
      ),
    );
  }
}

/// "<  December 2026  >" switcher bound to [selectedMonthProvider].
class MonthSwitcher extends ConsumerWidget {
  const MonthSwitcher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(selectedMonthProvider);
    void move(int delta) => ref.read(selectedMonthProvider.notifier).state =
        DateTime(month.year, month.month + delta);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => move(-1)),
        Flexible(
          child: Text(
            formatMonth(context, month),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => move(1)),
      ],
    );
  }
}

/// Text field for money input. Reads the value with [Money.tryParse].
class MoneyField extends StatefulWidget {
  const MoneyField({
    super.key,
    required this.controller,
    required this.label,
    this.suffix,
    this.allowNegative = false,
    this.onChanged,
  });

  final ValueChanged<String>? onChanged;

  final TextEditingController controller;
  final String label;
  final String? suffix;
  final bool allowNegative;

  @override
  State<MoneyField> createState() => _MoneyFieldState();
}

class _MoneyFieldState extends State<MoneyField> {
  late final _formatter = ThousandsFormatter(allowNegative: widget.allowNegative);

  @override
  void initState() {
    super.initState();
    // A value put in by the app (an amount being edited) is grouped too.
    final c = widget.controller;
    if (c.text.isNotEmpty) {
      c.value = _formatter.formatEditUpdate(TextEditingValue.empty, c.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      onChanged: widget.onChanged,
      inputFormatters: [_formatter],
      keyboardType:
          TextInputType.numberWithOptions(decimal: true, signed: widget.allowNegative),
      decoration: InputDecoration(labelText: widget.label, suffixText: widget.suffix),
    );
  }
}

/// Puts a space between thousands while typing: 1000000 becomes 1 000 000.
/// The space is a no-break one, which the amount parser ignores.
class ThousandsFormatter extends TextInputFormatter {
  ThousandsFormatter({this.allowNegative = false});

  final bool allowNegative;
  static const _gap = '\u00A0';

  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue value) {
    final text = value.text;
    final cursor = value.selection.isValid ? value.selection.extentOffset : text.length;
    var negative = false;
    final integer = StringBuffer();
    var fraction = StringBuffer();
    var hasSeparator = false;
    var separator = ',';
    // How many typed characters (not spaces) stand before the cursor.
    var before = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      var kept = false;
      if (RegExp(r'\d').hasMatch(ch)) {
        if (hasSeparator) {
          if (fraction.length < 2) {
            fraction.write(ch);
            kept = true;
          }
        } else if (integer.length < 13) {
          integer.write(ch);
          kept = true;
        }
      } else if ((ch == ',' || ch == '.') && !hasSeparator) {
        hasSeparator = true;
        separator = ch == '.' ? '.' : ',';
        kept = true;
      } else if ((ch == '-' || ch == '\u2212') && allowNegative && i == 0) {
        negative = true;
        kept = true;
      }
      if (kept && i < cursor) {
        before++;
      }
    }
    final digits = integer.toString();
    final out = StringBuffer(negative ? '-' : '');
    final offsets = <int>[out.length];
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        out.write(_gap);
      }
      out.write(digits[i]);
      offsets.add(out.length);
    }
    var tail = '';
    if (hasSeparator) {
      tail = '$separator$fraction';
    }
    out.write(tail);
    final result = out.toString();

    // Put the cursor after the same typed character as before.
    var position = result.length;
    var seen = 0;
    if (before == 0) {
      position = 0;
    } else {
      for (var i = 0; i < result.length; i++) {
        if (result[i] != _gap) {
          seen++;
        }
        if (seen == before) {
          position = i + 1;
          break;
        }
      }
    }
    return TextEditingValue(
      text: result,
      selection: TextSelection.collapsed(offset: position),
    );
  }
}

Money? readMoney(TextEditingController c) => Money.tryParse(c.text);

Future<DateTime?> pickDate(BuildContext context, DateTime initial) {
  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );
}

Future<bool> confirm(BuildContext context, String text, String yes, String no) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
      ],
    ),
  );
  return result ?? false;
}

/// One line that gets smaller instead of being cut off or broken in a word.
class FitText extends StatelessWidget {
  const FitText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(text, maxLines: 1, style: style),
      );
}

/// A short explanation: readable, but quieter than names and sums.
class HintText extends StatelessWidget {
  const HintText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
    );
  }
}

/// A button that opens the rest of a long explanation in place.
class MoreInfo extends StatefulWidget {
  const MoreInfo({super.key, required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  State<MoreInfo> createState() => _MoreInfoState();
}

class _MoreInfoState extends State<MoreInfo> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          expanded: _open,
          child: TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
            iconAlignment: IconAlignment.end,
            icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
            label: Text(widget.label),
            onPressed: () => setState(() => _open = !_open),
          ),
        ),
        if (_open) ...widget.children,
      ],
    );
  }
}

/// Rows that are only names to tap: not bold, there is nothing to single out.
class MenuTiles extends StatelessWidget {
  const MenuTiles({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTileTheme.merge(
      titleTextStyle: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurface),
      child: Column(children: children),
    );
  }
}

/// A list row with a sum. With large system text the sum goes under the name
/// instead of squeezing it.
class SumTile extends StatelessWidget {
  const SumTile({
    super.key,
    this.leading,
    required this.title,
    required this.sum,
    this.caption,
    this.sumColor,
    this.titleLines = 1,
    this.extra,
    this.onTap,
  });

  final Widget? leading;
  final String title;
  final int titleLines;
  final String? caption;
  final String sum;
  final Color? sumColor;

  /// Shown under everything else, such as a bar.
  final Widget? extra;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final large = hasLargeText(context);
    final amount = Text(
      sum,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(color: sumColor),
    );
    final below = [
      if (caption != null && caption!.isNotEmpty)
        Text(caption!, maxLines: large ? 2 : 1, overflow: TextOverflow.ellipsis),
      if (large) amount,
      if (extra != null) extra!,
    ];
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: leading,
      title: Text(title, maxLines: large ? 2 : titleLines, overflow: TextOverflow.ellipsis),
      subtitle: below.isEmpty
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: below),
      trailing: large ? null : amount,
      onTap: onTap,
    );
  }
}

/// Rounded square with an icon: the leading mark of list rows.
class IconBadge extends StatelessWidget {
  const IconBadge({super.key, required this.icon, this.color, this.background});

  final IconData icon;
  final Color? color;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: background ?? scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 22, color: color ?? scheme.onPrimaryContainer),
    );
  }
}

/// Small labelled status: icon and text, so color is not the only signal.
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// The teal card with the main figure of a screen.
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.label, required this.value, this.note});

  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.hero,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelLarge?.copyWith(color: colors.onHeroMuted)),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: theme.textTheme.headlineLarge
                  ?.copyWith(color: colors.onHero, fontWeight: FontWeight.w700),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note!, style: theme.textTheme.bodySmall?.copyWith(color: colors.onHeroMuted)),
          ],
        ],
      ),
    );
  }
}

/// Rounded progress bar.
class ProgressLine extends StatelessWidget {
  const ProgressLine({super.key, required this.value, required this.color});

  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(
        value: value.clamp(0.0, 1.0),
        minHeight: 8,
        color: color,
        backgroundColor: context.appColors.track,
      ),
    );
  }
}
