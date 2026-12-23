import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/theme/image_palette.dart';
import '../../domain/theme/theme_tokens.dart';
import 'brand_colors.dart';

abstract final class LedgerColors {
  static const paper = Color(0xFFF4F6F2);
  static const ink = Color(0xFF17231F);
  static const green = Color(0xFF123E35);
  static const mist = Color(0xFFE2EAE4);
  static const clay = Color(0xFFAD503B);
  static const amber = Color(0xFF92631B);
}

/// Android 的 stretch 回弹会给整棵滚动内容加 shader 离屏层，导致其中的
/// [BackdropFilter] 在拉伸帧丢失。改用 glow 后卡片模糊可以稳定合成。
final class LedgerScrollBehavior extends MaterialScrollBehavior {
  const LedgerScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (getPlatform(context) != TargetPlatform.android) {
      return super.buildOverscrollIndicator(context, child, details);
    }
    return GlowingOverscrollIndicator(
      axisDirection: details.direction,
      color: Theme.of(context).colorScheme.primary,
      child: child,
    );
  }
}

/// 全应用统一的下拉弹出规格：
/// 弹层锚定在触发控件附近、高度受控，不会一路顶到屏幕最上方。
/// 组件实现见 `widgets/ledger_dropdown.dart`。
const double kLedgerMenuMaxHeight = 320;
const double kLedgerMenuRadius = 14;

/// 既有调用方使用位置参数；Dart 不允许「可选位置参数 + 命名参数」并存，
/// 因此背景图参数走同签名的伴生函数，避免改动所有调用点。
ThemeData buildLedgerTheme([
  Brightness brightness = Brightness.light,
  ThemeTokens? tokens,
  String? runtimeFontFamily,
]) => _buildLedgerTheme(brightness, tokens, runtimeFontFamily);

ThemeData buildLedgerThemeWithBackground(
  Brightness brightness,
  ThemeTokens? tokens,
  String? runtimeFontFamily, {
  String? backgroundImagePath,
  Uint8List? backgroundImageBytes,
  Map<ThemeComponentKind, String> componentImagePaths = const {},
  Map<ThemeComponentKind, Uint8List> componentImageBytes = const {},
}) => _buildLedgerTheme(
  brightness,
  tokens,
  runtimeFontFamily,
  backgroundImagePath: backgroundImagePath,
  backgroundImageBytes: backgroundImageBytes,
  componentImagePaths: componentImagePaths,
  componentImageBytes: componentImageBytes,
);

