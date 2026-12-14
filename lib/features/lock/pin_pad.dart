import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/security/app_lock.dart';

/// Title, dots and a number keypad. Calls [onComplete] with four digits and
/// then clears itself.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.onComplete,
    this.error,
    this.onBiometric,
    this.footer,
  });

  final String title;
  final Future<void> Function(String pin) onComplete;
  final String? error;
  final VoidCallback? onBiometric;
  final Widget? footer;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  bool _busy = false;

  Future<void> _tap(String digit) async {
    if (_busy || _pin.length >= pinLength) {
      return;
    }
    setState(() => _pin += digit);
    if (_pin.length < pinLength) {
      return;
    }
    _busy = true;
    await widget.onComplete(_pin);
    if (mounted) {
      setState(() => _pin = '');
    }
    _busy = false;
  }

  static const _gapX = 26.0;
  static const _gapY = 16.0;

  void _erase() {
    if (!_busy && _pin.isNotEmpty) {
      setState(() => _pin = _pin.substring(0, _pin.length - 1));
    }
  }

  /// A round key. Without [onTap] it is an empty cell of the same size.
  Widget _key(double size, Widget child, VoidCallback? onTap,
      {Key? key, Color? color, double elevation = 0}) {
    if (onTap == null) {
      return SizedBox.square(dimension: size);
    }
    return TextButton(
      key: key,
      onPressed: onTap,
      style: TextButton.styleFrom(
        fixedSize: Size.square(size),
        minimumSize: Size.square(size),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
        backgroundColor: color,
        elevation: elevation,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: child,
    );
  }

  Widget _row(List<Widget> keys) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [keys[0], const SizedBox(width: _gapX), keys[1], const SizedBox(width: _gapX), keys[2]],
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        // As large as the screen allows: the header and the footer take about
        // 320 points, the four rows of keys get the rest.
        final size = min(
          (box.maxHeight - 320 - 3 * _gapY) / 4,
          (box.maxWidth - 32 - 2 * _gapX) / 3,
        ).clamp(60.0, 88.0);
        final style = theme.textTheme.headlineLarge?.copyWith(
          fontSize: size * 0.39,
          fontWeight: FontWeight.w500,
          color: scheme.onSurface,
        );
        Widget digit(String d) => _key(
              size,
              Text(d, style: style),
              () => _tap(d),
              key: ValueKey('pin$d'),
              color: scheme.surfaceContainerLow,
              elevation: 1,
            );
        // Scrolls only when a small screen cannot hold everything.
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  children: [
                    const Spacer(),
                    Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Icon(Icons.lock_outline, size: 40, color: scheme.primary),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      widget.title,
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < pinLength; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 11),
                            child: Icon(
                              i < _pin.length ? Icons.circle : Icons.circle_outlined,
                              size: 20,
                              color: scheme.primary,
                            ),
                          ),
                      ],
                    ),
                    SizedBox(
                      height: 44,
                      child: Center(
                        child: Text(
                          widget.error ?? '',
                          style: TextStyle(color: scheme.error),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    const Spacer(),
                    for (final row in const [
                      ['1', '2', '3'],
                      ['4', '5', '6'],
                      ['7', '8', '9'],
                    ]) ...[
                      _row([for (final d in row) digit(d)]),
                      const SizedBox(height: _gapY),
                    ],
                    _row([
                      _key(
                        size,
                        Icon(Icons.fingerprint, size: size * 0.48),
                        widget.onBiometric,
                        color: scheme.primaryContainer,
                      ),
                      digit('0'),
                      _key(size, Icon(Icons.backspace_outlined, size: size * 0.36), _erase),
                    ]),
                    const SizedBox(height: 12),
                    // The same height without a footer, so the keys do not move.
                    SizedBox(height: 48, child: widget.footer),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
