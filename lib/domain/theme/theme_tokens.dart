import 'dart:convert';

/// 主题包格式错误。坏文件整份拒绝，不带着半套配色上线。
final class ThemeTokensError implements Exception {
  const ThemeTokensError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 可以单独配置外观的组件。
enum ThemeComponentKind {
  appBar,
  assetsCard,
  card,
  reportCard,
  accountRow,
  txnRow,
  button,
  chip,
  navigation,
  input,
  dialog,
  sheet,
  listTile,
  money,
}

/// 页面覆盖段的键；与底部主页签一一对应。
/// `home` 是后来加的首页页签；`reports` 覆盖报表页签，
/// 枚举名保持不变以兼容旧的主题包数据；`planning` 是规划页签拆出后新加的。
/// `transactions` 与 `reports` 在流水页取消后只为兼容旧主题包数据保留。
/// `plans` / `debts` / `recurring` 是「我的」里的三个管理页。
enum ThemePageKind {
  home,
  transactions,
  accounts,
  reports,
  planning,
  settings,
  plans,
  debts,
  recurring,

  /// 计划规则三页：收入 / 分配（往来沿用 debts）。
  income,
  allocation,
}

/// 单个主页签的覆盖段：种子色、组件样式与背景层。
/// `appBar` / `navigation` 挂在 Scaffold 层横跨各页，不参与页面覆盖。
final class ThemePageTokens {
  const ThemePageTokens({
    this.lightSeed,
    this.darkSeed,
    this.lightComponentStyles = const {},
    this.darkComponentStyles = const {},
    this.background,
  });

  final int? lightSeed;
  final int? darkSeed;
  final Map<ThemeComponentKind, ThemeComponentStyle> lightComponentStyles;
  final Map<ThemeComponentKind, ThemeComponentStyle> darkComponentStyles;
  final ThemeBackground? background;

  bool get isEmpty =>
      lightSeed == null &&
      darkSeed == null &&
      lightComponentStyles.isEmpty &&
      darkComponentStyles.isEmpty &&
      background == null;

  ThemePageTokens copyWith({
    int? lightSeed,
    int? darkSeed,
    Map<ThemeComponentKind, ThemeComponentStyle>? lightComponentStyles,
    Map<ThemeComponentKind, ThemeComponentStyle>? darkComponentStyles,
    ThemeBackground? background,
    bool clearLightSeed = false,
    bool clearDarkSeed = false,
    bool clearBackground = false,
  }) => ThemePageTokens(
    lightSeed: clearLightSeed ? null : lightSeed ?? this.lightSeed,
    darkSeed: clearDarkSeed ? null : darkSeed ?? this.darkSeed,
    lightComponentStyles: lightComponentStyles ?? this.lightComponentStyles,
    darkComponentStyles: darkComponentStyles ?? this.darkComponentStyles,
    background: clearBackground ? null : background ?? this.background,
  );
}

/// 背景图的铺法。
enum ThemeImageFit { cover, contain }

/// 单个组件的外观覆盖。null 表示跟随主题全局值。
final class ThemeComponentStyle {
  const ThemeComponentStyle({
    this.background,
    this.foreground,
    this.border,
    this.borderWidth,
    this.radius,
    this.opacity,
    this.blur,
    this.height,
    this.paddingX,
    this.paddingY,
    this.fontSize,
    this.fontWeight,
    this.iconSize,
  });

  final int? background;
  final int? foreground;
  final int? border;
  final double? borderWidth;
  final double? radius;
  final double? opacity;
  final double? blur;
  final double? height;
  final double? paddingX;
  final double? paddingY;
  final double? fontSize;
  final int? fontWeight;
  final double? iconSize;

  bool get isEmpty => overrideCount == 0;

  int get overrideCount => [
    background,
    foreground,
    border,
    borderWidth,
    radius,
    opacity,
    blur,
    height,
    paddingX,
    paddingY,
    fontSize,
    fontWeight,
    iconSize,
  ].where((value) => value != null).length;

  ThemeComponentStyle copyWith({
    int? background,
    int? foreground,
    int? border,
    double? borderWidth,
    double? radius,
    double? opacity,
    double? blur,
    double? height,
    double? paddingX,
    double? paddingY,
    double? fontSize,
    int? fontWeight,
    double? iconSize,
    Set<String> clear = const {},
  }) => ThemeComponentStyle(
    background: clear.contains('background')
        ? null
        : background ?? this.background,
    foreground: clear.contains('foreground')
        ? null
        : foreground ?? this.foreground,
    border: clear.contains('border') ? null : border ?? this.border,
    borderWidth: clear.contains('borderWidth')
        ? null
        : borderWidth ?? this.borderWidth,
    radius: clear.contains('radius') ? null : radius ?? this.radius,
    opacity: clear.contains('opacity') ? null : opacity ?? this.opacity,
    blur: clear.contains('blur') ? null : blur ?? this.blur,
    height: clear.contains('height') ? null : height ?? this.height,
    paddingX: clear.contains('paddingX') ? null : paddingX ?? this.paddingX,
    paddingY: clear.contains('paddingY') ? null : paddingY ?? this.paddingY,
    fontSize: clear.contains('fontSize') ? null : fontSize ?? this.fontSize,
    fontWeight: clear.contains('fontWeight')
        ? null
        : fontWeight ?? this.fontWeight,
    iconSize: clear.contains('iconSize') ? null : iconSize ?? this.iconSize,
  );
}

/// 外部主题包的声明式 token。颜色存 ARGB int，纯 Dart，不依赖 Flutter。
final class ThemeTokens {
  const ThemeTokens({
    required this.id,
    required this.name,
    required this.version,
    this.author,
    this.license,
    this.light,
    this.dark,
    this.shape = const ThemeShape(),
    this.spacing,
    this.typography,
    this.components,
    this.effects,
    this.trayGlass,
    this.background,
    this.brand,
    this.budgetBar,
    this.textScale = 1.0,
    this.lightComponentStyles = const {},
    this.darkComponentStyles = const {},
    this.componentImages = const {},
    this.pages = const {},
  });

  static const schema = 6;
  static const minSchema = 1;
  static const maxBytes = 32 * 1024;
  static const maxVersion = 100000;

  final String id;
  final String name;
  final int version;
  final String? author;
  final String? license;
  final ThemePalette? light;
  final ThemePalette? dark;
  final ThemeShape shape;
  final ThemeSpacing? spacing;
  final ThemeTypography? typography;
  final ThemeComponents? components;
  final ThemeEffects? effects;
  final ThemeTrayGlass? trayGlass;
  final ThemeBackground? background;
  final ThemeBrandColors? brand;

  /// 预算节奏条的四段配色覆盖；null 段回落到内置配色。
  final ThemeBudgetBar? budgetBar;
  final double textScale;
  final Map<ThemeComponentKind, ThemeComponentStyle> lightComponentStyles;
  final Map<ThemeComponentKind, ThemeComponentStyle> darkComponentStyles;

  /// 组件背景图在主题包里的文件名；同一组件在亮/暗模式下共用一张。
  final Map<ThemeComponentKind, String> componentImages;

  /// 主页签的页面覆盖段；缺页表示该页完全走全局。
  final Map<ThemePageKind, ThemePageTokens> pages;

  bool hasPageOverrides(ThemePageKind page) =>
      !(pages[page] ?? const ThemePageTokens()).isEmpty;

  /// 页面覆盖合并到全局上的结果：页面值优先，仅覆盖用户改过的字段。
  /// `background` 是整段替换语义——页面声明了就不再混入全局背景。
  ThemeTokens resolveForPage(ThemePageKind page) {
    final override = pages[page];
    if (override == null || override.isEmpty) return this;
    return copyWith(
      light: override.lightSeed == null || light == null
          ? light
          : ThemePalette(seed: override.lightSeed!),
      dark: override.darkSeed == null || dark == null
          ? dark
          : ThemePalette(seed: override.darkSeed!),
      lightComponentStyles: override.lightComponentStyles.isEmpty
          ? null
          : {...lightComponentStyles, ...override.lightComponentStyles},
      darkComponentStyles: override.darkComponentStyles.isEmpty
          ? null
          : {...darkComponentStyles, ...override.darkComponentStyles},
      background: override.background,
    );
  }

  ThemeTokens replacePageComponentStyle(
    ThemePageKind page,
    ThemeComponentKind kind,
    ThemeComponentStyle? style, {
    required bool dark,
  }) {
    if (kind == ThemeComponentKind.appBar ||
        kind == ThemeComponentKind.navigation) {
      throw ArgumentError('页面段不接受 ${kind.name} 覆盖');
    }
    final override = pages[page] ?? const ThemePageTokens();
    final current = dark
        ? override.darkComponentStyles
        : override.lightComponentStyles;
    final next = Map<ThemeComponentKind, ThemeComponentStyle>.of(current);
    if (style == null || style.isEmpty) {
      next.remove(kind);
    } else {
      next[kind] = style;
    }
    final updated = override.copyWith(
      lightComponentStyles: dark ? null : next,
      darkComponentStyles: dark ? next : null,
    );
    final pagesNext = Map<ThemePageKind, ThemePageTokens>.of(pages);
    if (updated.isEmpty) {
      pagesNext.remove(page);
    } else {
      pagesNext[page] = updated;
    }
    return copyWith(pages: pagesNext);
  }

  ThemeTokens withPageSeed(ThemePageKind page, int seed, {required bool dark}) {
    final override = pages[page] ?? const ThemePageTokens();
    final updated = dark
        ? override.copyWith(darkSeed: seed)
        : override.copyWith(lightSeed: seed);
    final pagesNext = Map<ThemePageKind, ThemePageTokens>.of(pages)
      ..[page] = updated;
    return copyWith(pages: pagesNext);
  }

  ThemeTokens withoutPage(ThemePageKind page) {
    if (!pages.containsKey(page)) return this;
    final pagesNext = Map<ThemePageKind, ThemePageTokens>.of(pages)
      ..remove(page);
    return copyWith(pages: pagesNext);
  }

  ThemeTokens replaceComponentStyle(
    ThemeComponentKind kind,
    ThemeComponentStyle? style, {
    required bool dark,
  }) {
    final next = Map<ThemeComponentKind, ThemeComponentStyle>.of(
      dark ? darkComponentStyles : lightComponentStyles,
    );
    if (style == null || style.isEmpty) {
      next.remove(kind);
    } else {
      next[kind] = style;
    }
    return copyWith(
      lightComponentStyles: dark ? lightComponentStyles : next,
      darkComponentStyles: dark ? next : darkComponentStyles,
    );
  }