ThemeData _buildLedgerTheme(
  Brightness brightness,
  ThemeTokens? tokens,
  String? runtimeFontFamily, {
  String? backgroundImagePath,
  Uint8List? backgroundImageBytes,
  Map<ThemeComponentKind, String> componentImagePaths = const {},
  Map<ThemeComponentKind, Uint8List> componentImageBytes = const {},
}) {
  final dark = brightness == Brightness.dark;
  final textScale = tokens?.textScale ?? 1.0;
  final materialTypography = _scaleTypography(
    Typography.material2021(platform: defaultTargetPlatform),
    textScale,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    typography: materialTypography,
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
      : _schemeFromPalette(palette, brightness);
  final themeColor = palette?.seed == null
      ? colors.primary
      : Color(palette!.seed);
  final onThemeColor =
      ThemeData.estimateBrightnessForColor(themeColor) == Brightness.dark
      ? Colors.white
      : LedgerColors.ink;
  final colorRoles = LedgerColorRoles(theme: themeColor, onTheme: onThemeColor);
  final themeShape = tokens?.shape ?? const ThemeShape();
  final shapes = LedgerShapes.from(themeShape);
  final components = tokens?.components ?? const ThemeComponents();
  final spacing = LedgerSpacing.from(tokens?.spacing ?? const ThemeSpacing());
  final effects = LedgerEffects.from(tokens?.effects ?? const ThemeEffects());
  final trayGlass = tokens?.trayGlass ?? const ThemeTrayGlass();
  final componentStyles = dark
      ? (tokens?.darkComponentStyles ?? const {})
      : (tokens?.lightComponentStyles ?? const {});
  ThemeComponentStyle? componentOf(ThemeComponentKind kind) =>
      componentStyles[kind];
  final appBarStyle = componentOf(ThemeComponentKind.appBar);
  final cardStyle = componentOf(ThemeComponentKind.card);
  final buttonStyle = componentOf(ThemeComponentKind.button);
  final chipStyle = componentOf(ThemeComponentKind.chip);
  final inputStyle = componentOf(ThemeComponentKind.input);
  final dialogStyle = componentOf(ThemeComponentKind.dialog);
  final sheetStyle = componentOf(ThemeComponentKind.sheet);
  final listTileStyle = componentOf(ThemeComponentKind.listTile);
  final shapeScale = tokens?.shape.scale ?? 1.0;

  Color withOpacity(Color color, double? opacity) =>
      opacity == null ? color : color.withValues(alpha: color.a * opacity);

  BorderRadius componentRadius(double fallback, ThemeComponentStyle? style) =>
      style?.radius == null
      ? BorderRadius.circular(fallback)
      : BorderRadius.circular(style!.radius! * shapeScale);

  BorderSide? componentSide(ThemeComponentStyle? style) {
    if (style?.border == null && style?.borderWidth == null) return null;
    return BorderSide(
      color: style?.border == null
          ? colors.outlineVariant
          : Color(style!.border!),
      width: style?.borderWidth ?? 1,
    );
  }

  TextStyle? componentTextStyle(TextStyle? base, ThemeComponentStyle? style) {
    if (style == null) return base;
    return base?.copyWith(
      color: style.foreground == null ? null : Color(style.foreground!),
      fontSize: style.fontSize == null ? null : style.fontSize! * textScale,
      fontWeight: style.fontWeight == null
          ? null
          : FontWeight.values[style.fontWeight! ~/ 100 - 1],
    );
  }

  final tokenTypography = tokens?.typography;
  final fontFamily = runtimeFontFamily ?? tokenTypography?.fontFamily;
  final fontFallback =
      tokenTypography == null || tokenTypography.fontFamilyFallback.isEmpty
      ? null
      : tokenTypography.fontFamilyFallback;
  final appliedText = base.textTheme.apply(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
    bodyColor: colors.onSurface,
    displayColor: colors.onSurface,
  );
  final styledText = appliedText.copyWith(
    headlineMedium: appliedText.headlineMedium?.copyWith(
      fontSize: tokenTypography?.displaySize ?? 34,
      height: 1.12,
      fontWeight: FontWeight.w700,
      letterSpacing: -1,
    ),
    headlineSmall: appliedText.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
    ),
    titleLarge: appliedText.titleLarge?.copyWith(
      fontSize: tokenTypography?.titleSize ?? 21,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
    ),
    titleMedium: appliedText.titleMedium?.copyWith(
      fontSize: tokenTypography?.subtitleSize ?? 16,
      fontWeight: FontWeight.w600,
    ),
    titleSmall: appliedText.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    bodyMedium: appliedText.bodyMedium?.copyWith(
      fontSize: tokenTypography?.bodySize,
      height: 1.45,
    ),
    bodySmall: appliedText.bodySmall?.copyWith(
      fontSize: tokenTypography?.captionSize,
      height: 1.4,
      color: colors.onSurfaceVariant,
    ),
    labelLarge: appliedText.labelLarge?.copyWith(
      fontSize: tokenTypography?.labelSize,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    ),
  );
  final text = _scaleTextTheme(
    _applyTypographyWeights(styledText, tokenTypography),
    textScale,
  );
  final radius = componentRadius(shapes.button, buttonStyle);
  final componentImages = LedgerComponentImages(
    paths: componentImagePaths,
    bytes: componentImageBytes,
  );
  final buttonImage = componentImages.providerFor(ThemeComponentKind.button);
  Widget buttonBackground(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) {
    if (buttonImage == null) return child ?? const SizedBox.shrink();
    return ClipRRect(
      borderRadius: radius,
      child: Opacity(
        opacity: (buttonStyle?.opacity ?? 1).clamp(0, 1),
        child: Image(
          image: buttonImage,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
        ),
      ),
    );
  }

  // 未激活的输入框保留一圈浅灰描边：没有边框时看不出这里能输入。
  // 主题显式给了输入框描边就沿用主题值。
  final inputBorder = OutlineInputBorder(
    borderRadius: componentRadius(shapes.input, inputStyle),
    borderSide:
        componentSide(inputStyle) ?? BorderSide(color: colors.outlineVariant),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    typography: materialTypography,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback ?? const ['sans-serif'],
    extensions: [
      shapes,
      effects,
      LedgerTrayGlass(trayGlass, explicit: tokens?.trayGlass != null),
      LedgerTypeScale(scale: textScale),
      colorRoles,
      LedgerBudgetBarColors.from(tokens?.budgetBar, dark: dark),
      LedgerBrandColors.from(tokens?.brand),
      LedgerComponents.from(components),
      LedgerMotif.from(
        tokens?.background,
        imagePath: backgroundImagePath,
        imageBytes: backgroundImageBytes,
        imageRevision: tokens?.version ?? 0,
      ),
      LedgerComponentStyles(styles: componentStyles),
      componentImages,
      spacing,
    ],
    colorScheme: colors,
    scaffoldBackgroundColor:
        backgroundImagePath != null || backgroundImageBytes != null
        ? Colors.transparent
        : tokens?.background?.color == null
        ? colors.surface
        : Color(tokens!.background!.color!),
    visualDensity: VisualDensity(
      horizontal: ((spacing.scale - 1) * 4).clamp(-2.0, 2.0),
      vertical: ((spacing.scale - 1) * 4).clamp(-2.0, 2.0),
    ),
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: components.appBarCenterTitle,
      backgroundColor: appBarStyle?.background == null
          ? effects.surface(colors.surface)
          : withOpacity(Color(appBarStyle!.background!), appBarStyle.opacity),
      foregroundColor: appBarStyle?.foreground == null
          ? colors.onSurface
          : Color(appBarStyle!.foreground!),
      toolbarHeight: appBarStyle?.height,
      titleTextStyle: componentTextStyle(text.titleLarge, appBarStyle),
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      elevation: effects.hasShadow ? 2 : 0,
      shadowColor: colors.shadow.withValues(alpha: effects.shadowOpacity),
      margin: EdgeInsets.zero,
      color: cardStyle?.background == null
          ? effects.surface(
              dark ? colors.surfaceContainerLow : colors.surfaceContainerLowest,
            )
          : withOpacity(Color(cardStyle!.background!), cardStyle.opacity),
      surfaceTintColor: Colors.transparent,
      // iOS 分组卡是连续曲率圆角；药丸仍单独走 StadiumBorder。
      shape: RoundedSuperellipseBorder(
        borderRadius: componentRadius(shapes.card, cardStyle),
        side: componentSide(cardStyle) ?? BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
    ),
    dividerTheme: DividerThemeData(color: colors.outlineVariant, thickness: 1),
    listTileTheme: ListTileThemeData(
      tileColor: listTileStyle?.background == null
          ? null
          : withOpacity(
              Color(listTileStyle!.background!),
              listTileStyle.opacity,
            ),
      iconColor: listTileStyle?.foreground == null
          ? colors.onSurfaceVariant
          : Color(listTileStyle!.foreground!),
      textColor: listTileStyle?.foreground == null
          ? colors.onSurface
          : Color(listTileStyle!.foreground!),
      contentPadding: EdgeInsets.symmetric(
        horizontal: listTileStyle?.paddingX ?? 16,
        vertical: listTileStyle?.paddingY ?? 4,
      ),
      minVerticalPadding: 12,
      shape: RoundedRectangleBorder(
        borderRadius: componentRadius(shapes.tile, listTileStyle),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: inputStyle?.background == null
          ? effects.surface(
              dark ? colors.surfaceContainer : colors.surfaceContainerLowest,
            )
          : withOpacity(Color(inputStyle!.background!), inputStyle.opacity),
      contentPadding: EdgeInsets.symmetric(
        horizontal: inputStyle?.paddingX ?? 16,
        vertical: inputStyle?.paddingY ?? 15,
      ),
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
      style:
          FilledButton.styleFrom(
            minimumSize: Size(
              48,
              buttonStyle?.height ?? components.buttonMinHeight,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: buttonStyle?.paddingX ?? components.buttonPaddingX,
              vertical: buttonStyle?.paddingY ?? components.buttonPaddingY,
            ),
            backgroundColor: buttonStyle?.background == null
                ? withOpacity(colorRoles.theme, buttonStyle?.opacity)
                : withOpacity(
                    Color(buttonStyle!.background!),
                    buttonStyle.opacity,
                  ),
            foregroundColor: buttonStyle?.foreground == null
                ? (buttonStyle?.background == null ? colorRoles.onTheme : null)
                : Color(buttonStyle!.foreground!),
            side: componentSide(buttonStyle),
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: componentTextStyle(text.labelLarge, buttonStyle),
          ).copyWith(
            backgroundBuilder: buttonImage == null ? null : buttonBackground,
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style:
          OutlinedButton.styleFrom(
            minimumSize: Size(
              48,
              buttonStyle?.height ?? components.buttonMinHeight,
            ),
            padding:
                buttonStyle?.paddingX == null && buttonStyle?.paddingY == null
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
                : EdgeInsets.symmetric(
                    horizontal: buttonStyle?.paddingX ?? 16,
                    vertical: buttonStyle?.paddingY ?? 12,
                  ),
            foregroundColor: buttonStyle?.foreground == null
                ? null
                : Color(buttonStyle!.foreground!),
            side:
                componentSide(buttonStyle) ??
                BorderSide(color: colors.outlineVariant),
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: componentTextStyle(text.labelLarge, buttonStyle),
          ).copyWith(
            backgroundBuilder: buttonImage == null ? null : buttonBackground,
          ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: Size(44, buttonStyle?.height ?? 44),
        foregroundColor: buttonStyle?.foreground == null
            ? null
            : Color(buttonStyle!.foreground!),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: componentTextStyle(text.labelLarge, buttonStyle),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      elevation: 3,
      highlightElevation: 5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shapes.fab),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: chipStyle?.background == null
          ? Colors.transparent
          : withOpacity(Color(chipStyle!.background!), chipStyle.opacity),
      selectedColor: colors.primaryContainer,
      checkmarkColor: colors.primary,
      side:
          componentSide(chipStyle) ?? BorderSide(color: colors.outlineVariant),
      shape: RoundedRectangleBorder(
        borderRadius: componentRadius(shapes.chip, chipStyle),
      ),
      labelStyle: componentTextStyle(text.labelMedium, chipStyle),
      padding: EdgeInsets.symmetric(
        horizontal: chipStyle?.paddingX ?? 10,
        vertical: chipStyle?.paddingY ?? 8,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      // TabBar 挂在 AppBar 上，背景是 surface 而不是 primary；
      // 选中态用主色，避免白字落在浅色背景上。
      labelColor: colors.primary,
      unselectedLabelColor: colors.onSurfaceVariant,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelLarge,
    ),
    popupMenuTheme: PopupMenuThemeData(
      // 所有弹层菜单（含 LedgerPopupMenu）统一圆角、底色与投影；
      // 弹出位置默认贴控件下方，高度由组件约束。
      color: effects.surface(
        dark ? colors.surfaceContainerLow : colors.surfaceContainerLowest,
      ),
      elevation: 4,
      shadowColor: colors.shadow.withValues(
        alpha: effects.shadowOpacity > 0 ? effects.shadowOpacity : 0.18,
      ),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kLedgerMenuRadius),
      ),
      position: PopupMenuPosition.under,
      labelTextStyle: WidgetStatePropertyAll(text.bodyMedium),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dialogStyle?.background == null
          ? effects.surface(
              dark ? colors.surfaceContainerLow : colors.surfaceContainerLowest,
            )
          : withOpacity(Color(dialogStyle!.background!), dialogStyle.opacity),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: componentRadius(shapes.dialog, dialogStyle),
        side: componentSide(dialogStyle) ?? BorderSide.none,
      ),
      titleTextStyle: componentTextStyle(text.titleLarge, dialogStyle),
      contentTextStyle: componentTextStyle(text.bodyMedium, dialogStyle),
      actionsPadding: EdgeInsets.fromLTRB(
        dialogStyle?.paddingX ?? 20,
        8,
        dialogStyle?.paddingX ?? 20,
        dialogStyle?.paddingY ?? 20,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: sheetStyle?.background == null
          ? effects.surface(dark ? colors.surfaceContainerLow : colors.surface)
          : withOpacity(Color(sheetStyle!.background!), sheetStyle.opacity),
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: sheetStyle?.background == null
          ? effects.surface(dark ? colors.surfaceContainerLow : colors.surface)
          : withOpacity(Color(sheetStyle!.background!), sheetStyle.opacity),
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(
            sheetStyle?.radius == null
                ? shapes.sheet
                : sheetStyle!.radius! * shapeScale,
          ),
        ),
        side: componentSide(sheetStyle) ?? BorderSide.none,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors.inverseSurface,
      contentTextStyle: text.bodyMedium?.copyWith(
        color: colors.onInverseSurface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shapes.snackbar),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.primary,
      linearTrackColor: colors.primaryContainer,
    ),
    pageTransitionsTheme:
        components.pageTransitions == ThemePageTransitions.cupertino
        ? const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: CupertinoPageTransitionsBuilder(),
              TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            },
          )
        : const PageTransitionsTheme(
            builders: {
              // Flutter 3.50 的 Android 默认转场会在新旧路由之间铺一层
              // surface 色。透明后仍保留预测返回，同时让全局背景持续可见。
              TargetPlatform.android: PredictiveBackPageTransitionsBuilder(
                fallbackColor: Colors.transparent,
              ),
              TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
              TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
              TargetPlatform.windows: ZoomPageTransitionsBuilder(
                backgroundColor: Colors.transparent,
              ),
              TargetPlatform.linux: ZoomPageTransitionsBuilder(
                backgroundColor: Colors.transparent,
              ),
            },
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
  );
}

