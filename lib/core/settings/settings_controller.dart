import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Must be overridden in main() with a real instance.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Override sharedPreferencesProvider in main()');
});

@immutable
class SettingsState {
  const SettingsState({this.languageCode, this.themeMode = ThemeMode.system});

  /// null means "follow the system language".
  final String? languageCode;
  final ThemeMode themeMode;

  Locale? get locale => languageCode == null ? null : Locale(languageCode!);
}

class SettingsController extends Notifier<SettingsState> {
  static const _languageKey = 'language';
  static const _themeKey = 'theme_mode';
  static const supportedLanguageCodes = ['kk', 'ru', 'en'];

  @override
  SettingsState build() {
    final prefs = ref.read(sharedPreferencesProvider);
    final lang = prefs.getString(_languageKey);
    final themeName = prefs.getString(_themeKey);
    return SettingsState(
      languageCode: supportedLanguageCodes.contains(lang) ? lang : null,
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == themeName,
        orElse: () => ThemeMode.system,
      ),
    );
  }

  Future<void> setLanguage(String? code) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (code == null) {
      await prefs.remove(_languageKey);
    } else {
      await prefs.setString(_languageKey, code);
    }
    state = SettingsState(languageCode: code, themeMode: state.themeMode);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_themeKey, mode.name);
    state = SettingsState(languageCode: state.languageCode, themeMode: mode);
  }
}

final settingsProvider =
    NotifierProvider<SettingsController, SettingsState>(SettingsController.new);