  ThemeTokens copyWith({
    String? id,
    String? name,
    int? version,
    String? author,
    String? license,
    ThemePalette? light,
    ThemePalette? dark,
    ThemeShape? shape,
    ThemeSpacing? spacing,
    ThemeTypography? typography,
    ThemeComponents? components,
    ThemeEffects? effects,
    ThemeTrayGlass? trayGlass,
    ThemeBackground? background,
    bool clearBackground = false,
    ThemeBrandColors? brand,
    ThemeBudgetBar? budgetBar,
    double? textScale,
    Map<ThemeComponentKind, ThemeComponentStyle>? lightComponentStyles,
    Map<ThemeComponentKind, ThemeComponentStyle>? darkComponentStyles,
    Map<ThemeComponentKind, String>? componentImages,
    Map<ThemePageKind, ThemePageTokens>? pages,
  }) => ThemeTokens(
    id: id ?? this.id,
    name: name ?? this.name,
    version: version ?? this.version,
    author: author ?? this.author,
    license: license ?? this.license,
    light: light ?? this.light,
    dark: dark ?? this.dark,
    shape: shape ?? this.shape,
    spacing: spacing ?? this.spacing,
    typography: typography ?? this.typography,
    components: components ?? this.components,
    effects: effects ?? this.effects,
    trayGlass: trayGlass ?? this.trayGlass,
    background: clearBackground ? null : background ?? this.background,
    brand: brand ?? this.brand,
    budgetBar: budgetBar ?? this.budgetBar,
    textScale: textScale ?? this.textScale,
    lightComponentStyles: lightComponentStyles ?? this.lightComponentStyles,
    darkComponentStyles: darkComponentStyles ?? this.darkComponentStyles,
    componentImages: componentImages ?? this.componentImages,
    pages: pages ?? this.pages,
  );
}

/// 背景装饰。motif 必须编译进应用，主题只能选择，不能携带图片或代码。
enum ThemeMotif { none, deepWhale }

/// 背景层。`color` / `accent` 是用户自定义的底色与渐变收尾色，缺省时
/// 仍由调色板的 surface 决定；motif 叠在自定义底色之上。
final class ThemeBackground {
  const ThemeBackground({
    this.motif = ThemeMotif.none,
    this.opacity = 1.0,
    this.blur = 0.0,
    this.color,
    this.accent,
    this.gradientStrength = 1.0,
    this.image,
    this.imageFit = ThemeImageFit.cover,
    this.imageOpacity = 1.0,
    this.scrim,
    this.scrimOpacity = 0.45,
  });

  final ThemeMotif motif;

  /// 背景层整体不透明度；没有图片时也作为渐变背景的浓度。
  final double opacity;

  /// 背景层毛玻璃模糊半径，0 表示不模糊。
  final double blur;
  final int? color;
  final int? accent;

  /// 收尾色参与渐变的比例；0 为纯底色，1 为默认渐变。
  final double gradientStrength;
  final String? image;
  final ThemeImageFit imageFit;
  final double imageOpacity;
  final int? scrim;
  final double scrimOpacity;

  ThemeBackground copyWith({
    ThemeMotif? motif,
    double? opacity,
    double? blur,
    int? color,
    int? accent,
    double? gradientStrength,
    String? image,
    ThemeImageFit? imageFit,
    double? imageOpacity,
    int? scrim,
    double? scrimOpacity,
    bool clearColor = false,
    bool clearAccent = false,
    bool clearImage = false,
    bool clearScrim = false,
  }) => ThemeBackground(
    motif: motif ?? this.motif,
    opacity: opacity ?? this.opacity,
    blur: blur ?? this.blur,
    color: clearColor ? null : color ?? this.color,
    accent: clearAccent ? null : accent ?? this.accent,
    gradientStrength: gradientStrength ?? this.gradientStrength,
    image: clearImage ? null : image ?? this.image,
    imageFit: imageFit ?? this.imageFit,
    imageOpacity: imageOpacity ?? this.imageOpacity,
    scrim: clearScrim ? null : scrim ?? this.scrim,
    scrimOpacity: scrimOpacity ?? this.scrimOpacity,
  );
}

final class ThemePalette {
  const ThemePalette({
    required this.seed,
    this.primary,
    this.onPrimary,
    this.primaryContainer,
    this.onPrimaryContainer,
    this.secondary,
    this.onSecondary,
    this.secondaryContainer,
    this.onSecondaryContainer,
    this.tertiary,
    this.onTertiary,
    this.tertiaryContainer,
    this.onTertiaryContainer,
    this.error,
    this.onError,
    this.errorContainer,
    this.onErrorContainer,
    this.surface,
    this.onSurface,
    this.onSurfaceVariant,
    this.surfaceDim,
    this.surfaceBright,
    this.surfaceContainerLowest,
    this.surfaceContainerLow,
    this.surfaceContainer,
    this.surfaceContainerHigh,
    this.surfaceContainerHighest,
    this.outline,
    this.outlineVariant,
    this.inverseSurface,
    this.onInverseSurface,
    this.inversePrimary,
    this.shadow,
    this.scrim,
  });

  final int seed;
  final int? primary;
  final int? onPrimary;
  final int? primaryContainer;
  final int? onPrimaryContainer;
  final int? secondary;
  final int? onSecondary;
  final int? secondaryContainer;
  final int? onSecondaryContainer;
  final int? tertiary;
  final int? onTertiary;
  final int? tertiaryContainer;
  final int? onTertiaryContainer;
  final int? error;
  final int? onError;
  final int? errorContainer;
  final int? onErrorContainer;
  final int? surface;
  final int? onSurface;
  final int? onSurfaceVariant;
  final int? surfaceDim;
  final int? surfaceBright;
  final int? surfaceContainerLowest;
  final int? surfaceContainerLow;
  final int? surfaceContainer;
  final int? surfaceContainerHigh;
  final int? surfaceContainerHighest;
  final int? outline;
  final int? outlineVariant;
  final int? inverseSurface;
  final int? onInverseSurface;
  final int? inversePrimary;
  final int? shadow;
  final int? scrim;

  ThemePalette copyWith({
    int? seed,
    int? primary,
    int? onPrimary,
    int? primaryContainer,
    int? onPrimaryContainer,
    int? secondary,
    int? onSecondary,
    int? secondaryContainer,
    int? onSecondaryContainer,
    int? tertiary,
    int? onTertiary,
    int? tertiaryContainer,
    int? onTertiaryContainer,
    int? error,
    int? onError,
    int? errorContainer,
    int? onErrorContainer,
    int? surface,
    int? onSurface,
    int? onSurfaceVariant,
    int? surfaceDim,
    int? surfaceBright,
    int? surfaceContainerLowest,
    int? surfaceContainerLow,
    int? surfaceContainer,
    int? surfaceContainerHigh,
    int? surfaceContainerHighest,
    int? outline,
    int? outlineVariant,
    int? inverseSurface,
    int? onInverseSurface,
    int? inversePrimary,
    int? shadow,
    int? scrim,
    Set<String> clear = const {},
  }) => ThemePalette(
    seed: seed ?? this.seed,
    primary: clear.contains('primary') ? null : primary ?? this.primary,
    onPrimary: clear.contains('onPrimary') ? null : onPrimary ?? this.onPrimary,
    primaryContainer: clear.contains('primaryContainer')
        ? null
        : primaryContainer ?? this.primaryContainer,
    onPrimaryContainer: clear.contains('onPrimaryContainer')
        ? null
        : onPrimaryContainer ?? this.onPrimaryContainer,
    secondary: clear.contains('secondary') ? null : secondary ?? this.secondary,
    onSecondary: clear.contains('onSecondary')
        ? null
        : onSecondary ?? this.onSecondary,
    secondaryContainer: clear.contains('secondaryContainer')
        ? null
        : secondaryContainer ?? this.secondaryContainer,
    onSecondaryContainer: clear.contains('onSecondaryContainer')
        ? null
        : onSecondaryContainer ?? this.onSecondaryContainer,
    tertiary: clear.contains('tertiary') ? null : tertiary ?? this.tertiary,
    onTertiary: clear.contains('onTertiary')
        ? null
        : onTertiary ?? this.onTertiary,
    tertiaryContainer: clear.contains('tertiaryContainer')
        ? null
        : tertiaryContainer ?? this.tertiaryContainer,
    onTertiaryContainer: clear.contains('onTertiaryContainer')
        ? null
        : onTertiaryContainer ?? this.onTertiaryContainer,
    error: clear.contains('error') ? null : error ?? this.error,
    onError: clear.contains('onError') ? null : onError ?? this.onError,
    errorContainer: clear.contains('errorContainer')
        ? null
        : errorContainer ?? this.errorContainer,
    onErrorContainer: clear.contains('onErrorContainer')
        ? null
        : onErrorContainer ?? this.onErrorContainer,
    surface: clear.contains('surface') ? null : surface ?? this.surface,
    onSurface: clear.contains('onSurface') ? null : onSurface ?? this.onSurface,
    onSurfaceVariant: clear.contains('onSurfaceVariant')
        ? null
        : onSurfaceVariant ?? this.onSurfaceVariant,
    surfaceDim: clear.contains('surfaceDim')
        ? null
        : surfaceDim ?? this.surfaceDim,
    surfaceBright: clear.contains('surfaceBright')
        ? null
        : surfaceBright ?? this.surfaceBright,
    surfaceContainerLowest: clear.contains('surfaceContainerLowest')
        ? null
        : surfaceContainerLowest ?? this.surfaceContainerLowest,
    surfaceContainerLow: clear.contains('surfaceContainerLow')
        ? null
        : surfaceContainerLow ?? this.surfaceContainerLow,
    surfaceContainer: clear.contains('surfaceContainer')
        ? null
        : surfaceContainer ?? this.surfaceContainer,
    surfaceContainerHigh: clear.contains('surfaceContainerHigh')
        ? null
        : surfaceContainerHigh ?? this.surfaceContainerHigh,
    surfaceContainerHighest: clear.contains('surfaceContainerHighest')
        ? null
        : surfaceContainerHighest ?? this.surfaceContainerHighest,
    outline: clear.contains('outline') ? null : outline ?? this.outline,
    outlineVariant: clear.contains('outlineVariant')
        ? null
        : outlineVariant ?? this.outlineVariant,
    inverseSurface: clear.contains('inverseSurface')
        ? null
        : inverseSurface ?? this.inverseSurface,
    onInverseSurface: clear.contains('onInverseSurface')
        ? null
        : onInverseSurface ?? this.onInverseSurface,
    inversePrimary: clear.contains('inversePrimary')
        ? null
        : inversePrimary ?? this.inversePrimary,
    shadow: clear.contains('shadow') ? null : shadow ?? this.shadow,
    scrim: clear.contains('scrim') ? null : scrim ?? this.scrim,
  );
}

final class ThemeShape {
  const ThemeShape({
    this.buttonRadius = 12,
    this.cardRadius = 20,
    this.dialogRadius = 24,
    this.sheetRadius = 28,
    this.inputRadius = 12,
    this.tileRadius = 16,
    this.chipRadius = 12,
    this.navigationRadius = 28,
    this.snackbarRadius = 14,
    this.fabRadius = 28,
    this.panelRadius = 24,
    this.smallRadius = 6,
    this.scale = 1.0,
  });

  final double buttonRadius;
  final double cardRadius;
  final double dialogRadius;
  final double sheetRadius;
  final double inputRadius;
  final double tileRadius;
  final double chipRadius;
  final double navigationRadius;
  final double snackbarRadius;
  final double fabRadius;
  final double panelRadius;
  final double smallRadius;
  final double scale;