ColorScheme _schemeFromPalette(ThemePalette palette, Brightness brightness) {
  Color? color(int? value) => value == null ? null : Color(value);
  return ColorScheme.fromSeed(
    seedColor: Color(palette.seed),
    brightness: brightness,
    // 黑白 / 灰度背景图的种子色没有彩色倾向，用单色方案才能算出灰阶的
    // 表面与按钮；交给默认的 tonalSpot 会凭空得到一个青色或橄榄色强调色。
    dynamicSchemeVariant: isChromaticColor(palette.seed)
        ? DynamicSchemeVariant.tonalSpot
        : DynamicSchemeVariant.monochrome,
  ).copyWith(
    primary: color(palette.primary),
    onPrimary: color(palette.onPrimary),
    primaryContainer: color(palette.primaryContainer),
    onPrimaryContainer: color(palette.onPrimaryContainer),
    secondary: color(palette.secondary),
    onSecondary: color(palette.onSecondary),
    secondaryContainer: color(palette.secondaryContainer),
    onSecondaryContainer: color(palette.onSecondaryContainer),
    tertiary: color(palette.tertiary),
    onTertiary: color(palette.onTertiary),
    tertiaryContainer: color(palette.tertiaryContainer),
    onTertiaryContainer: color(palette.onTertiaryContainer),
    error: color(palette.error),
    onError: color(palette.onError),
    errorContainer: color(palette.errorContainer),
    onErrorContainer: color(palette.onErrorContainer),
    surface: color(palette.surface),
    onSurface: color(palette.onSurface),
    onSurfaceVariant: color(palette.onSurfaceVariant),
    surfaceDim: color(palette.surfaceDim),
    surfaceBright: color(palette.surfaceBright),
    surfaceContainerLowest: color(palette.surfaceContainerLowest),
    surfaceContainerLow: color(palette.surfaceContainerLow),
    surfaceContainer: color(palette.surfaceContainer),
    surfaceContainerHigh: color(palette.surfaceContainerHigh),
    surfaceContainerHighest: color(palette.surfaceContainerHighest),
    outline: color(palette.outline),
    outlineVariant: color(palette.outlineVariant),
    inverseSurface: color(palette.inverseSurface),
    onInverseSurface: color(palette.onInverseSurface),
    inversePrimary: color(palette.inversePrimary),
    shadow: color(palette.shadow),
    scrim: color(palette.scrim),
    surfaceTint: Colors.transparent,
  );
}

