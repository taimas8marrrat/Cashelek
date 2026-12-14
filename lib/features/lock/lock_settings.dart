import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/app_lock.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/widgets.dart';
import 'pin_screens.dart';

/// PIN and biometrics rows of the settings screen.
class LockSettings extends ConsumerStatefulWidget {
  const LockSettings({super.key});

  @override
  ConsumerState<LockSettings> createState() => _LockSettingsState();
}

class _LockSettingsState extends ConsumerState<LockSettings> {
  bool _available = false;

  @override
  void initState() {
    super.initState();
    ref.read(biometricProvider).isAvailable().then((v) {
      if (mounted) {
        setState(() => _available = v);
      }
    });
  }

  Future<bool> _open(Widget screen) async {
    final ok = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute<bool>(builder: (_) => screen));
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Rebuilt after "erase all data", which removes the PIN.
    ref.watch(revisionProvider);
    final lock = ref.watch(appLockProvider);
    return Column(
      children: [
        ListTile(
          leading: const IconBadge(icon: Icons.pin_outlined),
          title: Text(lock.hasPin ? l10n.lockChange : l10n.lockEnable),
          onTap: () async {
            if (lock.hasPin && !await _open(const CheckPinScreen())) {
              return;
            }
            if (!mounted) {
              return;
            }
            await _open(const SetPinScreen());
            if (mounted) {
              setState(() {});
            }
          },
        ),
        if (lock.hasPin) ...[
          if (_available)
            SwitchListTile(
              secondary: const IconBadge(icon: Icons.fingerprint),
              title: Text(l10n.lockBiometric),
              value: lock.biometricEnabled,
              onChanged: (v) async {
                // Turned on only after it has worked once.
                if (v && !await ref.read(biometricProvider).authenticate(l10n.lockReason)) {
                  return;
                }
                await lock.setBiometric(v);
                if (mounted) {
                  setState(() {});
                }
              },
            ),
          ListTile(
            leading: const IconBadge(icon: Icons.lock_open_outlined),
            title: Text(l10n.lockDisable),
            onTap: () async {
              if (!await _open(const CheckPinScreen())) {
                return;
              }
              await lock.remove();
              if (mounted) {
                setState(() {});
              }
            },
          ),
        ],
      ],
    );
  }
}
