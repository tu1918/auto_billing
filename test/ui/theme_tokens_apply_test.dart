import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_page_transitions.dart';

const sample = '''
{
  "schema": 1,
  "id": "ink-wash",
  "name": "水墨",
  "version": 1,
  "light": {
    "seed": "#123E35",
    "surface": "#FFF3E0",
    "onSurface": "#20140A",
    "onSurfaceVariant": "#5D4037",
    "outline": "#8D6E63",
    "surfaceContainerHighest": "#EADBC8"
  },
  "dark": {"seed": "#9BD4BD", "surface": "#111915"},
  "shape": {"buttonRadius": 10, "cardRadius": 18, "dialogRadius": 22, "sheetRadius": 26},
  "textScale": 1.05
}
''';

const extended = '''{
  "schema": 1,
  "id": "ext",
  "name": "扩展",
  "version": 1,
  "light": {"seed": "#123E35"},
  "shape": {
    "buttonRadius": 10,
    "cardRadius": 18,
    "dialogRadius": 22,
    "sheetRadius": 26,
    "inputRadius": 11,
    "tileRadius": 15,
    "chipRadius": 9,
    "navigationRadius": 30,
    "snackbarRadius": 13,
    "fabRadius": 26,
    "panelRadius": 23,
    "smallRadius": 5,
    "scale": 1.2
  },
  "typography": {
    "fontFamily": "Noto Sans SC",
    "fontFamilyFallback": ["sans-serif"],
    "titleWeight": 600,
    "bodyWeight": 400
  },
  "textScale": 1.05,
  "effects": {
    "surfaceOpacity": 0.82,
    "blurSigma": 18,
    "shadowOpacity": 0.2,
    "shadowBlur": 24,
    "shadowOffsetY": 8
  }
}
''';

const roles = '''
{
  "schema": 1,
  "id": "roles",
  "name": "角色",
  "version": 1,
  "light": {"seed": "#123E35"},
  "typography": {"titleSize": 17, "bodySize": 17, "captionSize": 13},
  "components": {
    "appBarCenterTitle": true,
    "buttonMinHeight": 50,
    "buttonPaddingX": 20,
    "buttonPaddingY": 14,
    "pageTransitions": "cupertino",
    "controlStyle": "cupertino"
  },
  "effects": {
    "navigationSurfaceOpacity": 0.94,
    "navigationBlurSigma": 10
  }
}
''';

const brandTheme = '''
{
  "schema": 1,
  "id": "brand",
  "name": "品牌",
  "version": 1,
  "light": {"seed": "#123E35"},
  "brand": {"wechat": "#00AA00", "douyin": "#000000"}
}
''';

const semanticColorRoles = '''
{
  "schema": 1,
  "id": "semantic-colors",
  "name": "颜色角色",
  "version": 1,
  "light": {
    "seed": "#6EB0E8",
    "primary": "#3B6187",
    "onPrimary": "#FFFFFF"
  }
}
''';

