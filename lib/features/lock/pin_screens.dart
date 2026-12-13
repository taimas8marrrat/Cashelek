import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/app_lock.dart';
import '../../l10n/gen/app_localizations.dart';
import 'pin_pad.dart';

/// Asks for a new PIN twice and saves it. Returns true when saved.
class SetPinScreen extends ConsumerStatefulWidget {
  const SetPinScreen({super.key});

  @override
  ConsumerState<SetPinScreen> createState() => _SetPinState();
}

class _SetPinState extends ConsumerState<SetPinScreen> {
  String? _first;
  String? _error;

  Future<void> _enter(String pin) async {
    final l10n = AppLocalizations.of(context);
    if (_first == null) {
      setState(() {
        _first = pin;
        _error = null;
      });
    } else if (_first != pin) {
      setState(() {
        _first = null;
        _error = l10n.lockMismatch;
      });
    } else {
      await ref.read(appLockProvider).setPin(pin);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(),
      body: PinPad(
        title: _first == null ? l10n.lockNew : l10n.lockRepeat,
        error: _error,
        onComplete: _enter,
      ),
    );
  }
}

/// Asks for the current PIN. Returns true when it is right.
class CheckPinScreen extends ConsumerStatefulWidget {
  const CheckPinScreen({super.key});

  @override
  ConsumerState<CheckPinScreen> createState() => _CheckPinState();
}

class _CheckPinState extends ConsumerState<CheckPinScreen> {
  String? _error;

  Future<void> _enter(String pin) async {
    final l10n = AppLocalizations.of(context);
    final lock = ref.read(appLockProvider);
    final ok = await lock.verify(pin);
    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _error = lock.blockedFor > Duration.zero
          ? l10n.lockWait(lock.blockedFor.inSeconds + 1)
          : l10n.lockWrong;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: PinPad(
        title: AppLocalizations.of(context).lockCurrent,
        error: _error,
        onComplete: _enter,
      ),
    );
  }
}
