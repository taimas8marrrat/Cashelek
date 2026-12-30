import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/app_lock.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import 'pin_pad.dart';
import '../insights/insight_state.dart';

/// Covers the app with the PIN screen on start and after it has been in the
/// background for a while.
class LockGate extends ConsumerStatefulWidget {
  const LockGate({super.key, required this.child});

  final Widget child;

  /// Short trips to the file picker or a share sheet do not lock.
  static const grace = Duration(seconds: 60);

  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate> with WidgetsBindingObserver {
  bool _locked = false;
  bool _forgot = false;
  bool _canBiometric = false;
  String? _error;
  DateTime? _leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locked = ref.read(appLockProvider).hasPin;
    if (_locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _offerBiometric());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      _leftAt = null;
      if (!_locked &&
          left != null &&
          // A negative difference means the clock was set back.
          (DateTime.now().difference(left) > LockGate.grace ||
              DateTime.now().isBefore(left)) &&
          ref.read(appLockProvider).hasPin) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() {
          _locked = true;
          _forgot = false;
          _error = null;
        });
        _offerBiometric();
      }
    }
  }

  Future<void> _offerBiometric() async {
    if (!mounted || !ref.read(appLockProvider).biometricEnabled) {
      return;
    }
    final available = await ref.read(biometricProvider).isAvailable();
    if (!mounted) {
      return;
    }
    setState(() => _canBiometric = available);
    if (available) {
      await _biometric();
    }
  }

  Future<void> _biometric() async {
    final reason = AppLocalizations.of(context).lockReason;
    final ok = await ref.read(biometricProvider).authenticate(reason);
    if (ok && mounted) {
      setState(() => _locked = false);
    }
  }

  Future<void> _enter(String pin) async {
    final l10n = AppLocalizations.of(context);
    final lock = ref.read(appLockProvider);
    final ok = await lock.verify(pin);
    if (!mounted) {
      return;
    }
    setState(() {
      if (ok) {
        _locked = false;
        _error = null;
      } else if (lock.blockedFor > Duration.zero) {
        _error = l10n.lockWait(lock.blockedFor.inSeconds + 1);
      } else {
        _error = l10n.lockWrong;
      }
    });
  }

  /// Forgotten PIN: the only way in is to start from an empty app, otherwise
  /// the PIN would protect nothing.
  Future<void> _erase() async {
    await ref.read(reportServiceProvider).eraseAll();
    await ref.read(insightAnswersProvider.notifier).clear();
    await ref.read(appLockProvider).remove();
    ref.bump();
    if (mounted) {
      setState(() {
        _locked = false;
        _forgot = false;
        _error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // Kept alive, so that an unfinished form is still there after unlock.
        Offstage(
          offstage: _locked,
          child: ExcludeFocus(excluding: _locked, child: widget.child),
        ),
        if (_locked)
          Material(
            child: SafeArea(
              child: _forgot
                  // The lock sits above the navigator, so the text field
                  // needs an overlay of its own.
                  ? Overlay.wrap(
                      child: _EraseForm(
                        onErase: _erase,
                        onCancel: () => setState(() => _forgot = false),
                      ),
                    )
                  : PinPad(
                      title: l10n.lockEnter,
                      error: _error,
                      onComplete: _enter,
                      onBiometric: _canBiometric ? _biometric : null,
                      footer: TextButton(
                        onPressed: () => setState(() => _forgot = true),
                        child: Text(l10n.lockForgot),
                      ),
                    ),
            ),
          ),
      ],
    );
  }
}

/// "Erase all data" works only after the word on the screen has been typed.
class _EraseForm extends StatefulWidget {
  const _EraseForm({required this.onErase, required this.onCancel});

  final VoidCallback onErase;
  final VoidCallback onCancel;

  @override
  State<_EraseForm> createState() => _EraseFormState();
}

class _EraseFormState extends State<_EraseForm> {
  String _typed = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final word = l10n.lockEraseWord;
    final ok = _typed.trim().toUpperCase() == word;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.lockEraseText, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text(l10n.lockEraseType(word), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('eraseWord'),
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              onChanged: (v) => setState(() => _typed = v),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: ok ? widget.onErase : null, child: Text(l10n.lockErase)),
            TextButton(onPressed: widget.onCancel, child: Text(l10n.actionCancel)),
          ],
        ),
      ),
    );
  }
}
