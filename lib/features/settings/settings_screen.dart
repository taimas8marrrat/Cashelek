import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../capture/capture_platform.dart';
import '../capture/capture_settings_screen.dart';
import '../lock/lock_settings.dart';
import '../../core/settings/settings_controller.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/widgets.dart';
import '../reports/reports_screen.dart';
import 'data_actions.dart';
import 'lists_screens.dart';

/// Set by the build: see .github/workflows/build-apk.yml.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const _languageNames = {
    'kk': 'Қазақша',
    'ru': 'Русский',
    'en': 'English',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final controller = ref.read(settingsProvider.notifier);

    String themeName(ThemeMode mode) => switch (mode) {
          ThemeMode.system => l10n.optionSystem,
          ThemeMode.light => l10n.themeLight,
          ThemeMode.dark => l10n.themeDark,
        };

    return Scaffold(
      appBar: AppBar(title: Text(l10n.navSettings)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _Group([
          ListTile(
            leading: const IconBadge(icon: Icons.language),
            title: Text(l10n.settingsLanguage),
            subtitle: Text(
              _languageNames[settings.languageCode] ?? l10n.optionSystem,
            ),
            onTap: () => _pick<String?>(
              context,
              current: settings.languageCode,
              options: [
                (null, l10n.optionSystem),
                for (final e in _languageNames.entries) (e.key, e.value),
              ],
              onSelected: controller.setLanguage,
            ),
          ),
          if (CapturePlatform.isSupported)
            ListTile(
              leading: const IconBadge(icon: Icons.bolt_outlined),
              title: Text(l10n.captureTitle),
              onTap: () => _open(context, const CaptureSettingsScreen()),
            ),
          ListTile(
            leading: const IconBadge(icon: Icons.category_outlined),
            title: Text(l10n.catTitle),
            onTap: () => _open(context, const CategoriesScreen()),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.people_outline),
            title: Text(l10n.settingsPeople),
            onTap: () => _open(context, const PeopleScreen()),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.currency_exchange),
            title: Text(l10n.ratesTitle),
            onTap: () => _open(context, const RatesScreen()),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.bar_chart_outlined),
            title: Text(l10n.reportsTitle),
            onTap: () => _open(context, const ReportsScreen()),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.history),
            title: Text(l10n.auditTitle),
            onTap: () => _open(context, const AuditScreen()),
          ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
            child: Text(l10n.lockTitle, style: Theme.of(context).textTheme.titleSmall),
          ),
          const _Group([LockSettings()]),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
            child: Text(l10n.settingsData, style: Theme.of(context).textTheme.titleSmall),
          ),
          _Group([
          ListTile(
            leading: const IconBadge(icon: Icons.table_view_outlined),
            title: Text(l10n.settingsExportCsv),
            onTap: () => exportCsvAction(context, ref),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.save_alt),
            title: Text(l10n.settingsBackup),
            onTap: () => backupAction(context, ref),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.restore),
            title: Text(l10n.settingsRestore),
            onTap: () => restoreAction(context, ref),
          ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Text(kIsWeb ? l10n.settingsWebNote : l10n.settingsLocalNote, style: Theme.of(context).textTheme.bodySmall),
          ),
          _Group([
          ListTile(
            leading: const IconBadge(icon: Icons.brightness_6_outlined),
            title: Text(l10n.settingsTheme),
            subtitle: Text(themeName(settings.themeMode)),
            onTap: () => _pick<ThemeMode>(
              context,
              current: settings.themeMode,
              options: [
                for (final m in ThemeMode.values) (m, themeName(m)),
              ],
              onSelected: controller.setThemeMode,
            ),
          ),
          ListTile(
            leading: const IconBadge(icon: Icons.info_outline),
            title: Text(l10n.settingsAbout),
            subtitle: const Text(appVersion),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Cashelek',
              applicationVersion: appVersion,
            ),
          ),
          ]),
        ],
      ),
    );
  }

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _pick<T>(
    BuildContext context, {
    required T current,
    required List<(T, String)> options,
    required Future<void> Function(T value) onSelected,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label) in options)
              ListTile(
                title: Text(label),
                trailing: value == current ? const Icon(Icons.check) : null,
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  await onSelected(value);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}
