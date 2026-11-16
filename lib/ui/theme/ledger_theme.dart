import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';

abstract final class LedgerColors {
  static const paper = Color(0xFFF4F6F2);
  static const ink = Color(0xFF17231F);
  static const green = Color(0xFF123E35);
  static const jade = Color(0xFF80B9A4);
  static const mist = Color(0xFFE2EAE4);
  static const clay = Color(0xFFB6543E);
  static const amber = Color(0xFF9A681C);
}

/// 账户下拉最多显示约 6 项，超出后菜单内部滚动。
const double accountMenuMaxHeight = 320;

ThemeData buildLedgerTheme([
  Brightness brightness = Brightness.light,
  ThemeTokens? tokens,
]) {
  final dark = brightness == Brightness.dark;
  final textScale = tokens?.textScale ?? 1.0;
  final typography = _scaleTypography(
    Typography.material2021(platform: defaultTargetPlatform),
    textScale,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    typography: typography,
  );
  final palette = dark ? tokens?.dark : tokens?.light;
  final colors = palette == null
      ? ColorScheme(
          brightness: brightness,
          primary: dark ? const Color(0xFF9BD4BD) : LedgerColors.green,
          onPrimary: dark ? const Color(0xFF082C24) : Colors.white,
          primaryContainer: dark ? const Color(0xFF254C41) : LedgerColors.mist,
          onPrimaryContainer: dark
              ? const Color(0xFFE0F2E8)
              : LedgerColors.green,
          secondary: dark ? const Color(0xFFB5CCBF) : const Color(0xFF49675D),
          onSecondary: dark ? const Color(0xFF17231F) : Colors.white,
          secondaryContainer: dark
              ? const Color(0xFF34483F)
              : const Color(0xFFDDE7E0),
          onSecondaryContainer: dark
              ? const Color(0xFFE3ECE6)
              : const Color(0xFF243D33),
          tertiary: dark ? const Color(0xFFE0B97E) : LedgerColors.amber,
          onTertiary: dark ? const Color(0xFF36270E) : Colors.white,
          tertiaryContainer: dark
              ? const Color(0xFF514124)
              : const Color(0xFFF4E8D1),
          onTertiaryContainer: dark
              ? const Color(0xFFFFE9C4)
              : const Color(0xFF5A3D10),
          error: dark ? const Color(0xFFFFB4A5) : LedgerColors.clay,
          onError: dark ? const Color(0xFF46150D) : Colors.white,
          errorContainer: dark
              ? const Color(0xFF612D24)
              : const Color(0xFFF7DED6),
          onErrorContainer: dark
              ? const Color(0xFFFFDAD3)
              : const Color(0xFF5B2117),
          surface: dark ? const Color(0xFF111915) : LedgerColors.paper,
          onSurface: dark ? const Color(0xFFE2E9E4) : LedgerColors.ink,
          surfaceDim: dark ? const Color(0xFF0C120F) : const Color(0xFFE7ECE7),
          surfaceBright: dark ? const Color(0xFF2A3530) : Colors.white,
          surfaceContainerLowest: dark ? const Color(0xFF0D1410) : Colors.white,
          surfaceContainerLow: dark
              ? const Color(0xFF18211D)
              : const Color(0xFFEDF1EC),
          surfaceContainer: dark
              ? const Color(0xFF1C2722)
              : const Color(0xFFE8EEE8),
          surfaceContainerHigh: dark
              ? const Color(0xFF26332D)
              : LedgerColors.mist,
          surfaceContainerHighest: dark
              ? const Color(0xFF313E37)
              : const Color(0xFFD7E1D9),
          onSurfaceVariant: dark
              ? const Color(0xFFB4C2B9)
              : const Color(0xFF58665F),
          outline: dark ? const Color(0xFF7E8F85) : const Color(0xFF7A8981),
          outlineVariant: dark
              ? const Color(0xFF3C4B43)
              : const Color(0xFFCFD9D1),
          shadow: Colors.black,
          scrim: Colors.black,
          inverseSurface: dark ? LedgerColors.paper : const Color(0xFF26322C),
          onInverseSurface: dark ? LedgerColors.ink : const Color(0xFFF2F6F2),
          inversePrimary: dark ? LedgerColors.green : const Color(0xFF9BD4BD),
          surfaceTint: Colors.transparent,
        )
      : ColorScheme.fromSeed(
          seedColor: Color(palette.seed),
          brightness: brightness,
        ).copyWith(
          surface: palette.surface == null ? null : Color(palette.surface!),
          onSurface: palette.onSurface == null
              ? null
              : Color(palette.onSurface!),
          tertiary: palette.tertiary == null ? null : Color(palette.tertiary!),
          error: palette.error == null ? null : Color(palette.error!),
          surfaceTint: Colors.transparent,
        );
  final themeShape = tokens?.shape ?? const ThemeShape();
  final text = _scaleTextTheme(
    base.textTheme
        .apply(bodyColor: colors.onSurface, displayColor: colors.onSurface)
        .copyWith(
          headlineMedium: base.textTheme.headlineMedium?.copyWith(
            fontSize: 34,
            height: 1.12,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
          ),
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          titleSmall: base.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.45),
          bodySmall: base.textTheme.bodySmall?.copyWith(
            height: 1.4,
            color: colors.onSurfaceVariant,
          ),
          labelLarge: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ),
        ),
    textScale,
  );
  final radius = BorderRadius.circular(themeShape.buttonRadius);
  final inputBorder = OutlineInputBorder(
    borderRadius: radius,
    borderSide: BorderSide.none,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    typography: typography,
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      backgroundColor: colors.surface,
      foregroundColor: colors.onSurface,
      titleTextStyle: text.titleLarge,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: dark ? colors.surfaceContainerLow : colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(themeShape.cardRadius),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    dividerTheme: DividerThemeData(color: colors.outlineVariant, thickness: 1),
    listTileTheme: ListTileThemeData(
      iconColor: colors.onSurfaceVariant,
      textColor: colors.onSurface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      minVerticalPadding: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? colors.surfaceContainer : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      labelStyle: TextStyle(color: colors.onSurfaceVariant),
      hintStyle: TextStyle(
        color: colors.onSurfaceVariant.withValues(alpha: 0.7),
      ),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 1.5),
      ),
      errorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.error),
      ),
      focusedErrorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.error, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        side: BorderSide(color: colors.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: text.labelLarge,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      elevation: 3,
      highlightElevation: 5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Colors.transparent,
      selectedColor: colors.primaryContainer,
      checkmarkColor: colors.primary,
      side: BorderSide(color: colors.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelStyle: text.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: colors.onPrimary,
      unselectedLabelColor: colors.onSurfaceVariant,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelLarge,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? colors.surfaceContainerLow : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(themeShape.dialogRadius),
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? colors.surfaceContainerLow : colors.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: dark ? colors.surfaceContainerLow : colors.surface,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(themeShape.sheetRadius),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors.inverseSurface,
      contentTextStyle: text.bodyMedium?.copyWith(
        color: colors.onInverseSurface,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.primary,
      linearTrackColor: colors.primaryContainer,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? colors.onPrimary
            : colors.outline;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? colors.primary
            : colors.surfaceContainerHighest;
      }),
    ),
    fontFamilyFallback: const ['sans-serif'],
  );
}