  ThemeShape copyWith({
    double? buttonRadius,
    double? cardRadius,
    double? dialogRadius,
    double? sheetRadius,
    double? inputRadius,
    double? tileRadius,
    double? chipRadius,
    double? navigationRadius,
    double? snackbarRadius,
    double? fabRadius,
    double? panelRadius,
    double? smallRadius,
    double? scale,
  }) => ThemeShape(
    buttonRadius: buttonRadius ?? this.buttonRadius,
    cardRadius: cardRadius ?? this.cardRadius,
    dialogRadius: dialogRadius ?? this.dialogRadius,
    sheetRadius: sheetRadius ?? this.sheetRadius,
    inputRadius: inputRadius ?? this.inputRadius,
    tileRadius: tileRadius ?? this.tileRadius,
    chipRadius: chipRadius ?? this.chipRadius,
    navigationRadius: navigationRadius ?? this.navigationRadius,
    snackbarRadius: snackbarRadius ?? this.snackbarRadius,
    fabRadius: fabRadius ?? this.fabRadius,
    panelRadius: panelRadius ?? this.panelRadius,
    smallRadius: smallRadius ?? this.smallRadius,
    scale: scale ?? this.scale,
  );
}

/// 页面与组件间距。`scale` 会乘到四个具体间距上，并驱动 Material 的
/// visualDensity，让列表与按钮一起变松或变紧。
final class ThemeSpacing {
  const ThemeSpacing({
    this.pagePadding = 20,
    this.sectionGap = 24,
    this.cardPadding = 16,
    this.itemGap = 12,
    this.scale = 1.0,
    this.cardMaxWidth = 0,
  });

  final double pagePadding;
  final double sectionGap;
  final double cardPadding;
  final double itemGap;
  final double scale;

  /// 卡片最大宽度；0 表示铺满可用宽度。
  final double cardMaxWidth;

  ThemeSpacing copyWith({
    double? pagePadding,
    double? sectionGap,
    double? cardPadding,
    double? itemGap,
    double? scale,
    double? cardMaxWidth,
  }) => ThemeSpacing(
    pagePadding: pagePadding ?? this.pagePadding,
    sectionGap: sectionGap ?? this.sectionGap,
    cardPadding: cardPadding ?? this.cardPadding,
    itemGap: itemGap ?? this.itemGap,
    scale: scale ?? this.scale,
    cardMaxWidth: cardMaxWidth ?? this.cardMaxWidth,
  );
}

/// 字体家族、回退链、分类字重与按角色字号。字号单位是逻辑像素，
/// 最终仍会乘 [ThemeTokens.textScale]；缺省时沿用内置字阶。
final class ThemeTypography {
  const ThemeTypography({
    this.fontFamily,
    this.fontFamilyFallback = const [],
    this.fontFile,
    this.displayWeight,
    this.headlineWeight,
    this.titleWeight,
    this.bodyWeight,
    this.labelWeight,
    this.displaySize,
    this.titleSize,
    this.subtitleSize,
    this.bodySize,
    this.captionSize,
    this.labelSize,
  });

  final String? fontFamily;
  final List<String> fontFamilyFallback;

  /// 主题包内自带的字体文件名（.ttf / .otf）；实际注册时使用命名空间化的
  /// family，避免不同主题互相覆盖。
  final String? fontFile;
  final int? displayWeight;
  final int? headlineWeight;
  final int? titleWeight;
  final int? bodyWeight;
  final int? labelWeight;

  /// 金额与大标题（headlineMedium）。
  final double? displaySize;

  /// 导航标题与卡片标题（titleLarge）。
  final double? titleSize;

  /// 次级标题（titleMedium）。
  final double? subtitleSize;

  /// 正文（bodyMedium）。
  final double? bodySize;

  /// 脚注与说明（bodySmall）。
  final double? captionSize;

  /// 标签与按钮文字（labelLarge）。
  final double? labelSize;

  ThemeTypography copyWith({
    String? fontFamily,
    bool clearFontFamily = false,
    List<String>? fontFamilyFallback,
    String? fontFile,
    bool clearFontFile = false,
    int? displayWeight,
    int? headlineWeight,
    int? titleWeight,
    int? bodyWeight,
    int? labelWeight,
    double? displaySize,
    double? titleSize,
    double? subtitleSize,
    double? bodySize,
    double? captionSize,
    double? labelSize,
  }) => ThemeTypography(
    fontFamily: clearFontFamily ? null : fontFamily ?? this.fontFamily,
    fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback,
    fontFile: clearFontFile ? null : fontFile ?? this.fontFile,
    displayWeight: displayWeight ?? this.displayWeight,
    headlineWeight: headlineWeight ?? this.headlineWeight,
    titleWeight: titleWeight ?? this.titleWeight,
    bodyWeight: bodyWeight ?? this.bodyWeight,
    labelWeight: labelWeight ?? this.labelWeight,
    displaySize: displaySize ?? this.displaySize,
    titleSize: titleSize ?? this.titleSize,
    subtitleSize: subtitleSize ?? this.subtitleSize,
    bodySize: bodySize ?? this.bodySize,
    captionSize: captionSize ?? this.captionSize,
    labelSize: labelSize ?? this.labelSize,
  );
}

/// 组件形态覆盖。只覆盖不改变结构的取值；平台控件本身仍由 Material 渲染。
final class ThemeComponents {
  const ThemeComponents({
    this.appBarCenterTitle = false,
    this.buttonMinHeight = 48,
    this.buttonPaddingX = 20,
    this.buttonPaddingY = 13,
    this.pageTransitions = ThemePageTransitions.material,
    this.controlStyle = ThemeControlStyle.material,
  });

  final bool appBarCenterTitle;
  final double buttonMinHeight;
  final double buttonPaddingX;
  final double buttonPaddingY;
  final ThemePageTransitions pageTransitions;

  /// 开关与分段控件使用 Material 还是 Cupertino 外观。
  final ThemeControlStyle controlStyle;

  ThemeComponents copyWith({
    bool? appBarCenterTitle,
    double? buttonMinHeight,
    double? buttonPaddingX,
    double? buttonPaddingY,
    ThemePageTransitions? pageTransitions,
    ThemeControlStyle? controlStyle,
  }) => ThemeComponents(
    appBarCenterTitle: appBarCenterTitle ?? this.appBarCenterTitle,
    buttonMinHeight: buttonMinHeight ?? this.buttonMinHeight,
    buttonPaddingX: buttonPaddingX ?? this.buttonPaddingX,
    buttonPaddingY: buttonPaddingY ?? this.buttonPaddingY,
    pageTransitions: pageTransitions ?? this.pageTransitions,
    controlStyle: controlStyle ?? this.controlStyle,
  );
}

enum ThemePageTransitions { material, cupertino }

enum ThemeControlStyle { material, cupertino }

/// 平台品牌色覆盖；缺省时使用内置识别色。
final class ThemeBrandColors {
  const ThemeBrandColors({
    this.wechat,
    this.alipay,
    this.jd,
    this.meituan,
    this.douyin,
  });

  final int? wechat;
  final int? alipay;
  final int? jd;
  final int? meituan;
  final int? douyin;

  ThemeBrandColors copyWith({
    int? wechat,
    int? alipay,
    int? jd,
    int? meituan,
    int? douyin,
    Set<String> clear = const {},
  }) => ThemeBrandColors(
    wechat: clear.contains('wechat') ? null : wechat ?? this.wechat,
    alipay: clear.contains('alipay') ? null : alipay ?? this.alipay,
    jd: clear.contains('jd') ? null : jd ?? this.jd,
    meituan: clear.contains('meituan') ? null : meituan ?? this.meituan,
    douyin: clear.contains('douyin') ? null : douyin ?? this.douyin,
  );
}

/// 表面效果：透明度、毛玻璃模糊与阴影。
final class ThemeEffects {
  const ThemeEffects({
    this.surfaceOpacity = 1.0,
    this.blurSigma = 0.0,
    this.shadowOpacity = 0.0,
    this.shadowBlur = 0.0,
    this.shadowOffsetY = 0.0,
    this.navigationSurfaceOpacity,
    this.navigationBlurSigma,
  });

  final double surfaceOpacity;
  final double blurSigma;
  final double shadowOpacity;
  final double shadowBlur;
  final double shadowOffsetY;

  /// 底部导航栏单独生效；null 时继承全局 surfaceOpacity。
  final double? navigationSurfaceOpacity;

  /// 底部导航栏单独生效；null 时继承全局 blurSigma。
  final double? navigationBlurSigma;

  ThemeEffects copyWith({
    double? surfaceOpacity,
    double? blurSigma,
    double? shadowOpacity,
    double? shadowBlur,
    double? shadowOffsetY,
    double? navigationSurfaceOpacity,
    double? navigationBlurSigma,
    bool clearNavigationSurfaceOpacity = false,
    bool clearNavigationBlurSigma = false,
  }) => ThemeEffects(
    surfaceOpacity: surfaceOpacity ?? this.surfaceOpacity,
    blurSigma: blurSigma ?? this.blurSigma,
    shadowOpacity: shadowOpacity ?? this.shadowOpacity,
    shadowBlur: shadowBlur ?? this.shadowBlur,
    shadowOffsetY: shadowOffsetY ?? this.shadowOffsetY,
    navigationSurfaceOpacity: clearNavigationSurfaceOpacity
        ? null
        : navigationSurfaceOpacity ?? this.navigationSurfaceOpacity,
    navigationBlurSigma: clearNavigationBlurSigma
        ? null
        : navigationBlurSigma ?? this.navigationBlurSigma,
  );
}

/// 常规托盘的纯色 / 模糊材质。
final class ThemeRegularTrayGlass {
  const ThemeRegularTrayGlass({
    this.opacity = 1.0,
    this.blur = 0.0,
    this.saturation = 1.0,
  });

  final double opacity;
  final double blur;
  final double saturation;

  ThemeRegularTrayGlass copyWith({
    double? opacity,
    double? blur,
    double? saturation,
  }) => ThemeRegularTrayGlass(
    opacity: opacity ?? this.opacity,
    blur: blur ?? this.blur,
    saturation: saturation ?? this.saturation,
  );
}

/// 单份液态玻璃光学参数。强度滑杆在三档锚点之间插值。
final class ThemeLiquidTrayGlass {
  const ThemeLiquidTrayGlass({
    required this.opacity,
    required this.refraction,
    required this.dispersion,
    required this.frost,
    required this.highlight,
    required this.saturation,
  });

  /// 三份内置预设与当前 App 默认值保持一致。
  static const clearDefaults = ThemeLiquidTrayGlass(
    opacity: 0.14,
    refraction: 0.38,
    dispersion: 0.04,
    frost: 2,
    highlight: 0.72,
    saturation: 1.3,
  );
  static const standardDefaults = ThemeLiquidTrayGlass(
    opacity: 0.28,
    refraction: 0.62,
    dispersion: 0.10,
    frost: 8,
    highlight: 1.0,
    saturation: 2.1,
  );
  static const richDefaults = ThemeLiquidTrayGlass(
    opacity: 0.42,
    refraction: 0.82,
    dispersion: 0.18,
    frost: 12,
    highlight: 1.25,
    saturation: 2.3,
  );

  final double opacity;
  final double refraction;
  final double dispersion;
  final double frost;
  final double highlight;
  final double saturation;

  ThemeLiquidTrayGlass copyWith({
    double? opacity,
    double? refraction,
    double? dispersion,
    double? frost,
    double? highlight,
    double? saturation,
  }) => ThemeLiquidTrayGlass(
    opacity: opacity ?? this.opacity,
    refraction: refraction ?? this.refraction,
    dispersion: dispersion ?? this.dispersion,
    frost: frost ?? this.frost,
    highlight: highlight ?? this.highlight,
    saturation: saturation ?? this.saturation,
  );

