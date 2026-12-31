import 'dart:ui' show FontFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Colors that Material's [ColorScheme] has no role for. Meaning is never
/// carried by color alone: screens add a sign, an icon or a label.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.income,
    required this.incomeContainer,
    required this.expense,
    required this.expenseContainer,
    required this.warning,
    required this.warningContainer,
    required this.hero,
    required this.onHero,
    required this.onHeroMuted,
    required this.track,
  });

  final Color income;
  final Color incomeContainer;
  final Color expense;
  final Color expenseContainer;
  final Color warning;
  final Color warningContainer;

  /// The balance card.
  final Color hero;
  final Color onHero;
  final Color onHeroMuted;

  /// Empty part of progress bars.
  final Color track;

  static const light = AppColors(
    income: Color(0xFF0B6B47),
    incomeContainer: Color(0xFFE3F2EA),
    expense: Color(0xFFA33A2B),
    expenseContainer: Color(0xFFFBEDEA),
    warning: Color(0xFF805000),
    warningContainer: Color(0xFFFBF1DD),
    hero: Color(0xFF0F5C56),
    onHero: Color(0xFFFFFFFF),
    onHeroMuted: Color(0xFFE6F5F2),
    track: Color(0xFFDCEDE9),
  );

  static const dark = AppColors(
    income: Color(0xFF6FD3A4),
    incomeContainer: Color(0xFF17342A),
    expense: Color(0xFFFF9F8F),
    expenseContainer: Color(0xFF3A211D),
    warning: Color(0xFFF0BC63),
    warningContainer: Color(0xFF352A14),
    hero: Color(0xFF17615A),
    onHero: Color(0xFFFFFFFF),
    onHeroMuted: Color(0xFFE6F5F2),
    track: Color(0xFF263B38),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) {
      return this;
    }
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      income: mix(income, other.income),
      incomeContainer: mix(incomeContainer, other.incomeContainer),
      expense: mix(expense, other.expense),
      expenseContainer: mix(expenseContainer, other.expenseContainer),
      warning: mix(warning, other.warning),
      warningContainer: mix(warningContainer, other.warningContainer),
      hero: mix(hero, other.hero),
      onHero: mix(onHero, other.onHero),
      onHeroMuted: mix(onHeroMuted, other.onHeroMuted),
      track: mix(track, other.track),
    );
  }
}

extension AppThemeContext on BuildContext {
  AppColors get appColors => Theme.of(this).extension<AppColors>()!;
}

/// Single place for theme tokens (design "A": calm bank). The dark theme keeps
/// the same structure and teal identity as the light one.
class AppTheme {
  const AppTheme._();

  static const fontFamily = 'GolosText';

  static const radiusCard = 20.0;
  static const radiusField = 16.0;
  static const radiusChip = 12.0;