Typography _scaleTypography(Typography typography, double factor) {
  if (factor == 1) return typography;
  return typography.copyWith(
    englishLike: _scaleTextTheme(typography.englishLike, factor),
    dense: _scaleTextTheme(typography.dense, factor),
    tall: _scaleTextTheme(typography.tall, factor),
  );
}

TextTheme _scaleTextTheme(TextTheme text, double factor) {
  if (factor == 1) return text;
  TextStyle? scaled(TextStyle? style) {
    if (style == null || style.fontSize == null) return style;
    return style.copyWith(fontSize: style.fontSize! * factor);
  }

  return text.copyWith(
    displayLarge: scaled(text.displayLarge),
    displayMedium: scaled(text.displayMedium),
    displaySmall: scaled(text.displaySmall),
    headlineLarge: scaled(text.headlineLarge),
    headlineMedium: scaled(text.headlineMedium),
    headlineSmall: scaled(text.headlineSmall),
    titleLarge: scaled(text.titleLarge),
    titleMedium: scaled(text.titleMedium),
    titleSmall: scaled(text.titleSmall),
    bodyLarge: scaled(text.bodyLarge),
    bodyMedium: scaled(text.bodyMedium),
    bodySmall: scaled(text.bodySmall),
    labelLarge: scaled(text.labelLarge),
    labelMedium: scaled(text.labelMedium),
    labelSmall: scaled(text.labelSmall),
  );
}

/// 设置页统一的排版角色：分组标题 / 卡片标题 / 条目标题 / 说明。
/// 卡片里的字号、字重与说明颜色都从这里取，不再临时 `copyWith(fontSize:)`。
extension SettingsTypography on ThemeData {
  TextStyle? get settingsSection =>
      textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant);

  TextStyle? get settingsCardTitle => textTheme.titleSmall;

  TextStyle? get settingsItemTitle => textTheme.bodyMedium;

  TextStyle? get settingsCaption =>
      textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
}

TextStyle ledgerMoneyStyle(
  BuildContext context, {
  double? size,
  Color? color,
  FontWeight weight = FontWeight.w700,
}) {
  final style = Theme.of(context).textTheme.headlineMedium;
  return (style ?? const TextStyle()).copyWith(
    fontSize: size,
    color: color,
    fontWeight: weight,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}