  ThemeLiquidTrayGlass lerp(covariant ThemeLiquidTrayGlass other, double t) =>
      ThemeLiquidTrayGlass(
        opacity: opacity + (other.opacity - opacity) * t,
        refraction: refraction + (other.refraction - refraction) * t,
        dispersion: dispersion + (other.dispersion - dispersion) * t,
        frost: frost + (other.frost - frost) * t,
        highlight: highlight + (other.highlight - highlight) * t,
        saturation: saturation + (other.saturation - saturation) * t,
      );
}

final class ThemeTrayGlass {
  const ThemeTrayGlass({
    this.regular,
    this.clear = ThemeLiquidTrayGlass.clearDefaults,
    this.standard = ThemeLiquidTrayGlass.standardDefaults,
    this.rich = ThemeLiquidTrayGlass.richDefaults,
  });

  final ThemeRegularTrayGlass? regular;
  final ThemeLiquidTrayGlass clear;
  final ThemeLiquidTrayGlass standard;
  final ThemeLiquidTrayGlass rich;

  /// 把 0~1 的液态玻璃强度映射到主题包声明的三档光学参数。
  /// 0 是清透，0.5 是标准，1 是浓郁；相邻两档之间线性过渡。
  ThemeLiquidTrayGlass liquidAtStrength(double strength) {
    final t = strength.clamp(0.0, 1.0).toDouble();
    if (t <= 0.5) return clear.lerp(standard, t * 2);
    return standard.lerp(rich, (t - 0.5) * 2);
  }

  ThemeTrayGlass copyWith({
    ThemeRegularTrayGlass? regular,
    ThemeLiquidTrayGlass? clear,
    ThemeLiquidTrayGlass? standard,
    ThemeLiquidTrayGlass? rich,
  }) => ThemeTrayGlass(
    regular: regular ?? this.regular,
    clear: clear ?? this.clear,
    standard: standard ?? this.standard,
    rich: rich ?? this.rich,
  );
}

/// 预算节奏条四段配色。语义：
/// `spentFixed` 固定部分已用、`leftFixed` 固定部分剩余可用、
/// `spentBuffer` 占用缓冲、`leftBuffer` 缓冲剩余。
/// 全部可选；缺省段回落到亮 / 暗内置配色。
final class ThemeBudgetBar {
  const ThemeBudgetBar({
    this.spentFixed,
    this.leftFixed,
    this.spentBuffer,
    this.leftBuffer,
  });

  final int? spentFixed;
  final int? leftFixed;
  final int? spentBuffer;
  final int? leftBuffer;

  bool get isEmpty =>
      spentFixed == null &&
      leftFixed == null &&
      spentBuffer == null &&
      leftBuffer == null;

  ThemeBudgetBar copyWith({
    int? spentFixed,
    int? leftFixed,
    int? spentBuffer,
    int? leftBuffer,
  }) => ThemeBudgetBar(
    spentFixed: spentFixed ?? this.spentFixed,
    leftFixed: leftFixed ?? this.leftFixed,
    spentBuffer: spentBuffer ?? this.spentBuffer,
    leftBuffer: leftBuffer ?? this.leftBuffer,
  );
}

const _tokenFields = {
  'schema',
  'id',
  'name',
  'version',
  'author',
  'license',
  'light',
  'dark',
  'shape',
  'spacing',
  'typography',
  'components',
  'effects',
  'trayGlass',
  'background',
  'brand',
  'budgetBar',
  'textScale',
  'componentStyles',
  'componentImages',
  'pages',
};
const _paletteFields = {
  'seed',
  'primary',
  'onPrimary',
  'primaryContainer',
  'onPrimaryContainer',
  'secondary',
  'onSecondary',
  'secondaryContainer',
  'onSecondaryContainer',
  'tertiary',
  'onTertiary',
  'tertiaryContainer',
  'onTertiaryContainer',
  'error',
  'onError',
  'errorContainer',
  'onErrorContainer',
  'surface',
  'onSurface',
  'onSurfaceVariant',
  'surfaceDim',
  'surfaceBright',
  'surfaceContainerLowest',
  'surfaceContainerLow',
  'surfaceContainer',
  'surfaceContainerHigh',
  'surfaceContainerHighest',
  'outline',
  'outlineVariant',
  'inverseSurface',
  'onInverseSurface',
  'inversePrimary',
  'shadow',
  'scrim',
};
const _shapeFields = {
  'buttonRadius',
  'cardRadius',
  'dialogRadius',
  'sheetRadius',
  'inputRadius',
  'tileRadius',
  'chipRadius',
  'navigationRadius',
  'snackbarRadius',
  'fabRadius',
  'panelRadius',
  'smallRadius',
  'scale',
};
const _spacingFields = {
  'pagePadding',
  'sectionGap',
  'cardPadding',
  'itemGap',
  'scale',
  'cardMaxWidth',
};
const _typographyFields = {
  'fontFamily',
  'fontFamilyFallback',
  'fontFile',
  'displayWeight',
  'headlineWeight',
  'titleWeight',
  'bodyWeight',
  'labelWeight',
  'displaySize',
  'titleSize',
  'subtitleSize',
  'bodySize',
  'captionSize',
  'labelSize',
};
const _componentsFields = {
  'appBarCenterTitle',
  'buttonMinHeight',
  'buttonPaddingX',
  'buttonPaddingY',
  'pageTransitions',
  'controlStyle',
  'shell',
};
const _effectsFields = {
  'surfaceOpacity',
  'blurSigma',
  'shadowOpacity',
  'shadowBlur',
  'shadowOffsetY',
  'navigationSurfaceOpacity',
  'navigationBlurSigma',
};
const _trayGlassFields = {'regular', 'liquid'};
const _regularTrayGlassFields = {'opacity', 'blur', 'saturation'};
const _liquidTrayGlassFields = {'clear', 'standard', 'rich'};
const _liquidTrayGlassStyleFields = {
  'opacity',
  'refraction',
  'dispersion',
  'frost',
  'highlight',
  'saturation',
};
const _brandFields = {'wechat', 'alipay', 'jd', 'meituan', 'douyin'};
const _backgroundFields = {
  'motif',
  'opacity',
  'blur',
  'color',
  'accent',
  'gradientStrength',
  'image',
  'imageFit',
  'imageOpacity',
  'scrim',
  'scrimOpacity',
};

/// 支持背景图的组件；文件名固定为 `kind.png / jpg / webp`。
const _componentImageKinds = {
  ThemeComponentKind.appBar,
  ThemeComponentKind.assetsCard,
  ThemeComponentKind.card,
  ThemeComponentKind.reportCard,
  ThemeComponentKind.accountRow,
  ThemeComponentKind.txnRow,
  ThemeComponentKind.button,
  ThemeComponentKind.listTile,
  ThemeComponentKind.navigation,
};
final _componentImageName = RegExp(r'^[A-Za-z]+\.(png|jpg|jpeg|webp)$');

const _componentKindNames = {
  'appBar': ThemeComponentKind.appBar,
  'assetsCard': ThemeComponentKind.assetsCard,
  'card': ThemeComponentKind.card,
  'reportCard': ThemeComponentKind.reportCard,
  'accountRow': ThemeComponentKind.accountRow,
  'txnRow': ThemeComponentKind.txnRow,
  'button': ThemeComponentKind.button,
  'chip': ThemeComponentKind.chip,
  'navigation': ThemeComponentKind.navigation,
  'input': ThemeComponentKind.input,
  'dialog': ThemeComponentKind.dialog,
  'sheet': ThemeComponentKind.sheet,
  'listTile': ThemeComponentKind.listTile,
  'money': ThemeComponentKind.money,
};
const _componentStyleFields = <ThemeComponentKind, Set<String>>{
  ThemeComponentKind.appBar: {
    'background',
    'foreground',
    'opacity',
    'height',
    'fontSize',
    'fontWeight',
    'blur',
    'radius',
  },
  ThemeComponentKind.assetsCard: {
    'background',
    'foreground',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'blur',
  },
  ThemeComponentKind.card: {
    'background',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'blur',
  },
  ThemeComponentKind.reportCard: {
    'background',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'blur',
  },
  ThemeComponentKind.accountRow: {
    'background',
    'foreground',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'blur',
  },
  ThemeComponentKind.txnRow: {
    'background',
    'foreground',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'blur',
  },
  ThemeComponentKind.button: {
    'background',
    'foreground',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'height',
    'paddingX',
    'paddingY',
    'fontSize',
    'fontWeight',
  },
  ThemeComponentKind.chip: {
    'background',
    'foreground',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'paddingX',
    'paddingY',
    'fontSize',
  },
  ThemeComponentKind.navigation: {
    'background',
    'foreground',
    'opacity',
    'blur',
    'radius',
    'height',
    'iconSize',
    'fontSize',
  },
  ThemeComponentKind.input: {
    'background',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'paddingX',
    'paddingY',
  },
  ThemeComponentKind.dialog: {
    'background',
    'foreground',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'paddingX',
    'paddingY',
  },
  ThemeComponentKind.sheet: {
    'background',
    'border',
    'borderWidth',
    'radius',
    'opacity',
    'paddingX',
    'paddingY',
  },
  ThemeComponentKind.listTile: {
    'background',
    'foreground',
    'radius',
    'opacity',
    'blur',
    'paddingX',
    'paddingY',
  },
  ThemeComponentKind.money: {'foreground', 'fontSize', 'fontWeight'},
};
final _imagePattern = RegExp(r'^background\.(png|jpg|jpeg|webp)$');
const _motifNames = {
  'none': ThemeMotif.none,
  'deep-whale': ThemeMotif.deepWhale,
};

final _idPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
final _colorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');
final _fontFilePattern = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}\.(ttf|otf)$',
);