  static const _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF0F5C56),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFCDE9E3),
    onPrimaryContainer: Color(0xFF0A3F3B),
    secondary: Color(0xFF4A615E),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFCDE9E3),
    onSecondaryContainer: Color(0xFF0A3F3B),
    error: Color(0xFFA33A2B),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFBEDEA),
    onErrorContainer: Color(0xFF6E2419),
    surface: Color(0xFFF1F6F5),
    onSurface: Color(0xFF16302D),
    onSurfaceVariant: Color(0xFF3F5552),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFE5F0ED),
    surfaceContainerHigh: Color(0xFFFFFFFF),
    surfaceContainerHighest: Color(0xFFDCEDE9),
    outline: Color(0xFF6B807D),
    outlineVariant: Color(0xFFDCE8E5),
    inverseSurface: Color(0xFF16302D),
    onInverseSurface: Color(0xFFF1F6F5),
    inversePrimary: Color(0xFF7FD1C4),
  );

  static const _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF7FD1C4),
    onPrimary: Color(0xFF00342F),
    primaryContainer: Color(0xFF234843),
    onPrimaryContainer: Color(0xFFCDE9E3),
    secondary: Color(0xFFA7BDB9),
    onSecondary: Color(0xFF12302C),
    secondaryContainer: Color(0xFF234843),
    onSecondaryContainer: Color(0xFFCDE9E3),
    error: Color(0xFFFF9F8F),
    onError: Color(0xFF4A120A),
    errorContainer: Color(0xFF3A211D),
    onErrorContainer: Color(0xFFFFDAD4),
    surface: Color(0xFF0E1716),
    onSurface: Color(0xFFE3EFEC),
    onSurfaceVariant: Color(0xFFA7BDB9),
    surfaceContainerLowest: Color(0xFF0A1211),
    surfaceContainerLow: Color(0xFF17211F),
    surfaceContainer: Color(0xFF14201E),
    surfaceContainerHigh: Color(0xFF1C2926),
    surfaceContainerHighest: Color(0xFF263B38),
    outline: Color(0xFF7F9692),
    outlineVariant: Color(0xFF2A3A37),
    inverseSurface: Color(0xFFE3EFEC),
    onInverseSurface: Color(0xFF16302D),
    inversePrimary: Color(0xFF0F5C56),
  );

  static ThemeData light() => _build(_lightScheme, AppColors.light);
  static ThemeData dark() => _build(_darkScheme, AppColors.dark);

  static ThemeData _build(ColorScheme scheme, AppColors colors) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
    );
    final text = _tabular(_readable(base.textTheme));
    final card = scheme.surfaceContainerLow;
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(radiusField),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    const buttonSize = Size(64, 52);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusField),
    );

    return base.copyWith(
      // Ripples and sliding screens are what a phone's browser draws slowest:
      // in the web version a tap is shown by a short colour change, and the
      // screen changes with a quick fade.
      splashFactory: kIsWeb ? NoSplash.splashFactory : null,
      pageTransitionsTheme: kIsWeb
          ? PageTransitionsTheme(builders: {
              for (final p in TargetPlatform.values) p: const _FadeTransitions(),
            })
          : null,
      textTheme: text,
      scaffoldBackgroundColor: scheme.surface,
      extensions: [colors],
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
        ),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: text.titleSmall?.copyWith(color: scheme.onSurface),
        subtitleTextStyle: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        leadingAndTrailingTextStyle: text.titleSmall?.copyWith(color: scheme.onSurface),
      ),
      tabBarTheme: base.tabBarTheme.copyWith(
        labelColor: scheme.primary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: text.bodySmall?.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: text.bodySmall,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        border: fieldBorder,
        enabledBorder: fieldBorder,
        disabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: buttonSize,
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: buttonShape,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: card,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusChip),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primaryContainer,
        height: 80,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return text.labelMedium?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: card),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Material's defaults set small text thin and spaced out, which makes
  /// captions fall apart: here they are medium weight, 14 and not spaced.
  static TextTheme _readable(TextTheme t) {
    TextStyle? s(TextStyle? base, double size, FontWeight weight, double height) => base
        ?.copyWith(fontSize: size, fontWeight: weight, height: height, letterSpacing: 0);
    return t.copyWith(
      titleLarge: s(t.titleLarge, 20, FontWeight.w600, 1.25),
      titleMedium: s(t.titleMedium, 18, FontWeight.w600, 1.3),
      titleSmall: s(t.titleSmall, 16, FontWeight.w600, 1.3),
      bodyLarge: s(t.bodyLarge, 16, FontWeight.w500, 1.4),
      bodyMedium: s(t.bodyMedium, 14, FontWeight.w500, 1.4),
      bodySmall: s(t.bodySmall, 14, FontWeight.w500, 1.35),
      labelMedium: s(t.labelMedium, 12, FontWeight.w500, 1.3),
      labelSmall: s(t.labelSmall, 13, FontWeight.w600, 1.3),
    );
  }

  /// Equal-width digits everywhere, so sums line up in lists.
  static TextTheme _tabular(TextTheme t) {
    TextStyle? f(TextStyle? s) =>
        s?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return t.copyWith(
      displayLarge: f(t.displayLarge),
      displayMedium: f(t.displayMedium),
      displaySmall: f(t.displaySmall),
      headlineLarge: f(t.headlineLarge),
      headlineMedium: f(t.headlineMedium),
      headlineSmall: f(t.headlineSmall),
      titleLarge: f(t.titleLarge),
      titleMedium: f(t.titleMedium),
      titleSmall: f(t.titleSmall),
      bodyLarge: f(t.bodyLarge),
      bodyMedium: f(t.bodyMedium),
      bodySmall: f(t.bodySmall),
      labelLarge: f(t.labelLarge),
      labelMedium: f(t.labelMedium),
      labelSmall: f(t.labelSmall),
    );
  }
}

class _FadeTransitions extends PageTransitionsBuilder {
  const _FadeTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child);
  }
}
