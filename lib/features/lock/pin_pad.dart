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

  Widget _key(Widget child, VoidCallback? onTap, [Key? key]) => SizedBox(
        width: 76,
        height: 64,
        child: onTap == null
            ? null
            : TextButton(key: key, onPressed: onTap, child: child),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final big = theme.textTheme.headlineSmall;
    Widget digit(String d) => _key(Text(d, style: big), () => _tap(d), ValueKey('pin$d'));
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 36, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(widget.title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < pinLength; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      i < _pin.length ? Icons.circle : Icons.circle_outlined,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ),
              ],
            ),
            SizedBox(
              height: 40,
              child: Center(
                child: Text(
                  widget.error ?? '',
                  style: TextStyle(color: theme.colorScheme.error),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            for (final row in const [
              ['1', '2', '3'],
              ['4', '5', '6'],
              ['7', '8', '9'],
            ])
              Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) digit(d)]),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _key(const Icon(Icons.fingerprint, size: 30), widget.onBiometric),
                digit('0'),
                _key(const Icon(Icons.backspace_outlined), () {
                  if (!_busy && _pin.isNotEmpty) {
                    setState(() => _pin = _pin.substring(0, _pin.length - 1));
                  }
                }),
              ],
            ),
            if (widget.footer != null) widget.footer!,
          ],
        ),
      ),
    );
  }
}