ThemeTokens parseThemeTokens(String source) {
  if (utf8.encode(source).length > ThemeTokens.maxBytes) {
    throw const ThemeTokensError('主题文件超过 32KB');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException catch (error) {
    throw ThemeTokensError('JSON 解析失败：${error.message}');
  }
  final map = _expectMap(decoded, '根节点');
  _rejectUnknown(map, _tokenFields, '根节点');

  final schema = map['schema'];
  if (schema is! int ||
      schema < ThemeTokens.minSchema ||
      schema > ThemeTokens.schema) {
    throw const ThemeTokensError('不支持的 schema');
  }

  final id = _expectString(map, 'id', '根节点');
  if (!_idPattern.hasMatch(id)) {
    throw const ThemeTokensError('id 只能包含小写字母、数字、点、下划线和连字符');
  }

  final name = _expectString(map, 'name', '根节点').trim();
  if (name.isEmpty || name.length > 32) {
    throw const ThemeTokensError('name 长度必须是 1~32');
  }

  final version = map['version'];
  if (version is! int || version < 1 || version > ThemeTokens.maxVersion) {
    throw const ThemeTokensError('version 必须是 1~100000 的整数');
  }

  final light = _parsePalette(map['light'], 'light');
  final dark = _parsePalette(map['dark'], 'dark');
  if (light == null && dark == null) {
    throw const ThemeTokensError('light 与 dark 至少提供一套');
  }
  final componentStyles = _parseComponentStyles(map['componentStyles']);
  final componentImages = _parseComponentImages(map['componentImages']);
  final migrated = _migrateLegacyComponents(
    schema,
    componentStyles.$1,
    componentStyles.$2,
    componentImages,
  );

  return ThemeTokens(
    id: id,
    name: name,
    version: version,
    author: _optionalText(map, 'author'),
    license: _optionalText(map, 'license'),
    light: light,
    dark: dark,
    shape: _parseShape(map['shape']),
    spacing: _parseSpacing(map['spacing']),
    typography: _parseTypography(map['typography']),
    components: _parseComponents(map['components']),
    effects: _parseEffects(map['effects']),
    trayGlass: _parseTrayGlass(map['trayGlass']),
    background: _parseBackground(map['background']),
    brand: _parseBrand(map['brand']),
    budgetBar: _parseBudgetBar(map['budgetBar']),
    textScale: _parseTextScale(map['textScale']),
    lightComponentStyles: migrated.$1,
    darkComponentStyles: migrated.$2,
    componentImages: migrated.$3,
    pages: _parsePages(map['pages']),
  );
}

/// schema 3 之前只有 `card` / `listTile` 两种承载卡片与行的样式。
/// 解析时把旧覆盖复制到拆分后的类别，保证老主题升级后观感不变；
/// 只在内存里做，用户保存时才写进新文件。
(
  Map<ThemeComponentKind, ThemeComponentStyle>,
  Map<ThemeComponentKind, ThemeComponentStyle>,
  Map<ThemeComponentKind, String>,
)
_migrateLegacyComponents(
  int schema,
  Map<ThemeComponentKind, ThemeComponentStyle> light,
  Map<ThemeComponentKind, ThemeComponentStyle> dark,
  Map<ThemeComponentKind, String> images,
) {
  if (schema >= 3) return (light, dark, images);
  Map<ThemeComponentKind, ThemeComponentStyle> split(
    Map<ThemeComponentKind, ThemeComponentStyle> source,
  ) {
    final next = Map<ThemeComponentKind, ThemeComponentStyle>.of(source);
    void copyTo(ThemeComponentKind from, ThemeComponentKind to) {
      final style = source[from];
      if (style != null) next.putIfAbsent(to, () => style);
    }

    copyTo(ThemeComponentKind.card, ThemeComponentKind.reportCard);
    copyTo(ThemeComponentKind.card, ThemeComponentKind.accountRow);
    copyTo(ThemeComponentKind.listTile, ThemeComponentKind.txnRow);
    return next;
  }

  // 组件图沿用旧声明：渲染时 reportCard / accountRow 回退到 card 图，
  // txnRow 回退到 listTile 图，避免升级时去找不存在的文件名。
  return (split(light), split(dark), images);
}

Map<String, Object?> themeTokensToJson(ThemeTokens tokens) => {
  'schema': ThemeTokens.schema,
  'id': tokens.id,
  'name': tokens.name,
  'version': tokens.version,
  if (tokens.author != null) 'author': tokens.author,
  if (tokens.license != null) 'license': tokens.license,
  if (tokens.light != null) 'light': _paletteToJson(tokens.light!),
  if (tokens.dark != null) 'dark': _paletteToJson(tokens.dark!),
  'spacing': {
    'pagePadding': tokens.spacing?.pagePadding ?? 20,
    'sectionGap': tokens.spacing?.sectionGap ?? 24,
    'cardPadding': tokens.spacing?.cardPadding ?? 16,
    'itemGap': tokens.spacing?.itemGap ?? 12,
    'scale': tokens.spacing?.scale ?? 1.0,
    'cardMaxWidth': tokens.spacing?.cardMaxWidth ?? 0,
  },
  'shape': {
    'buttonRadius': tokens.shape.buttonRadius,
    'cardRadius': tokens.shape.cardRadius,
    'dialogRadius': tokens.shape.dialogRadius,
    'sheetRadius': tokens.shape.sheetRadius,
    'inputRadius': tokens.shape.inputRadius,
    'tileRadius': tokens.shape.tileRadius,
    'chipRadius': tokens.shape.chipRadius,
    'navigationRadius': tokens.shape.navigationRadius,
    'snackbarRadius': tokens.shape.snackbarRadius,
    'fabRadius': tokens.shape.fabRadius,
    'panelRadius': tokens.shape.panelRadius,
    'smallRadius': tokens.shape.smallRadius,
    'scale': tokens.shape.scale,
  },
  if (tokens.typography != null)
    'typography': _typographyToJson(tokens.typography!),
  if (tokens.components != null)
    'components': _componentsToJson(tokens.components!),
  if (tokens.effects != null) 'effects': _effectsToJson(tokens.effects!),
  if (tokens.trayGlass != null)
    'trayGlass': _trayGlassToJson(tokens.trayGlass!),
  if (tokens.background != null &&
      (tokens.background!.motif != ThemeMotif.none ||
          tokens.background!.color != null ||
          tokens.background!.accent != null ||
          tokens.background!.image != null ||
          tokens.background!.opacity != 1.0 ||
          tokens.background!.blur != 0.0))
    'background': _backgroundToJson(tokens.background!),
  if (tokens.lightComponentStyles.isNotEmpty ||
      tokens.darkComponentStyles.isNotEmpty)
    'componentStyles': _componentStylesToJson(tokens),
  if (tokens.brand != null) 'brand': _brandToJson(tokens.brand!),
  if (tokens.budgetBar != null && !tokens.budgetBar!.isEmpty)
    'budgetBar': _budgetBarToJson(tokens.budgetBar!),
  if (tokens.componentImages.isNotEmpty)
    'componentImages': {
      for (final entry in tokens.componentImages.entries)
        entry.key.name: entry.value,
    },
  if (tokens.pages.isNotEmpty)
    'pages': {
      for (final entry in tokens.pages.entries)
        entry.key.name: _pageTokensToJson(entry.value),
    },
  'textScale': tokens.textScale,
};

Map<String, Object?> _pageTokensToJson(ThemePageTokens page) => {
  if (page.lightSeed != null) 'light': {'seed': _colorToJson(page.lightSeed!)},
  if (page.darkSeed != null) 'dark': {'seed': _colorToJson(page.darkSeed!)},
  if (page.lightComponentStyles.isNotEmpty ||
      page.darkComponentStyles.isNotEmpty)
    'componentStyles': {
      if (page.lightComponentStyles.isNotEmpty)
        'light': {
          for (final entry in page.lightComponentStyles.entries)
            _componentKindNames.entries
                .firstWhere((item) => item.value == entry.key)
                .key: _componentStyleToJson(
              entry.value,
            ),
        },
      if (page.darkComponentStyles.isNotEmpty)
        'dark': {
          for (final entry in page.darkComponentStyles.entries)
            _componentKindNames.entries
                .firstWhere((item) => item.value == entry.key)
                .key: _componentStyleToJson(
              entry.value,
            ),
        },
    },
  if (page.background != null)
    'background': _backgroundToJson(page.background!),
};

Map<String, Object?> _componentStylesToJson(ThemeTokens tokens) => {
  if (tokens.lightComponentStyles.isNotEmpty)
    'light': {
      for (final entry in tokens.lightComponentStyles.entries)
        _componentKindNames.entries
            .firstWhere((item) => item.value == entry.key)
            .key: _componentStyleToJson(
          entry.value,
        ),
    },
  if (tokens.darkComponentStyles.isNotEmpty)
    'dark': {
      for (final entry in tokens.darkComponentStyles.entries)
        _componentKindNames.entries
            .firstWhere((item) => item.value == entry.key)
            .key: _componentStyleToJson(
          entry.value,
        ),
    },
};

Map<String, Object?> _componentStyleToJson(ThemeComponentStyle style) => {
  if (style.background != null) 'background': _colorToJson(style.background!),
  if (style.foreground != null) 'foreground': _colorToJson(style.foreground!),
  if (style.border != null) 'border': _colorToJson(style.border!),
  if (style.borderWidth != null) 'borderWidth': style.borderWidth,
  if (style.radius != null) 'radius': style.radius,
  if (style.opacity != null) 'opacity': style.opacity,
  if (style.blur != null) 'blur': style.blur,
  if (style.height != null) 'height': style.height,
  if (style.paddingX != null) 'paddingX': style.paddingX,
  if (style.paddingY != null) 'paddingY': style.paddingY,
  if (style.fontSize != null) 'fontSize': style.fontSize,
  if (style.fontWeight != null) 'fontWeight': style.fontWeight,
  if (style.iconSize != null) 'iconSize': style.iconSize,
};

Map<String, Object?> _typographyToJson(ThemeTypography typography) => {
  if (typography.fontFamily != null) 'fontFamily': typography.fontFamily,
  if (typography.fontFamilyFallback.isNotEmpty)
    'fontFamilyFallback': typography.fontFamilyFallback,
  if (typography.fontFile != null) 'fontFile': typography.fontFile,
  if (typography.displayWeight != null)
    'displayWeight': typography.displayWeight,
  if (typography.headlineWeight != null)
    'headlineWeight': typography.headlineWeight,
  if (typography.titleWeight != null) 'titleWeight': typography.titleWeight,
  if (typography.bodyWeight != null) 'bodyWeight': typography.bodyWeight,
  if (typography.labelWeight != null) 'labelWeight': typography.labelWeight,
  if (typography.displaySize != null) 'displaySize': typography.displaySize,
  if (typography.titleSize != null) 'titleSize': typography.titleSize,
  if (typography.subtitleSize != null) 'subtitleSize': typography.subtitleSize,
  if (typography.bodySize != null) 'bodySize': typography.bodySize,
  if (typography.captionSize != null) 'captionSize': typography.captionSize,
  if (typography.labelSize != null) 'labelSize': typography.labelSize,
};

Map<String, Object?> _componentsToJson(ThemeComponents components) => {
  'appBarCenterTitle': components.appBarCenterTitle,
  'buttonMinHeight': components.buttonMinHeight,
  'buttonPaddingX': components.buttonPaddingX,
  'buttonPaddingY': components.buttonPaddingY,
  'pageTransitions': components.pageTransitions.name,
  'controlStyle': components.controlStyle.name,
};

Map<String, Object?> _effectsToJson(ThemeEffects effects) => {
  if (effects.surfaceOpacity != 1.0) 'surfaceOpacity': effects.surfaceOpacity,
  if (effects.blurSigma != 0.0) 'blurSigma': effects.blurSigma,
  if (effects.shadowOpacity != 0.0) 'shadowOpacity': effects.shadowOpacity,
  if (effects.shadowBlur != 0.0) 'shadowBlur': effects.shadowBlur,
  if (effects.shadowOffsetY != 0.0) 'shadowOffsetY': effects.shadowOffsetY,
  if (effects.navigationSurfaceOpacity != null)
    'navigationSurfaceOpacity': effects.navigationSurfaceOpacity,
  if (effects.navigationBlurSigma != null)
    'navigationBlurSigma': effects.navigationBlurSigma,
};

Map<String, Object?> _trayGlassToJson(ThemeTrayGlass trayGlass) => {
  if (trayGlass.regular != null)
    'regular': {
      'opacity': trayGlass.regular!.opacity,
      'blur': trayGlass.regular!.blur,
      'saturation': trayGlass.regular!.saturation,
    },
  'liquid': {
    'clear': _liquidTrayGlassToJson(trayGlass.clear),
    'standard': _liquidTrayGlassToJson(trayGlass.standard),
    'rich': _liquidTrayGlassToJson(trayGlass.rich),
  },
};

Map<String, Object?> _liquidTrayGlassToJson(ThemeLiquidTrayGlass preset) => {
  'opacity': preset.opacity,
  'refraction': preset.refraction,
  'dispersion': preset.dispersion,
  'frost': preset.frost,
  'highlight': preset.highlight,
  'saturation': preset.saturation,
};

Map<String, Object?> _backgroundToJson(ThemeBackground background) => {
  'motif': background.motif == ThemeMotif.deepWhale ? 'deep-whale' : 'none',
  if (background.opacity != 1.0) 'opacity': background.opacity,
  if (background.blur != 0.0) 'blur': background.blur,
  if (background.color != null) 'color': _colorToJson(background.color!),
  if (background.accent != null) 'accent': _colorToJson(background.accent!),
  if (background.gradientStrength != 1.0)
    'gradientStrength': background.gradientStrength,
  if (background.image != null) 'image': background.image,
  if (background.image != null && background.imageFit != ThemeImageFit.cover)
    'imageFit': background.imageFit.name,
  if (background.image != null && background.imageOpacity != 1.0)
    'imageOpacity': background.imageOpacity,
  if (background.image != null && background.scrim != null)
    'scrim': _colorToJson(background.scrim!),
  if (background.image != null && background.scrimOpacity != 0.45)
    'scrimOpacity': background.scrimOpacity,
};

Map<String, Object?> _budgetBarToJson(ThemeBudgetBar bar) => {
  if (bar.spentFixed != null) 'spentFixed': _colorToJson(bar.spentFixed!),
  if (bar.leftFixed != null) 'leftFixed': _colorToJson(bar.leftFixed!),
  if (bar.spentBuffer != null) 'spentBuffer': _colorToJson(bar.spentBuffer!),
  if (bar.leftBuffer != null) 'leftBuffer': _colorToJson(bar.leftBuffer!),
};

ThemeBudgetBar? _parseBudgetBar(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'budgetBar');
  _rejectUnknown(map, const {
    'spentFixed',
    'leftFixed',
    'spentBuffer',
    'leftBuffer',
  }, 'budgetBar');
  final bar = ThemeBudgetBar(
    spentFixed: _optionalColor(map, 'spentFixed', 'budgetBar'),
    leftFixed: _optionalColor(map, 'leftFixed', 'budgetBar'),
    spentBuffer: _optionalColor(map, 'spentBuffer', 'budgetBar'),
    leftBuffer: _optionalColor(map, 'leftBuffer', 'budgetBar'),
  );
  return bar.isEmpty ? null : bar;
}

