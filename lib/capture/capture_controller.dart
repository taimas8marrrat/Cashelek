import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings/settings_controller.dart';
import '../data/providers.dart';
import '../data/queries.dart';
import '../l10n/gen/app_localizations.dart';
import 'capture_banks.dart';
import 'capture_platform.dart';
import 'capture_service.dart';

final capturePlatformProvider = Provider<CapturePlatform>((ref) => const CapturePlatform());

final captureServiceProvider = Provider<CaptureService>((ref) {
  return CaptureService(
    ref.watch(appDatabaseProvider),
    ref.watch(ledgerServiceProvider),
    ref.watch(importServiceProvider),
  );
});

final captureInboxProvider = FutureProvider<CaptureInbox>((ref) async {
  ref.watch(revisionProvider);
  return ref.watch(captureServiceProvider).inbox();
});

/// Null while the phone cannot do it at all.
final captureAccessProvider = FutureProvider<CaptureAccess?>((ref) async {
  if (!CapturePlatform.isSupported) {
    return null;
  }
  try {
    return await ref.watch(capturePlatformProvider).access();
  } on MissingPluginException {
    return null;
  }
});

/// A bank that is read, the account its payments go to and since when.
@immutable
class CaptureTarget {
  const CaptureTarget(this.accountId, this.since);

  final int accountId;
  final DateTime since;
}

@immutable
class CaptureSettings {
  const CaptureSettings({
    this.targets = const {},
    this.reminderOn = true,
    this.reminderMinutes = 21 * 60,
  });

  /// By [CaptureBank.key]. A missing bank is off.
  final Map<String, CaptureTarget> targets;
  final bool reminderOn;
  final int reminderMinutes;

  CaptureSettings copyWith({
    Map<String, CaptureTarget>? targets,
    bool? reminderOn,
    int? reminderMinutes,
  }) =>
      CaptureSettings(
        targets: targets ?? this.targets,
        reminderOn: reminderOn ?? this.reminderOn,
        reminderMinutes: reminderMinutes ?? this.reminderMinutes,
      );
}

class CaptureController extends Notifier<CaptureSettings> {
  static const _targets = 'capture.targets';
  static const _reminderOn = 'capture.reminderOn';
  static const _reminderMinutes = 'capture.reminderMinutes';

  Future<void>? _running;

  @override
  CaptureSettings build() {
    final prefs = ref.read(sharedPreferencesProvider);
    final saved =
        jsonDecode(prefs.getString(_targets) ?? '{}') as Map<String, dynamic>;
    return CaptureSettings(
      targets: {
        for (final e in saved.entries)
          e.key: CaptureTarget(
            (e.value as Map<String, dynamic>)['account'] as int,
            DateTime.fromMillisecondsSinceEpoch(
              (e.value as Map<String, dynamic>)['since'] as int,
            ),
          ),
      },
      reminderOn: prefs.getBool(_reminderOn) ?? true,
      reminderMinutes: prefs.getInt(_reminderMinutes) ?? 21 * 60,
    );
  }

  /// [accountId] null turns the bank off. Notifications from before the bank
  /// was turned on are not read: they may be part of the opening balance.
  Future<void> setBank(CaptureBank bank, int? accountId, AppLocalizations l10n) async {
    final targets = {...state.targets};
    if (accountId == null) {
      targets.remove(bank.key);
    } else {
      targets[bank.key] =
          CaptureTarget(accountId, targets[bank.key]?.since ?? DateTime.now());
    }
    await _saveTargets(targets);
    await sync(l10n);
  }

  Future<void> setReminder(AppLocalizations l10n, {bool? on, int? minutes}) async {
    state = state.copyWith(reminderOn: on, reminderMinutes: minutes);
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(_reminderOn, state.reminderOn);
    await prefs.setInt(_reminderMinutes, state.reminderMinutes);
    await sync(l10n);
  }

  Future<void> _saveTargets(Map<String, CaptureTarget> targets) async {
    state = state.copyWith(targets: targets);
    await ref.read(sharedPreferencesProvider).setString(
          _targets,
          jsonEncode({
            for (final e in targets.entries)
              e.key: {
                'account': e.value.accountId,
                'since': e.value.since.millisecondsSinceEpoch,
              },
          }),
        );
  }

  /// Records what has come since the last time and passes the settings to the
  /// Android side. Called on start, on return to the app and after changes.
  Future<void> sync(AppLocalizations l10n) async {
    while (_running != null) {
      await _running;
    }
    final run = _sync(l10n);
    _running = run;
    try {
      await run;
    } finally {
      _running = null;
    }
  }

  Future<void> _sync(AppLocalizations l10n) async {
    if (!CapturePlatform.isSupported) {
      return;
    }
    final platform = ref.read(capturePlatformProvider);
    final service = ref.read(captureServiceProvider);
    try {
      await _dropLostAccounts();
      final targets = state.targets;
      final banks = {
        for (final b in captureBanks)
          if (targets.containsKey(b.key)) b: targets[b.key]!,
      };

      final waiting = await platform.read()
        ..sort((a, b) => a.postedAt.compareTo(b.postedAt));
      var changed = false;
      for (final raw in waiting) {
        final bank = banks.keys.where((b) => b.packageName == raw.packageName).firstOrNull;
        if (bank != null && !raw.postedAt.isBefore(banks[bank]!.since)) {
          changed = await service.record(bank, raw, banks[bank]!.accountId) || changed;
        }
        // Removed only after it has been saved.
        await platform.remove([raw.id]);
      }
      await service.cleanUp();
      await platform.configure(
        banks: {for (final e in banks.entries) e.key: e.value.since},
        reminderMinutes: banks.isEmpty || !state.reminderOn ? null : state.reminderMinutes,
        reminder: (
          channel: l10n.captureReminder,
          title: l10n.captureReminderTitle,
          text: l10n.captureReminderText,
        ),
      );
      if (changed) {
        ref.read(revisionProvider.notifier).state++;
      }
    } on MissingPluginException {
      // Tests, and builds without the Android part.
    }
  }

  /// A deleted account, or other data restored from a backup: the bank is
  /// turned off instead of writing to a wrong account.
  Future<void> _dropLostAccounts() async {
    if (state.targets.isEmpty) {
      return;
    }
    final accounts = await ref.read(ledgerServiceProvider).listAccounts();
    final kept = {
      for (final e in state.targets.entries)
        if (accounts.any((a) =>
            a.id == e.value.accountId && a.bankKey == e.key && a.currency == 'KZT'))
          e.key: e.value,
    };
    if (kept.length != state.targets.length) {
      await _saveTargets(kept);
    }
  }
}

final captureProvider =
    NotifierProvider<CaptureController, CaptureSettings>(CaptureController.new);
