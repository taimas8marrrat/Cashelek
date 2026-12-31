import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../capture/capture_banks.dart';
import '../../capture/capture_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/widgets.dart';
import 'review_screen.dart';

/// Explains the access before asking for it, then banks and the reminder.
class CaptureSettingsScreen extends ConsumerWidget {
  const CaptureSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(captureProvider);
    final controller = ref.read(captureProvider.notifier);
    final platform = ref.read(capturePlatformProvider);
    final access = ref.watch(captureAccessProvider).valueOrNull;
    final accounts = [
      for (final a in ref.watch(accountsProvider).valueOrNull ?? const <AccountWithBalance>[])
        if (a.account.currency == 'KZT') a.account,
    ];
    final canRead = access?.canRead ?? false;
    final time = TimeOfDay(
      hour: settings.reminderMinutes ~/ 60,
      minute: settings.reminderMinutes % 60,
    );

    return Scaffold(
      appBar: AppBar(title: FitText(l10n.captureTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.captureIntro, style: theme.textTheme.bodyLarge),
          const SizedBox(height: 8),
          HintText(l10n.capturePrivacy),
          MoreInfo(label: l10n.actionMore, children: [HintText(l10n.capturePrivacyMore)]),
          const SizedBox(height: 8),
          Text(l10n.captureStepBanks, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final bank in captureBanks)
                  _BankTile(
                    bank: bank,
                    accounts: accounts.where((a) => a.bankKey == bank.key).toList(),
                    accountId: settings.targets[bank.key]?.accountId,
                    onChanged: (id) => controller.setBank(bank, id, l10n),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(l10n.captureStepAccess, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        canRead ? Icons.check_circle_outline : Icons.error_outline,
                        color: canRead ? context.appColors.income : context.appColors.warning,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(canRead ? l10n.captureAccessOn : l10n.captureAccessOff),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (canRead)
                    OutlinedButton(
                      onPressed: platform.openAccess,
                      child: Text(l10n.captureAccessChange),
                    )
                  else ...[
                    FilledButton(
                      onPressed: platform.openAccess,
                      child: Text(l10n.captureAccessOpen),
                    ),
                    const SizedBox(height: 4),
                    MoreInfo(
                      label: l10n.captureTrouble,
                      children: [
                        HintText(l10n.captureRestricted),
                        TextButton(
                          onPressed: platform.openAppInfo,
                          child: Text(l10n.captureAppInfo),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(l10n.captureStepReminder, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  title: Text(l10n.captureReminder),
                  subtitle: Text(l10n.captureReminderHint),
                  value: settings.reminderOn,
                  onChanged: (v) => controller.setReminder(l10n, on: v),
                ),
                if (settings.reminderOn) ...[
                  ListTile(
                    title: Text(l10n.captureReminderTime),
                    trailing: Text(time.format(context), style: theme.textTheme.titleMedium),
                    onTap: () async {
                      final picked = await showTimePicker(context: context, initialTime: time);
                      if (picked != null) {
                        await controller.setReminder(
                          l10n,
                          minutes: picked.hour * 60 + picked.minute,
                        );
                      }
                    },
                  ),
                  if (access != null && !access.canNotify)
                    ListTile(
                      leading: Icon(Icons.notifications_off_outlined,
                          color: context.appColors.warning),
                      title: Text(l10n.captureNotifyOff),
                      onTap: platform.askNotifications,
                      trailing: IconButton(
                        tooltip: l10n.captureAppInfo,
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: platform.openAppInfo,
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(l10n.reviewTitle),
            onPressed: () => openReview(context),
          ),
        ],
      ),
    );
  }
}

class _BankTile extends StatelessWidget {
  const _BankTile({
    required this.bank,
    required this.accounts,
    required this.accountId,
    required this.onChanged,
  });

  final CaptureBank bank;
  final List<AccountRow> accounts;
  final int? accountId;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final on = accounts.any((a) => a.id == accountId);
    return Column(
      children: [
        SwitchListTile(
          title: Text(bank.title),
          subtitle: accounts.isEmpty
              ? Text(l10n.captureNoAccount(bank.title))
              : (accounts.length == 1 && accounts.single.name != bank.title
                  ? Text(accounts.single.name)
                  : null),
          value: on,
          onChanged: accounts.isEmpty ? null : (v) => onChanged(v ? accounts.first.id : null),
        ),
        if (on && accounts.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: DropdownButtonFormField<int>(
              style: Theme.of(context).textTheme.bodyLarge,
              value: accountId,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.captureAccount),
              items: [
                for (final a in accounts) DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: onChanged,
            ),
          ),
      ],
    );
  }
}