Map<String, Object?> _brandToJson(ThemeBrandColors brand) => {
  if (brand.wechat != null) 'wechat': _colorToJson(brand.wechat!),
  if (brand.alipay != null) 'alipay': _colorToJson(brand.alipay!),
  if (brand.jd != null) 'jd': _colorToJson(brand.jd!),
  if (brand.meituan != null) 'meituan': _colorToJson(brand.meituan!),
  if (brand.douyin != null) 'douyin': _colorToJson(brand.douyin!),
};

Map<String, Object?> _paletteToJson(ThemePalette palette) => {
  'seed': _colorToJson(palette.seed),
  if (palette.primary != null) 'primary': _colorToJson(palette.primary!),
  if (palette.onPrimary != null) 'onPrimary': _colorToJson(palette.onPrimary!),
  if (palette.primaryContainer != null)
    'primaryContainer': _colorToJson(palette.primaryContainer!),
  if (palette.onPrimaryContainer != null)
    'onPrimaryContainer': _colorToJson(palette.onPrimaryContainer!),
  if (palette.secondary != null) 'secondary': _colorToJson(palette.secondary!),
  if (palette.onSecondary != null)
    'onSecondary': _colorToJson(palette.onSecondary!),
  if (palette.secondaryContainer != null)
    'secondaryContainer': _colorToJson(palette.secondaryContainer!),
  if (palette.onSecondaryContainer != null)
    'onSecondaryContainer': _colorToJson(palette.onSecondaryContainer!),
  if (palette.tertiary != null) 'tertiary': _colorToJson(palette.tertiary!),
  if (palette.onTertiary != null)
    'onTertiary': _colorToJson(palette.onTertiary!),
  if (palette.tertiaryContainer != null)
    'tertiaryContainer': _colorToJson(palette.tertiaryContainer!),
  if (palette.onTertiaryContainer != null)
    'onTertiaryContainer': _colorToJson(palette.onTertiaryContainer!),
  if (palette.error != null) 'error': _colorToJson(palette.error!),
  if (palette.onError != null) 'onError': _colorToJson(palette.onError!),
  if (palette.errorContainer != null)
    'errorContainer': _colorToJson(palette.errorContainer!),
  if (palette.onErrorContainer != null)
    'onErrorContainer': _colorToJson(palette.onErrorContainer!),
  if (palette.surface != null) 'surface': _colorToJson(palette.surface!),
  if (palette.onSurface != null) 'onSurface': _colorToJson(palette.onSurface!),
  if (palette.onSurfaceVariant != null)
    'onSurfaceVariant': _colorToJson(palette.onSurfaceVariant!),
  if (palette.surfaceDim != null)
    'surfaceDim': _colorToJson(palette.surfaceDim!),
  if (palette.surfaceBright != null)
    'surfaceBright': _colorToJson(palette.surfaceBright!),
  if (palette.surfaceContainerLowest != null)
    'surfaceContainerLowest': _colorToJson(palette.surfaceContainerLowest!),
  if (palette.surfaceContainerLow != null)
    'surfaceContainerLow': _colorToJson(palette.surfaceContainerLow!),
  if (palette.surfaceContainer != null)
    'surfaceContainer': _colorToJson(palette.surfaceContainer!),
  if (palette.surfaceContainerHigh != null)
    'surfaceContainerHigh': _colorToJson(palette.surfaceContainerHigh!),
  if (palette.surfaceContainerHighest != null)
    'surfaceContainerHighest': _colorToJson(palette.surfaceContainerHighest!),
  if (palette.outline != null) 'outline': _colorToJson(palette.outline!),
  if (palette.outlineVariant != null)
    'outlineVariant': _colorToJson(palette.outlineVariant!),
  if (palette.inverseSurface != null)
    'inverseSurface': _colorToJson(palette.inverseSurface!),
  if (palette.onInverseSurface != null)
    'onInverseSurface': _colorToJson(palette.onInverseSurface!),
  if (palette.inversePrimary != null)
    'inversePrimary': _colorToJson(palette.inversePrimary!),
  if (palette.shadow != null) 'shadow': _colorToJson(palette.shadow!),
  if (palette.scrim != null) 'scrim': _colorToJson(palette.scrim!),
};