TextTheme _applyTypographyWeights(TextTheme text, ThemeTypography? typography) {
  if (typography == null) return text;
  TextStyle? weight(TextStyle? style, int? value) {
    if (style == null || value == null) return style;
    return style.copyWith(fontWeight: FontWeight.values[value ~/ 100 - 1]);
  }

  return text.copyWith(
    displayLarge: weight(text.displayLarge, typography.displayWeight),
    displayMedium: weight(text.displayMedium, typography.displayWeight),
    displaySmall: weight(text.displaySmall, typography.displayWeight),
    headlineLarge: weight(text.headlineLarge, typography.headlineWeight),
    headlineMedium: weight(text.headlineMedium, typography.headlineWeight),
    headlineSmall: weight(text.headlineSmall, typography.headlineWeight),
    titleLarge: weight(text.titleLarge, typography.titleWeight),
    titleMedium: weight(text.titleMedium, typography.titleWeight),
    titleSmall: weight(text.titleSmall, typography.titleWeight),
    bodyLarge: weight(text.bodyLarge, typography.bodyWeight),
    bodyMedium: weight(text.bodyMedium, typography.bodyWeight),
    bodySmall: weight(text.bodySmall, typography.bodyWeight),
    labelLarge: weight(text.labelLarge, typography.labelWeight),
    labelMedium: weight(text.labelMedium, typography.labelWeight),
    labelSmall: weight(text.labelSmall, typography.labelWeight),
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

/// 圆角 token 的运行时视图。数值已经乘过全局 `scale`。
@immutable
final class LedgerShapes extends ThemeExtension<LedgerShapes> {
  const LedgerShapes({
    required this.scale,
    required this.button,
    required this.card,
    required this.dialog,
    required this.sheet,
    required this.input,
    required this.tile,
    required this.chip,
    required this.navigation,
    required this.snackbar,
    required this.fab,
    required this.panel,
    required this.small,
  });

  const LedgerShapes.fallback()
    : scale = 1,
      button = 12,
      card = 20,
      dialog = 24,
      sheet = 28,
      input = 12,
      tile = 16,
      chip = 12,
      navigation = 28,
      snackbar = 14,
      fab = 28,
      panel = 24,
      small = 6;

  factory LedgerShapes.from(ThemeShape shape) {
    final scale = shape.scale;
    return LedgerShapes(
      scale: scale,
      button: shape.buttonRadius * scale,
      card: shape.cardRadius * scale,
      dialog: shape.dialogRadius * scale,
      sheet: shape.sheetRadius * scale,
      input: shape.inputRadius * scale,
      tile: shape.tileRadius * scale,
      chip: shape.chipRadius * scale,
      navigation: shape.navigationRadius * scale,
      snackbar: shape.snackbarRadius * scale,
      fab: shape.fabRadius * scale,
      panel: shape.panelRadius * scale,
      small: shape.smallRadius * scale,
    );
  }

  final double scale;
  final double button;
  final double card;
  final double dialog;
  final double sheet;
  final double input;
  final double tile;
  final double chip;
  final double navigation;
  final double snackbar;
  final double fab;
  final double panel;
  final double small;

  BorderRadius circular(double base) => BorderRadius.circular(base * scale);

  /// 已经是最终像素值的圆角，不再乘 scale。
  BorderRadius exact(double value) => BorderRadius.circular(value);

  BorderRadius get buttonRadius => BorderRadius.circular(button);

  BorderRadius get cardRadius => BorderRadius.circular(card);

  BorderRadius get dialogRadius => BorderRadius.circular(dialog);

  BorderRadius get sheetRadius =>
      BorderRadius.vertical(top: Radius.circular(sheet));

  BorderRadius get inputRadius => BorderRadius.circular(input);

  BorderRadius get tileRadius => BorderRadius.circular(tile);

  BorderRadius get chipRadius => BorderRadius.circular(chip);

  BorderRadius get navigationRadius => BorderRadius.circular(navigation);

  BorderRadius get snackbarRadius => BorderRadius.circular(snackbar);

  BorderRadius get fabRadius => BorderRadius.circular(fab);

  BorderRadius get panelRadius => BorderRadius.circular(panel);

  BorderRadius get smallRadius => BorderRadius.circular(small);

  @override
  LedgerShapes copyWith({
    double? scale,
    double? button,
    double? card,
    double? dialog,
    double? sheet,
    double? input,
    double? tile,
    double? chip,
    double? navigation,
    double? snackbar,
    double? fab,
    double? panel,
    double? small,
  }) => LedgerShapes(
    scale: scale ?? this.scale,
    button: button ?? this.button,
    card: card ?? this.card,
    dialog: dialog ?? this.dialog,
    sheet: sheet ?? this.sheet,
    input: input ?? this.input,
    tile: tile ?? this.tile,
    chip: chip ?? this.chip,
    navigation: navigation ?? this.navigation,
    snackbar: snackbar ?? this.snackbar,
    fab: fab ?? this.fab,
    panel: panel ?? this.panel,
    small: small ?? this.small,
  );

  @override
  LedgerShapes lerp(covariant LedgerShapes? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 透明度、阴影与毛玻璃参数。
@immutable
final class LedgerEffects extends ThemeExtension<LedgerEffects> {
  const LedgerEffects({
    this.surfaceOpacity = 1,
    this.blurSigma = 0,
    this.shadowOpacity = 0,
    this.shadowBlur = 0,
    this.shadowOffsetY = 0,
    this.navigationSurfaceOpacity = 1,
    this.navigationBlurSigma = 0,
  });

  const LedgerEffects.fallback() : this();

  factory LedgerEffects.from(ThemeEffects effects) => LedgerEffects(
    surfaceOpacity: effects.surfaceOpacity,
    blurSigma: effects.blurSigma,
    shadowOpacity: effects.shadowOpacity,
    shadowBlur: effects.shadowBlur,
    shadowOffsetY: effects.shadowOffsetY,
    navigationSurfaceOpacity:
        effects.navigationSurfaceOpacity ?? effects.surfaceOpacity,
    navigationBlurSigma: effects.navigationBlurSigma ?? effects.blurSigma,
  );

  @override
  LedgerEffects copyWith({
    double? surfaceOpacity,
    double? blurSigma,
    double? shadowOpacity,
    double? shadowBlur,
    double? shadowOffsetY,
    double? navigationSurfaceOpacity,
    double? navigationBlurSigma,
  }) => LedgerEffects(
    surfaceOpacity: surfaceOpacity ?? this.surfaceOpacity,
    blurSigma: blurSigma ?? this.blurSigma,
    shadowOpacity: shadowOpacity ?? this.shadowOpacity,
    shadowBlur: shadowBlur ?? this.shadowBlur,
    shadowOffsetY: shadowOffsetY ?? this.shadowOffsetY,
    navigationSurfaceOpacity:
        navigationSurfaceOpacity ?? this.navigationSurfaceOpacity,
    navigationBlurSigma: navigationBlurSigma ?? this.navigationBlurSigma,
  );

  @override
  LedgerEffects lerp(covariant LedgerEffects? other, double t) =>
      t < 0.5 || other == null ? this : other;

  final double surfaceOpacity;
  final double blurSigma;
  final double shadowOpacity;
  final double shadowBlur;
  final double shadowOffsetY;
  final double navigationSurfaceOpacity;
  final double navigationBlurSigma;

  bool get hasBlur => blurSigma > 0;

  bool get hasNavigationBlur => navigationBlurSigma > 0;

  bool get hasShadow => shadowOpacity > 0 && shadowBlur > 0;

  Color surface(Color color) => surfaceWith(color, surfaceOpacity);

  Color navigationSurface(Color color) =>
      surfaceWith(color, navigationSurfaceOpacity);

  Color surfaceWith(Color color, double opacity) =>
      opacity >= 1 ? color : color.withValues(alpha: color.a * opacity);

  List<BoxShadow> shadows(Color color) => hasShadow
      ? [
          BoxShadow(
            color: color.withValues(alpha: shadowOpacity),
            blurRadius: shadowBlur,
            offset: Offset(0, shadowOffsetY),
          ),
        ]
      : const [];
}

/// 主题包声明的托盘光学参数；用户偏好只选择常规或液态玻璃。
@immutable
final class LedgerTrayGlass extends ThemeExtension<LedgerTrayGlass> {
  const LedgerTrayGlass(this.trayGlass, {this.explicit = false});

  final ThemeTrayGlass trayGlass;
  final bool explicit;

  @override
  LedgerTrayGlass copyWith({ThemeTrayGlass? trayGlass, bool? explicit}) =>
      LedgerTrayGlass(
        trayGlass ?? this.trayGlass,
        explicit: explicit ?? this.explicit,
      );

  @override
  LedgerTrayGlass lerp(covariant LedgerTrayGlass? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 背景装饰的运行时视图。motif 已编译进应用，主题只负责选择与透明度。
@immutable
final class LedgerMotif extends ThemeExtension<LedgerMotif> {
  const LedgerMotif({
    this.motif = ThemeMotif.none,
    this.opacity = 1,
    this.blur = 0,
    this.baseColor,
    this.accentColor,
    this.gradientStrength = 1,
    this.imagePath,
    this.imageBytes,
    this.imageRevision = 0,
    this.imageFit = ThemeImageFit.cover,
    this.imageOpacity = 1,
    this.scrim,
    this.scrimOpacity = 0.45,
  });

  const LedgerMotif.fallback() : this();

  factory LedgerMotif.from(
    ThemeBackground? background, {
    String? imagePath,
    Uint8List? imageBytes,
    int imageRevision = 0,
  }) => LedgerMotif(
    motif: background?.motif ?? ThemeMotif.none,
    opacity: background?.opacity ?? 1,
    blur: background?.blur ?? 0,
    baseColor: background?.color == null ? null : Color(background!.color!),
    accentColor: background?.accent == null ? null : Color(background!.accent!),
    gradientStrength: background?.gradientStrength ?? 1,
    imagePath: imagePath,
    imageBytes: imageBytes,
    imageRevision: imageRevision,
    imageFit: background?.imageFit ?? ThemeImageFit.cover,
    imageOpacity: background?.imageOpacity ?? 1,
    scrim: background?.scrim == null ? null : Color(background!.scrim!),
    scrimOpacity: background?.scrimOpacity ?? 0.45,
  );

  final ThemeMotif motif;
  final double opacity;
  final double blur;
  final Color? baseColor;
  final Color? accentColor;
  final double gradientStrength;
  final String? imagePath;
  final Uint8List? imageBytes;
  final int imageRevision;
  final ThemeImageFit imageFit;
  final double imageOpacity;
  final Color? scrim;
  final double scrimOpacity;

  bool get isDeepWhale => motif == ThemeMotif.deepWhale && opacity > 0;

  bool get hasCustomBackground => baseColor != null || accentColor != null;

  bool get hasImage => imageBytes != null || imagePath != null;

  @override
  LedgerMotif copyWith({
    ThemeMotif? motif,
    double? opacity,
    double? blur,
    Color? baseColor,
    Color? accentColor,
    double? gradientStrength,
    String? imagePath,
    Uint8List? imageBytes,
    int? imageRevision,
    ThemeImageFit? imageFit,
    double? imageOpacity,
    Color? scrim,
    double? scrimOpacity,
    bool clearBaseColor = false,
    bool clearAccentColor = false,
    bool clearImagePath = false,
    bool clearImageBytes = false,
    bool clearScrim = false,
  }) => LedgerMotif(
    motif: motif ?? this.motif,
    opacity: opacity ?? this.opacity,
    blur: blur ?? this.blur,
    baseColor: clearBaseColor ? null : baseColor ?? this.baseColor,
    accentColor: clearAccentColor ? null : accentColor ?? this.accentColor,
    gradientStrength: gradientStrength ?? this.gradientStrength,
    imagePath: clearImagePath ? null : imagePath ?? this.imagePath,
    imageBytes: clearImageBytes ? null : imageBytes ?? this.imageBytes,
    imageRevision: imageRevision ?? this.imageRevision,
    imageFit: imageFit ?? this.imageFit,
    imageOpacity: imageOpacity ?? this.imageOpacity,
    scrim: clearScrim ? null : scrim ?? this.scrim,
    scrimOpacity: scrimOpacity ?? this.scrimOpacity,
  );

  @override
  LedgerMotif lerp(covariant LedgerMotif? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 当前亮度的逐组件覆盖；自定义控件通过它读取主题包里的组件外观。
@immutable
final class LedgerComponentStyles
    extends ThemeExtension<LedgerComponentStyles> {
  const LedgerComponentStyles({
    this.styles = const <ThemeComponentKind, ThemeComponentStyle>{},
  });

  final Map<ThemeComponentKind, ThemeComponentStyle> styles;

  ThemeComponentStyle? operator [](ThemeComponentKind kind) => styles[kind];

  @override
  LedgerComponentStyles copyWith({
    Map<ThemeComponentKind, ThemeComponentStyle>? styles,
  }) => LedgerComponentStyles(styles: styles ?? this.styles);

  @override
  LedgerComponentStyles lerp(
    covariant LedgerComponentStyles? other,
    double t,
  ) => t < 0.5 || other == null ? this : other;
}

/// 组件背景图：编辑器里用内存字节，启动后从主题包文件读取。
@immutable
final class LedgerComponentImages
    extends ThemeExtension<LedgerComponentImages> {
  const LedgerComponentImages({this.paths = const {}, this.bytes = const {}});

  final Map<ThemeComponentKind, String> paths;
  final Map<ThemeComponentKind, Uint8List> bytes;

  ImageProvider? providerFor(ThemeComponentKind kind) {
    final data = bytes[kind];
    if (data != null) return MemoryImage(data);
    final path = paths[kind];
    if (path != null) return FileImage(File(path));
    // 旧主题只有 card / listTile 图；拆分后的类别沿用旧图，
    // 用户给新类别单独选图后才会覆盖。
    final fallback = switch (kind) {
      ThemeComponentKind.reportCard ||
      ThemeComponentKind.accountRow => ThemeComponentKind.card,
      ThemeComponentKind.txnRow => ThemeComponentKind.listTile,
      _ => null,
    };
    if (fallback == null) return null;
    final fallbackBytes = bytes[fallback];
    if (fallbackBytes != null) return MemoryImage(fallbackBytes);
    final fallbackPath = paths[fallback];
    return fallbackPath == null ? null : FileImage(File(fallbackPath));
  }

  @override
  LedgerComponentImages copyWith({
    Map<ThemeComponentKind, String>? paths,
    Map<ThemeComponentKind, Uint8List>? bytes,
  }) => LedgerComponentImages(
    paths: paths ?? this.paths,
    bytes: bytes ?? this.bytes,
  );

  @override
  LedgerComponentImages lerp(
    covariant LedgerComponentImages? other,
    double t,
  ) => t < 0.5 || other == null ? this : other;
}

/// 固定字号的运行时缩放系数；只在 UI 明确写死数值时使用。
@immutable
final class LedgerTypeScale extends ThemeExtension<LedgerTypeScale> {
  const LedgerTypeScale({this.scale = 1});

  final double scale;

  double call(double size) => size * scale;

  @override
  LedgerTypeScale copyWith({double? scale}) =>
      LedgerTypeScale(scale: scale ?? this.scale);

  @override
  LedgerTypeScale lerp(covariant LedgerTypeScale? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 间距 token 的运行时视图：具体间距已经乘过全局 scale。
@immutable
final class LedgerSpacing extends ThemeExtension<LedgerSpacing> {
  const LedgerSpacing({
    required this.pagePadding,
    required this.sectionGap,
    required this.cardPadding,
    required this.itemGap,
    required this.scale,
    required this.cardMaxWidth,
  });

  const LedgerSpacing.fallback()
    : pagePadding = 20,
      sectionGap = 24,
      cardPadding = 16,
      itemGap = 12,
      scale = 1,
      cardMaxWidth = 0;

  factory LedgerSpacing.from(ThemeSpacing spacing) => LedgerSpacing(
    pagePadding: spacing.pagePadding * spacing.scale,
    sectionGap: spacing.sectionGap * spacing.scale,
    cardPadding: spacing.cardPadding * spacing.scale,
    itemGap: spacing.itemGap * spacing.scale,
    scale: spacing.scale,
    cardMaxWidth: spacing.cardMaxWidth,
  );

  final double pagePadding;
  final double sectionGap;
  final double cardPadding;
  final double itemGap;
  final double scale;
  final double cardMaxWidth;

  @override
  LedgerSpacing copyWith({
    double? pagePadding,
    double? sectionGap,
    double? cardPadding,
    double? itemGap,
    double? scale,
    double? cardMaxWidth,
  }) => LedgerSpacing(
    pagePadding: pagePadding ?? this.pagePadding,
    sectionGap: sectionGap ?? this.sectionGap,
    cardPadding: cardPadding ?? this.cardPadding,
    itemGap: itemGap ?? this.itemGap,
    scale: scale ?? this.scale,
    cardMaxWidth: cardMaxWidth ?? this.cardMaxWidth,
  );

  @override
  LedgerSpacing lerp(covariant LedgerSpacing? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 组件形态 token 的运行时视图：控件风格决定开关与分段控件用哪套原生实现。
@immutable
final class LedgerComponents extends ThemeExtension<LedgerComponents> {
  const LedgerComponents({this.controlStyle = ThemeControlStyle.material});

  const LedgerComponents.fallback() : this();

  factory LedgerComponents.from(ThemeComponents components) =>
      LedgerComponents(controlStyle: components.controlStyle);

  final ThemeControlStyle controlStyle;

  bool get usesCupertinoControls => controlStyle == ThemeControlStyle.cupertino;

  @override
  LedgerComponents copyWith({ThemeControlStyle? controlStyle}) =>
      LedgerComponents(controlStyle: controlStyle ?? this.controlStyle);

  @override
  LedgerComponents lerp(covariant LedgerComponents? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 平台品牌色。缺省时使用内置识别色，主题包可以逐项覆盖。
@immutable
final class LedgerBrandColors extends ThemeExtension<LedgerBrandColors> {
  const LedgerBrandColors({
    required this.wechat,
    required this.alipay,
    required this.jd,
    required this.meituan,
    required this.douyin,
  });

  const LedgerBrandColors.fallback()
    : wechat = BrandColors.wechat,
      alipay = BrandColors.alipay,
      jd = BrandColors.jd,
      meituan = BrandColors.meituan,
      douyin = BrandColors.douyin;

  factory LedgerBrandColors.from(ThemeBrandColors? brand) {
    Color pick(int? value, Color fallback) =>
        value == null ? fallback : Color(value);
    return LedgerBrandColors(
      wechat: pick(brand?.wechat, BrandColors.wechat),
      alipay: pick(brand?.alipay, BrandColors.alipay),
      jd: pick(brand?.jd, BrandColors.jd),
      meituan: pick(brand?.meituan, BrandColors.meituan),
      douyin: pick(brand?.douyin, BrandColors.douyin),
    );
  }

  final Color wechat;
  final Color alipay;
  final Color jd;
  final Color meituan;
  final Color douyin;

  @override
  LedgerBrandColors copyWith({
    Color? wechat,
    Color? alipay,
    Color? jd,
    Color? meituan,
    Color? douyin,
  }) => LedgerBrandColors(
    wechat: wechat ?? this.wechat,
    alipay: alipay ?? this.alipay,
    jd: jd ?? this.jd,
    meituan: meituan ?? this.meituan,
    douyin: douyin ?? this.douyin,
  );

  @override
  LedgerBrandColors lerp(covariant LedgerBrandColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// 主题色与重点色的语义边界。
///
/// [theme] 是用户选定的主题种子色，可直接作为主卡片与主按钮底色；
/// 重点色仍是 Material 色板生成的 `ColorScheme.primary`，
/// 用于选中态、开关和状态强调。
@immutable
final class LedgerColorRoles extends ThemeExtension<LedgerColorRoles> {
  const LedgerColorRoles({required this.theme, required this.onTheme});

  const LedgerColorRoles.fallback()
    : theme = LedgerColors.green,
      onTheme = Colors.white;

  final Color theme;
  final Color onTheme;

  @override
  LedgerColorRoles copyWith({Color? theme, Color? onTheme}) => LedgerColorRoles(
    theme: theme ?? this.theme,
    onTheme: onTheme ?? this.onTheme,
  );

  @override
  LedgerColorRoles lerp(covariant LedgerColorRoles? other, double t) {
    if (other == null) return this;
    return LedgerColorRoles(
      theme: Color.lerp(theme, other.theme, t)!,
      onTheme: Color.lerp(onTheme, other.onTheme, t)!,
    );
  }
}

/// 预算节奏条四段配色：固定已用 / 固定剩余 / 占用缓冲 / 缓冲剩余。
/// 主题 JSON 的 `budgetBar` 段可逐项覆盖，缺省段回落到亮 / 暗内置配色。
final class LedgerBudgetBarColors
    extends ThemeExtension<LedgerBudgetBarColors> {
  const LedgerBudgetBarColors({
    required this.spentFixed,
    required this.leftFixed,
    required this.spentBuffer,
    required this.leftBuffer,
  });

  factory LedgerBudgetBarColors.light() => const LedgerBudgetBarColors(
    spentFixed: Color(0xFF3B82C4),
    leftFixed: Color(0xFFE8ECEF),
    spentBuffer: Color(0xFFD9A441),
    leftBuffer: Color(0xFF4C9A6A),
  );

  factory LedgerBudgetBarColors.dark() => const LedgerBudgetBarColors(
    spentFixed: Color(0xFF6FA8D8),
    leftFixed: Color(0xFF333B40),
    spentBuffer: Color(0xFFE0B85C),
    leftBuffer: Color(0xFF6FBF8B),
  );

  factory LedgerBudgetBarColors.from(
    ThemeBudgetBar? tokens, {
    required bool dark,
  }) {
    final fallback = dark
        ? LedgerBudgetBarColors.dark()
        : LedgerBudgetBarColors.light();
    if (tokens == null) return fallback;
    return LedgerBudgetBarColors(
      spentFixed: tokens.spentFixed == null
          ? fallback.spentFixed
          : Color(tokens.spentFixed!),
      leftFixed: tokens.leftFixed == null
          ? fallback.leftFixed
          : Color(tokens.leftFixed!),
      spentBuffer: tokens.spentBuffer == null
          ? fallback.spentBuffer
          : Color(tokens.spentBuffer!),
      leftBuffer: tokens.leftBuffer == null
          ? fallback.leftBuffer
          : Color(tokens.leftBuffer!),
    );
  }

  final Color spentFixed;
  final Color leftFixed;
  final Color spentBuffer;
  final Color leftBuffer;

  @override
  LedgerBudgetBarColors copyWith({
    Color? spentFixed,
    Color? leftFixed,
    Color? spentBuffer,
    Color? leftBuffer,
  }) => LedgerBudgetBarColors(
    spentFixed: spentFixed ?? this.spentFixed,
    leftFixed: leftFixed ?? this.leftFixed,
    spentBuffer: spentBuffer ?? this.spentBuffer,
    leftBuffer: leftBuffer ?? this.leftBuffer,
  );

  @override
  LedgerBudgetBarColors lerp(covariant LedgerBudgetBarColors? other, double t) {
    if (other == null) return this;
    return LedgerBudgetBarColors(
      spentFixed: Color.lerp(spentFixed, other.spentFixed, t)!,
      leftFixed: Color.lerp(leftFixed, other.leftFixed, t)!,
      spentBuffer: Color.lerp(spentBuffer, other.spentBuffer, t)!,
      leftBuffer: Color.lerp(leftBuffer, other.leftBuffer, t)!,
    );
  }
}

extension LedgerThemeContext on BuildContext {
  LedgerColorRoles get ledgerColorRoles =>
      Theme.of(this).extension<LedgerColorRoles>() ??
      const LedgerColorRoles.fallback();

  LedgerShapes get ledgerShapes =>
      Theme.of(this).extension<LedgerShapes>() ?? const LedgerShapes.fallback();

  LedgerBudgetBarColors get ledgerBudgetBarColors =>
      Theme.of(this).extension<LedgerBudgetBarColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? LedgerBudgetBarColors.dark()
          : LedgerBudgetBarColors.light());

  LedgerEffects get ledgerEffects =>
      Theme.of(this).extension<LedgerEffects>() ??
      const LedgerEffects.fallback();

  LedgerTrayGlass get ledgerTrayGlass =>
      Theme.of(this).extension<LedgerTrayGlass>() ??
      const LedgerTrayGlass(ThemeTrayGlass());

  LedgerBrandColors get ledgerBrands =>
      Theme.of(this).extension<LedgerBrandColors>() ??
      const LedgerBrandColors.fallback();

  LedgerComponents get ledgerComponents =>
      Theme.of(this).extension<LedgerComponents>() ??
      const LedgerComponents.fallback();

  LedgerMotif get ledgerMotif =>
      Theme.of(this).extension<LedgerMotif>() ?? const LedgerMotif.fallback();

  LedgerComponentStyles get ledgerComponentStyles =>
      Theme.of(this).extension<LedgerComponentStyles>() ??
      const LedgerComponentStyles();

  ThemeComponentStyle? ledgerComponentStyle(ThemeComponentKind kind) =>
      ledgerComponentStyles[kind];

  LedgerComponentImages get ledgerComponentImages =>
      Theme.of(this).extension<LedgerComponentImages>() ??
      const LedgerComponentImages();

  ImageProvider? ledgerComponentImage(ThemeComponentKind kind) =>
      ledgerComponentImages.providerFor(kind);

  LedgerSpacing get ledgerSpacing =>
      Theme.of(this).extension<LedgerSpacing>() ??
      const LedgerSpacing.fallback();

  double ledgerType(double size) =>
      Theme.of(this).extension<LedgerTypeScale>()?.call(size) ?? size;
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
  FontWeight? weight,
}) {
  final style = Theme.of(context).textTheme.headlineMedium;
  final money = context.ledgerComponentStyle(ThemeComponentKind.money);
  final resolvedSize = size ?? money?.fontSize;
  final resolvedWeight =
      weight ??
      (money?.fontWeight == null
          ? null
          : FontWeight.values[money!.fontWeight! ~/ 100 - 1]);
  return (style ?? const TextStyle()).copyWith(
    fontSize: resolvedSize == null ? null : context.ledgerType(resolvedSize),
    color:
        color ?? (money?.foreground == null ? null : Color(money!.foreground!)),
    fontWeight: resolvedWeight ?? FontWeight.w700,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}