void main() {
  test('不传 token 时保持现有配色', () {
    expect(buildLedgerTheme().colorScheme.primary, const Color(0xFF123E35));
    expect(
      buildLedgerTheme(Brightness.dark).colorScheme.surface,
      const Color(0xFF111915),
    );
  });

  test('TabBar 选中文字用主色，浅色 AppBar 上仍然可读', () {
    for (final brightness in Brightness.values) {
      final theme = buildLedgerTheme(brightness);
      expect(theme.tabBarTheme.labelColor, theme.colorScheme.primary);
      expect(theme.tabBarTheme.labelColor, isNot(theme.colorScheme.onPrimary));
    }
  });

  test('默认主按钮直接填充主题种子色，而不是生成的重点色', () {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(semanticColorRoles),
    );
    final button = theme.filledButtonTheme.style!;

    expect(theme.colorScheme.primary, const Color(0xFF3B6187));
    expect(button.backgroundColor?.resolve({}), const Color(0xFF6EB0E8));
    expect(button.foregroundColor?.resolve({}), LedgerColors.ink);
  });

  test('不传 token 时形状与效果沿用原值', () {
    final theme = buildLedgerTheme();
    final shapes = theme.extension<LedgerShapes>()!;
    expect(shapes.scale, 1);
    expect(shapes.card, 20);
    expect(shapes.tile, 16);
    expect(shapes.chip, 12);
    final effects = theme.extension<LedgerEffects>()!;
    expect(effects.surfaceOpacity, 1);
    expect(effects.blurSigma, 0);
    expect(effects.shadowOpacity, 0);
    expect(theme.cardTheme.color, const Color(0xFFFFFFFF));
    expect(theme.cardTheme.elevation, 0);
  });

  test('token 覆盖 surface/onSurface、常用角色与卡片圆角', () {
    final tokens = parseThemeTokens(sample);
    final theme = buildLedgerTheme(Brightness.light, tokens);
    expect(theme.colorScheme.surface, const Color(0xFFFFF3E0));
    expect(theme.colorScheme.onSurface, const Color(0xFF20140A));
    expect(theme.colorScheme.onSurfaceVariant, const Color(0xFF5D4037));
    expect(theme.colorScheme.outline, const Color(0xFF8D6E63));
    expect(theme.colorScheme.surfaceContainerHighest, const Color(0xFFEADBC8));
    final shape = theme.cardTheme.shape! as RoundedSuperellipseBorder;
    expect(shape.borderRadius, BorderRadius.circular(18));
  });

  test('只提供亮色包时，暗色模式回退内置暗色调色板', () {
    final theme = buildLedgerTheme(Brightness.dark, parseThemeTokens(sample));
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.surface, const Color(0xFF111915));
  });

  test('textScale 缩放整套文字', () {
    final plain = buildLedgerTheme();
    final scaled = buildLedgerTheme(Brightness.light, parseThemeTokens(sample));
    expect(
      scaled.textTheme.titleLarge!.fontSize,
      closeTo(plain.textTheme.titleLarge!.fontSize! * 1.05, 0.001),
    );
    final localized = ThemeData.localize(scaled, scaled.typography.englishLike);
    expect(localized.textTheme.bodyMedium!.fontSize, closeTo(14 * 1.05, 0.001));
  });

  test('字体、扩展圆角与效果 token 生效', () {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(extended),
    );
    expect(theme.textTheme.titleLarge!.fontFamily, 'Noto Sans SC');
    expect(theme.textTheme.titleLarge!.fontWeight, FontWeight.w600);
    expect(theme.textTheme.bodyMedium!.fontWeight, FontWeight.w400);
    expect(theme.textTheme.titleLarge!.fontFamilyFallback, ['sans-serif']);

    final shapes = theme.extension<LedgerShapes>()!;
    expect(shapes.tile, closeTo(15 * 1.2, 0.001));
    expect(shapes.small, closeTo(5 * 1.2, 0.001));
    expect(shapes.circular(10).topLeft.x, closeTo(12, 0.001));

    final effects = theme.extension<LedgerEffects>()!;
    expect(effects.surfaceOpacity, 0.82);
    expect(effects.blurSigma, 18);
    expect(theme.cardTheme.color!.a, closeTo(0.82, 0.001));
    expect(theme.cardTheme.elevation, 2);
    expect(theme.dialogTheme.backgroundColor!.a, closeTo(0.82, 0.001));

    final typeScale = theme.extension<LedgerTypeScale>()!;
    expect(typeScale.call(10), closeTo(10.5, 0.001));
  });

  test('品牌色可以被主题覆盖', () {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(brandTheme),
    );
    final brands = theme.extension<LedgerBrandColors>()!;
    expect(brands.wechat, const Color(0xFF00AA00));
    expect(brands.douyin, const Color(0xFF000000));
    expect(brands.alipay, const Color(0xFF1677FF));
  });

  test('排版角色、组件形态与导航效果按 token 生效', () {
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(roles));
    expect(theme.textTheme.titleLarge!.fontSize, 17);
    expect(theme.textTheme.bodyMedium!.fontSize, 17);
    expect(theme.textTheme.bodySmall!.fontSize, 13);
    expect(theme.appBarTheme.centerTitle, isTrue);

    final button = theme.filledButtonTheme.style!;
    expect(button.minimumSize!.resolve({}), const Size(48, 50));
    expect(
      button.padding!.resolve({}),
      const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    );
    final androidTransition =
        theme.pageTransitionsTheme.builders[TargetPlatform.android];
    expect(androidTransition, isA<LedgerBackdropPageTransitionsBuilder>());
    expect(
      (androidTransition! as LedgerBackdropPageTransitionsBuilder).inner,
      isA<CupertinoPageTransitionsBuilder>(),
    );

    final effects = theme.extension<LedgerEffects>()!;
    expect(effects.surfaceOpacity, 1);
    expect(effects.blurSigma, 0);
    expect(effects.navigationSurfaceOpacity, 0.94);
    expect(effects.hasNavigationBlur, isTrue);
    expect(theme.extension<LedgerComponents>()!.usesCupertinoControls, isTrue);
  });

  test('运行时字体 family 覆盖主题声明的系统字体', () {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(extended),
      'flowledger-theme-ext',
    );
    expect(theme.textTheme.titleLarge!.fontFamily, 'flowledger-theme-ext');
    expect(theme.textTheme.bodyMedium!.fontFamily, 'flowledger-theme-ext');
    expect(theme.textTheme.titleLarge!.fontFamilyFallback, ['sans-serif']);
  });

  test('中性种子色算出灰阶主色，彩色种子仍保留色相', () {
    const neutralTheme = '''
{
  "schema": 1,
  "id": "neutral",
  "name": "线稿",
  "version": 1,
  "light": {"seed": "#808080"},
  "dark": {"seed": "#808080"}
}
''';
    int channel(int argb, int shift) => (argb >> shift) & 0xFF;
    for (final brightness in Brightness.values) {
      final theme = buildLedgerTheme(
        brightness,
        parseThemeTokens(neutralTheme),
      );
      final argb = theme.colorScheme.primary.toARGB32();
      expect(channel(argb, 16), channel(argb, 8));
      expect(channel(argb, 8), channel(argb, 0));
    }

    final colored = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(sample),
    );
    final argb = colored.colorScheme.primary.toARGB32();
    expect(
      {channel(argb, 16), channel(argb, 8), channel(argb, 0)}.length,
      greaterThan(1),
    );
  });

  test('间距 token 影响密度与页面间距', () {
    const shellTheme = '''
{
  "schema": 1,
  "id": "shell-test",
  "name": "骨架",
  "version": 1,
  "light": {"seed": "#123E35"},
  "spacing": {"pagePadding": 18, "sectionGap": 22, "cardPadding": 14, "itemGap": 10, "scale": 1.1}
}
''';
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(shellTheme),
    );

    final spacing = theme.extension<LedgerSpacing>()!;
    expect(spacing.pagePadding, closeTo(19.8, 0.001));
    expect(spacing.sectionGap, closeTo(24.2, 0.001));
    expect(spacing.cardPadding, closeTo(15.4, 0.001));
    expect(spacing.itemGap, closeTo(11, 0.001));
    expect(theme.visualDensity.horizontal, closeTo(0.4, 0.001));
    expect(theme.visualDensity.vertical, closeTo(0.4, 0.001));
  });
}