String _colorToJson(int color) {
  final rgb = (color & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  return '#${rgb.toUpperCase()}';
}

(
  Map<ThemeComponentKind, ThemeComponentStyle>,
  Map<ThemeComponentKind, ThemeComponentStyle>,
)
_parseComponentStyles(Object? value) {
  if (value == null) {
    return (const {}, const {});
  }
  final map = _expectMap(value, 'componentStyles');
  _rejectUnknown(map, const {'light', 'dark'}, 'componentStyles');
  final light = _parseComponentStyleMap(map['light'], 'componentStyles.light');
  final dark = _parseComponentStyleMap(map['dark'], 'componentStyles.dark');
  if (light.isEmpty && dark.isEmpty) {
    throw const ThemeTokensError('componentStyles 至少提供一套');
  }
  return (light, dark);
}

Map<ThemePageKind, ThemePageTokens> _parsePages(Object? value) {
  if (value == null) return const {};
  final map = _expectMap(value, 'pages');
  final names = ThemePageKind.values.asNameMap();
  final result = <ThemePageKind, ThemePageTokens>{};
  for (final entry in map.entries) {
    final kind = names[entry.key];
    if (kind == null) {
      throw ThemeTokensError('pages 含未知页面 ${entry.key}');
    }
    final pageMap = _expectMap(entry.value, 'pages.${entry.key}');
    _rejectUnknown(pageMap, const {
      'light',
      'dark',
      'componentStyles',
      'background',
    }, 'pages.${entry.key}');
    final lightSeed = _pageSeed(pageMap['light'], 'pages.${entry.key}.light');
    final darkSeed = _pageSeed(pageMap['dark'], 'pages.${entry.key}.dark');
    final styles = pageMap['componentStyles'];
    var lightStyles = const <ThemeComponentKind, ThemeComponentStyle>{};
    var darkStyles = const <ThemeComponentKind, ThemeComponentStyle>{};
    if (styles != null) {
      final stylesMap = _expectMap(
        styles,
        'pages.${entry.key}.componentStyles',
      );
      _rejectUnknown(stylesMap, const {
        'light',
        'dark',
      }, 'pages.${entry.key}.componentStyles');
      lightStyles = _pageStyleMap(
        stylesMap['light'],
        'pages.${entry.key}.componentStyles.light',
        entry.key,
      );
      darkStyles = _pageStyleMap(
        stylesMap['dark'],
        'pages.${entry.key}.componentStyles.dark',
        entry.key,
      );
    }
    ThemeBackground? background;
    if (pageMap['background'] != null) {
      background = _parseBackground(
        pageMap['background'],
        where: 'pages.${entry.key}.background',
        imagePattern: RegExp('^${entry.key}\\.(png|jpg|jpeg|webp)\$'),
        imageHint: '${entry.key}.png / jpg / jpeg / webp',
      );
    }
    final page = ThemePageTokens(
      lightSeed: lightSeed,
      darkSeed: darkSeed,
      lightComponentStyles: lightStyles,
      darkComponentStyles: darkStyles,
      background: background,
    );
    if (!page.isEmpty) result[kind] = page;
  }
  return result;
}

int? _pageSeed(Object? value, String where) {
  if (value == null) return null;
  final map = _expectMap(value, where);
  _rejectUnknown(map, const {'seed'}, where);
  final seed = map['seed'];
  if (seed == null) {
    throw ThemeTokensError('$where.seed 不能为空');
  }
  return _parseColor(seed, '$where.seed');
}

Map<ThemeComponentKind, ThemeComponentStyle> _pageStyleMap(
  Object? value,
  String where,
  String pageName,
) {
  if (value == null) return const {};
  final map = _expectMap(value, where);
  for (final forbidden in const ['appBar', 'navigation']) {
    if (map.containsKey(forbidden)) {
      throw ThemeTokensError(
        'pages.$pageName.componentStyles 不允许覆盖 $forbidden',
      );
    }
  }
  return _parseComponentStyleMap(value, where);
}

Map<ThemeComponentKind, ThemeComponentStyle> _parseComponentStyleMap(
  Object? value,
  String where,
) {
  if (value == null) return const {};
  final map = _expectMap(value, where);
  final result = <ThemeComponentKind, ThemeComponentStyle>{};
  for (final entry in map.entries) {
    final kind = _componentKindNames[entry.key];
    if (kind == null) {
      throw ThemeTokensError('$where 含未知组件 ${entry.key}');
    }
    result[kind] = _parseComponentStyle(
      entry.value,
      kind,
      '$where.${entry.key}',
    );
  }
  return result;
}

ThemeComponentStyle _parseComponentStyle(
  Object? value,
  ThemeComponentKind kind,
  String where,
) {
  final map = _expectMap(value, where);
  final allowed = _componentStyleFields[kind]!;
  _rejectUnknown(map, allowed, where);

  int? color(String key) => _optionalColor(map, key, where);

  double? number(String key, double min, double max) {
    final value = map[key];
    if (value == null) return null;
    if (value is! num) {
      throw ThemeTokensError('$where.$key 必须是数字');
    }
    final result = value.toDouble();
    if (result < min || result > max) {
      throw ThemeTokensError('$where.$key 必须在 $min~$max 之间');
    }
    return result;
  }

  final weightValue = map['fontWeight'];
  int? weight;
  if (weightValue != null) {
    if (weightValue is! int ||
        weightValue < 100 ||
        weightValue > 900 ||
        weightValue % 100 != 0) {
      throw ThemeTokensError('$where.fontWeight 必须是 100~900 的整百数');
    }
    weight = weightValue;
  }

  return ThemeComponentStyle(
    background: color('background'),
    foreground: color('foreground'),
    border: color('border'),
    borderWidth: number('borderWidth', 0, 8),
    radius: number('radius', 0, 48),
    opacity: number('opacity', 0.2, 1),
    blur: number('blur', 0, 40),
    height: number('height', 24, 120),
    paddingX: number('paddingX', 0, 48),
    paddingY: number('paddingY', 0, 48),
    fontSize: number('fontSize', 8, 72),
    fontWeight: weight,
    iconSize: number('iconSize', 8, 48),
  );
}

ThemePalette? _parsePalette(Object? value, String where) {
  if (value == null) return null;
  final map = _expectMap(value, where);
  _rejectUnknown(map, _paletteFields, where);
  final seed = map['seed'];
  if (seed == null) {
    throw ThemeTokensError('$where.seed 不能为空');
  }
  return ThemePalette(
    seed: _parseColor(seed, '$where.seed'),
    primary: _optionalColor(map, 'primary', where),
    onPrimary: _optionalColor(map, 'onPrimary', where),
    primaryContainer: _optionalColor(map, 'primaryContainer', where),
    onPrimaryContainer: _optionalColor(map, 'onPrimaryContainer', where),
    secondary: _optionalColor(map, 'secondary', where),
    onSecondary: _optionalColor(map, 'onSecondary', where),
    secondaryContainer: _optionalColor(map, 'secondaryContainer', where),
    onSecondaryContainer: _optionalColor(map, 'onSecondaryContainer', where),
    tertiary: _optionalColor(map, 'tertiary', where),
    onTertiary: _optionalColor(map, 'onTertiary', where),
    tertiaryContainer: _optionalColor(map, 'tertiaryContainer', where),
    onTertiaryContainer: _optionalColor(map, 'onTertiaryContainer', where),
    error: _optionalColor(map, 'error', where),
    onError: _optionalColor(map, 'onError', where),
    errorContainer: _optionalColor(map, 'errorContainer', where),
    onErrorContainer: _optionalColor(map, 'onErrorContainer', where),
    surface: _optionalColor(map, 'surface', where),
    onSurface: _optionalColor(map, 'onSurface', where),
    onSurfaceVariant: _optionalColor(map, 'onSurfaceVariant', where),
    surfaceDim: _optionalColor(map, 'surfaceDim', where),
    surfaceBright: _optionalColor(map, 'surfaceBright', where),
    surfaceContainerLowest: _optionalColor(
      map,
      'surfaceContainerLowest',
      where,
    ),
    surfaceContainerLow: _optionalColor(map, 'surfaceContainerLow', where),
    surfaceContainer: _optionalColor(map, 'surfaceContainer', where),
    surfaceContainerHigh: _optionalColor(map, 'surfaceContainerHigh', where),
    surfaceContainerHighest: _optionalColor(
      map,
      'surfaceContainerHighest',
      where,
    ),
    outline: _optionalColor(map, 'outline', where),
    outlineVariant: _optionalColor(map, 'outlineVariant', where),
    inverseSurface: _optionalColor(map, 'inverseSurface', where),
    onInverseSurface: _optionalColor(map, 'onInverseSurface', where),
    inversePrimary: _optionalColor(map, 'inversePrimary', where),
    shadow: _optionalColor(map, 'shadow', where),
    scrim: _optionalColor(map, 'scrim', where),
  );
}

ThemeBrandColors? _parseBrand(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'brand');
  _rejectUnknown(map, _brandFields, 'brand');
  return ThemeBrandColors(
    wechat: _optionalColor(map, 'wechat', 'brand'),
    alipay: _optionalColor(map, 'alipay', 'brand'),
    jd: _optionalColor(map, 'jd', 'brand'),
    meituan: _optionalColor(map, 'meituan', 'brand'),
    douyin: _optionalColor(map, 'douyin', 'brand'),
  );
}

ThemeShape _parseShape(Object? value) {
  if (value == null) return const ThemeShape();
  final map = _expectMap(value, 'shape');
  _rejectUnknown(map, _shapeFields, 'shape');
  double radius(String key, double fallback) {
    final value = map[key];
    if (value == null) return fallback;
    if (value is! num) {
      throw ThemeTokensError('shape.$key 必须是数字');
    }
    final radius = value.toDouble();
    if (radius < 0 || radius > 48) {
      throw ThemeTokensError('shape.$key 必须在 0~48 之间');
    }
    return radius;
  }

  final scale = map['scale'];
  if (scale != null && scale is! num) {
    throw const ThemeTokensError('shape.scale 必须是数字');
  }
  final scaleValue = (scale as num?)?.toDouble() ?? 1.0;
  if (scaleValue < 0.5 || scaleValue > 2.0) {
    throw const ThemeTokensError('shape.scale 必须在 0.5~2.0 之间');
  }

  return ThemeShape(
    buttonRadius: radius('buttonRadius', 12),
    cardRadius: radius('cardRadius', 20),
    dialogRadius: radius('dialogRadius', 24),
    sheetRadius: radius('sheetRadius', 28),
    inputRadius: radius('inputRadius', 12),
    tileRadius: radius('tileRadius', 16),
    chipRadius: radius('chipRadius', 12),
    navigationRadius: radius('navigationRadius', 28),
    snackbarRadius: radius('snackbarRadius', 14),
    fabRadius: radius('fabRadius', 28),
    panelRadius: radius('panelRadius', 24),
    smallRadius: radius('smallRadius', 6),
    scale: scaleValue,
  );
}

ThemeSpacing? _parseSpacing(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'spacing');
  _rejectUnknown(map, _spacingFields, 'spacing');

  double number(String key, double fallback, double min, double max) {
    final value = map[key];
    if (value == null) return fallback;
    if (value is! num) {
      throw ThemeTokensError('spacing.$key 必须是数字');
    }
    final result = value.toDouble();
    if (result < min || result > max) {
      throw ThemeTokensError('spacing.$key 必须在 $min~$max 之间');
    }
    return result;
  }

  return ThemeSpacing(
    pagePadding: number('pagePadding', 20, 8, 40),
    sectionGap: number('sectionGap', 24, 8, 48),
    cardPadding: number('cardPadding', 16, 8, 32),
    itemGap: number('itemGap', 12, 4, 28),
    scale: number('scale', 1.0, 0.8, 1.25),
    cardMaxWidth: number('cardMaxWidth', 0, 0, 600),
  );
}

ThemeTypography? _parseTypography(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'typography');
  _rejectUnknown(map, _typographyFields, 'typography');

  final fontFamily = _optionalText(map, 'fontFamily');
  final fontFile = _optionalText(map, 'fontFile');
  if (fontFile != null && !_fontFilePattern.hasMatch(fontFile)) {
    throw const ThemeTokensError('typography.fontFile 必须是包内的 .ttf / .otf 文件名');
  }
  final fallbackValue = map['fontFamilyFallback'];
  final fallback = <String>[];
  if (fallbackValue != null) {
    if (fallbackValue is! List || fallbackValue.length > 4) {
      throw const ThemeTokensError(
        'typography.fontFamilyFallback 必须是最多 4 项的数组',
      );
    }
    for (final item in fallbackValue) {
      if (item is! String) {
        throw const ThemeTokensError(
          'typography.fontFamilyFallback 每一项都必须是字符串',
        );
      }
      final trimmed = item.trim();
      if (trimmed.isEmpty || trimmed.length > 64) {
        throw const ThemeTokensError(
          'typography.fontFamilyFallback 每项长度必须是 1~64',
        );
      }
      fallback.add(trimmed);
    }
  }

  int? weight(String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! int || value < 100 || value > 900 || value % 100 != 0) {
      throw ThemeTokensError('typography.$key 必须是 100~900 的整百数');
    }
    return value;
  }

  double? size(String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! num) {
      throw ThemeTokensError('typography.$key 必须是数字');
    }
    final size = value.toDouble();
    if (size < 8 || size > 72) {
      throw ThemeTokensError('typography.$key 必须在 8~72 之间');
    }
    return size;
  }

  return ThemeTypography(
    fontFamily: fontFamily,
    fontFamilyFallback: List.unmodifiable(fallback),
    fontFile: fontFile,
    displayWeight: weight('displayWeight'),
    headlineWeight: weight('headlineWeight'),
    titleWeight: weight('titleWeight'),
    bodyWeight: weight('bodyWeight'),
    labelWeight: weight('labelWeight'),
    displaySize: size('displaySize'),
    titleSize: size('titleSize'),
    subtitleSize: size('subtitleSize'),
    bodySize: size('bodySize'),
    captionSize: size('captionSize'),
    labelSize: size('labelSize'),
  );
}

ThemeComponents? _parseComponents(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'components');
  _rejectUnknown(map, _componentsFields, 'components');

  final center = map['appBarCenterTitle'];
  if (center != null && center is! bool) {
    throw const ThemeTokensError('components.appBarCenterTitle 必须是布尔值');
  }

  double number(String key, double fallback, double min, double max) {
    final value = map[key];
    if (value == null) return fallback;
    if (value is! num) {
      throw ThemeTokensError('components.$key 必须是数字');
    }
    final result = value.toDouble();
    if (result < min || result > max) {
      throw ThemeTokensError('components.$key 必须在 $min~$max 之间');
    }
    return result;
  }

  final transitionsValue = map['pageTransitions'];
  final transitions = ThemePageTransitions.values.asNameMap();
  if (transitionsValue != null &&
      (transitionsValue is! String || transitions[transitionsValue] == null)) {
    throw const ThemeTokensError(
      'components.pageTransitions 只能是 material 或 cupertino',
    );
  }
  final pageTransitions = transitionsValue == null
      ? ThemePageTransitions.material
      : transitions[transitionsValue as String]!;

  final controlValue = map['controlStyle'];
  final controlStyles = ThemeControlStyle.values.asNameMap();
  if (controlValue != null &&
      (controlValue is! String || controlStyles[controlValue] == null)) {
    throw const ThemeTokensError(
      'components.controlStyle 只能是 material 或 cupertino',
    );
  }
  final controlStyle = controlValue == null
      ? ThemeControlStyle.material
      : controlStyles[controlValue as String]!;

  // 旧主题包的 `components.shell` 已移出外观主题，骨架改由界面偏好单独
  // 选择；这里只保留取值校验，解析后丢弃，导入旧包不会报错。
  final shellValue = map['shell'];
  const legacyShells = {'ledger', 'compact', 'ios'};
  if (shellValue != null &&
      (shellValue is! String || !legacyShells.contains(shellValue))) {
    throw const ThemeTokensError('components.shell 只能是 ledger、compact 或 ios');
  }

  return ThemeComponents(
    appBarCenterTitle: center as bool? ?? false,
    buttonMinHeight: number('buttonMinHeight', 48, 32, 72),
    buttonPaddingX: number('buttonPaddingX', 20, 8, 40),
    buttonPaddingY: number('buttonPaddingY', 13, 6, 28),
    pageTransitions: pageTransitions,
    controlStyle: controlStyle,
  );
}

ThemeEffects? _parseEffects(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'effects');
  _rejectUnknown(map, _effectsFields, 'effects');

  double effect(String key, double fallback, double min, double max) {
    final value = map[key];
    if (value == null) return fallback;
    if (value is! num) {
      throw ThemeTokensError('effects.$key 必须是数字');
    }
    final number = value.toDouble();
    if (number < min || number > max) {
      throw ThemeTokensError('effects.$key 必须在 $min~$max 之间');
    }
    return number;
  }

  double? optionalEffect(String key, double min, double max) {
    final value = map[key];
    if (value == null) return null;
    if (value is! num) {
      throw ThemeTokensError('effects.$key 必须是数字');
    }
    final number = value.toDouble();
    if (number < min || number > max) {
      throw ThemeTokensError('effects.$key 必须在 $min~$max 之间');
    }
    return number;
  }

  return ThemeEffects(
    surfaceOpacity: effect('surfaceOpacity', 1.0, 0.2, 1.0),
    blurSigma: effect('blurSigma', 0.0, 0.0, 40.0),
    shadowOpacity: effect('shadowOpacity', 0.0, 0.0, 1.0),
    shadowBlur: effect('shadowBlur', 0.0, 0.0, 40.0),
    shadowOffsetY: effect('shadowOffsetY', 0.0, -20.0, 20.0),
    navigationSurfaceOpacity: optionalEffect(
      'navigationSurfaceOpacity',
      0.2,
      1.0,
    ),
    navigationBlurSigma: optionalEffect('navigationBlurSigma', 0.0, 40.0),
  );
}

ThemeTrayGlass? _parseTrayGlass(Object? value) {
  if (value == null) return null;
  final map = _expectMap(value, 'trayGlass');
  _rejectUnknown(map, _trayGlassFields, 'trayGlass');

  double number(
    Map<String, Object?> source,
    String key,
    String where,
    double fallback,
    double min,
    double max,
  ) {
    final raw = source[key];
    if (raw == null) return fallback;
    if (raw is! num) {
      throw ThemeTokensError('$where.$key 必须是数字');
    }
    final result = raw.toDouble();
    if (result < min || result > max) {
      throw ThemeTokensError('$where.$key 必须在 $min~$max 之间');
    }
    return result;
  }

  final regularValue = map['regular'];
  ThemeRegularTrayGlass? regular;
  if (regularValue != null) {
    const fallback = ThemeRegularTrayGlass();
    final regularMap = _expectMap(regularValue, 'trayGlass.regular');
    _rejectUnknown(regularMap, _regularTrayGlassFields, 'trayGlass.regular');
    regular = fallback.copyWith(
      opacity: number(
        regularMap,
        'opacity',
        'trayGlass.regular',
        fallback.opacity,
        0.2,
        1.0,
      ),
      blur: number(
        regularMap,
        'blur',
        'trayGlass.regular',
        fallback.blur,
        0,
        40,
      ),
      saturation: number(
        regularMap,
        'saturation',
        'trayGlass.regular',
        fallback.saturation,
        0.5,
        2.5,
      ),
    );
  }

  final liquidValue = map['liquid'];
  var clear = ThemeLiquidTrayGlass.clearDefaults;
  var standard = ThemeLiquidTrayGlass.standardDefaults;
  var rich = ThemeLiquidTrayGlass.richDefaults;
  if (liquidValue != null) {
    final liquidMap = _expectMap(liquidValue, 'trayGlass.liquid');
    _rejectUnknown(liquidMap, _liquidTrayGlassFields, 'trayGlass.liquid');

    ThemeLiquidTrayGlass parsePreset(
      String key,
      ThemeLiquidTrayGlass fallback,
    ) {
      final raw = liquidMap[key];
      if (raw == null) return fallback;
      final where = 'trayGlass.liquid.$key';
      final presetMap = _expectMap(raw, where);
      _rejectUnknown(presetMap, _liquidTrayGlassStyleFields, where);
      return fallback.copyWith(
        opacity: number(
          presetMap,
          'opacity',
          where,
          fallback.opacity,
          0.08,
          0.72,
        ),
        refraction: number(
          presetMap,
          'refraction',
          where,
          fallback.refraction,
          0,
          1,
        ),
        dispersion: number(
          presetMap,
          'dispersion',
          where,
          fallback.dispersion,
          0,
          1,
        ),
        frost: number(presetMap, 'frost', where, fallback.frost, 0, 16),
        highlight: number(
          presetMap,
          'highlight',
          where,
          fallback.highlight,
          0,
          1.5,
        ),
        saturation: number(
          presetMap,
          'saturation',
          where,
          fallback.saturation,
          0.5,
          2.5,
        ),
      );
    }

    clear = parsePreset('clear', clear);
    standard = parsePreset('standard', standard);
    rich = parsePreset('rich', rich);
  }

  return ThemeTrayGlass(
    regular: regular,
    clear: clear,
    standard: standard,
    rich: rich,
  );
}

Map<ThemeComponentKind, String> _parseComponentImages(Object? value) {
  if (value == null) return const {};
  if (value is! Map) {
    throw const ThemeTokensError('componentImages 必须是对象');
  }
  final result = <ThemeComponentKind, String>{};
  for (final entry in value.entries) {
    final key = entry.key;
    final kind = key is String ? _componentKindNames[key] : null;
    if (kind == null || !_componentImageKinds.contains(kind)) {
      throw ThemeTokensError('componentImages 不支持 ${entry.key}');
    }
    final name = entry.value;
    if (name is! String ||
        !_componentImageName.hasMatch(name) ||
        !name.startsWith('${kind.name}.')) {
      throw ThemeTokensError(
        'componentImages.${entry.key} 必须是 ${kind.name}.png / jpg / webp',
      );
    }
    result[kind] = name;
  }
  return result;
}

ThemeBackground? _parseBackground(
  Object? value, {
  String where = 'background',
  RegExp? imagePattern,
  String? imageHint,
}) {
  if (value == null) return null;
  final map = _expectMap(value, where);
  _rejectUnknown(map, _backgroundFields, where);

  final motifValue = map['motif'];
  if (motifValue != null) {
    if (motifValue is! String || _motifNames[motifValue] == null) {
      throw ThemeTokensError('$where.motif 只能是 none 或 deep-whale');
    }
  }
  final opacityValue = map['opacity'];
  double opacity = 1.0;
  if (opacityValue != null) {
    if (opacityValue is! num) {
      throw ThemeTokensError('$where.opacity 必须是数字');
    }
    opacity = opacityValue.toDouble();
    if (opacity < 0 || opacity > 1) {
      throw ThemeTokensError('$where.opacity 必须在 0~1 之间');
    }
  }
  final blurValue = map['blur'];
  double blur = 0;
  if (blurValue != null) {
    if (blurValue is! num) {
      throw ThemeTokensError('$where.blur 必须是数字');
    }
    blur = blurValue.toDouble();
    if (blur < 0 || blur > 40) {
      throw ThemeTokensError('$where.blur 必须在 0~40 之间');
    }
  }

  final pattern = imagePattern ?? _imagePattern;
  final hint = imageHint ?? 'background.png / jpg / jpeg / webp';
  final imageValue = map['image'];
  String? image;
  if (imageValue != null) {
    if (imageValue is! String || !pattern.hasMatch(imageValue)) {
      throw ThemeTokensError('$where.image 必须是 $hint');
    }
    image = imageValue;
  }
  final hasImageField = [
    'imageFit',
    'imageOpacity',
    'scrim',
    'scrimOpacity',
  ].any(map.containsKey);
  if (image == null && hasImageField) {
    throw ThemeTokensError('$where 的图片参数需要同时提供 image');
  }

  final fitValue = map['imageFit'];
  ThemeImageFit fit = ThemeImageFit.cover;
  if (fitValue != null) {
    if (fitValue is! String) {
      throw ThemeTokensError('$where.imageFit 必须是字符串');
    }
    final parsed = ThemeImageFit.values.asNameMap()[fitValue];
    if (parsed == null) {
      throw ThemeTokensError('$where.imageFit 只能是 cover 或 contain');
    }
    fit = parsed;
  }

  double opacityField(String key, double fallback) {
    final value = map[key];
    if (value == null) return fallback;
    if (value is! num) {
      throw ThemeTokensError('$where.$key 必须是数字');
    }
    final result = value.toDouble();
    if (result < 0 || result > 1) {
      throw ThemeTokensError('$where.$key 必须在 0~1 之间');
    }
    return result;
  }

  return ThemeBackground(
    motif: motifValue == null ? ThemeMotif.none : _motifNames[motifValue]!,
    opacity: opacity,
    blur: blur,
    color: _optionalColor(map, 'color', where),
    accent: _optionalColor(map, 'accent', where),
    gradientStrength: opacityField('gradientStrength', 1),
    image: image,
    imageFit: fit,
    imageOpacity: opacityField('imageOpacity', 1),
    scrim: _optionalColor(map, 'scrim', where),
    scrimOpacity: opacityField('scrimOpacity', 0.45),
  );
}

double _parseTextScale(Object? value) {
  if (value == null) return 1;
  if (value is! num) {
    throw const ThemeTokensError('textScale 必须是数字');
  }
  final scale = value.toDouble();
  if (scale < 0.85 || scale > 1.3) {
    throw const ThemeTokensError('textScale 必须在 0.85~1.3 之间');
  }
  return scale;
}

String? _optionalText(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! String) {
    throw ThemeTokensError('$key 必须是字符串');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > 64) {
    throw ThemeTokensError('$key 最长 64 个字符');
  }
  return trimmed;
}

int? _optionalColor(Map<String, Object?> map, String key, String where) {
  final value = map[key];
  if (value == null) return null;
  return _parseColor(value, '$where.$key');
}

int _parseColor(Object? value, String where) {
  if (value is! String || !_colorPattern.hasMatch(value)) {
    throw ThemeTokensError('$where 必须是 #RRGGBB');
  }
  return 0xFF000000 | int.parse(value.substring(1), radix: 16);
}

String _expectString(Map<String, Object?> map, String key, String where) {
  final value = map[key];
  if (value is! String) {
    throw ThemeTokensError('$where.$key 必须是字符串');
  }
  return value;
}

Map<String, Object?> _expectMap(Object? value, String where) {
  if (value is Map<String, dynamic>) return value;
  throw ThemeTokensError('$where 必须是对象');
}

void _rejectUnknown(
  Map<String, Object?> map,
  Set<String> allowed,
  String where,
) {
  for (final key in map.keys) {
    if (!allowed.contains(key)) {
      throw ThemeTokensError('$where 含未知字段 $key');
    }
  }
}
