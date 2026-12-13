import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

const sample = '''
{
  "schema": 2,
  "id": "styles",
  "name": "组件",
  "version": 1,
  "light": {
    "seed": "#123E35",
    "surface": "#F4F6F2",
    "onSurface": "#17231F"
  },
  "dark": {"seed": "#9BD4BD"},
  "componentStyles": {
    "light": {
      "appBar": {"background": "#101820", "foreground": "#F2F6F2", "opacity": 0.9, "height": 64, "fontSize": 22, "fontWeight": 700},
      "card": {"background": "#112233", "border": "#445566", "borderWidth": 2, "radius": 30, "opacity": 0.7, "blur": 8},
      "button": {"background": "#7FD4B4", "foreground": "#06231B", "radius": 14, "height": 56, "paddingX": 24, "paddingY": 16, "fontSize": 15, "fontWeight": 600},
      "chip": {"background": "#22303D", "foreground": "#CFE3DA", "radius": 10, "paddingX": 12, "fontSize": 13},
      "input": {"background": "#1B2632", "border": "#3A4A58", "borderWidth": 1, "radius": 12, "paddingX": 14, "paddingY": 12},
      "dialog": {"background": "#17222D", "foreground": "#EDF4F0", "radius": 24, "opacity": 0.96, "paddingX": 20, "paddingY": 18},
      "sheet": {"background": "#141F29", "radius": 28, "opacity": 0.98},
      "listTile": {"background": "#1A2530", "foreground": "#E6EFEA", "radius": 14, "opacity": 0.9, "paddingX": 12},
      "money": {"foreground": "#AA0000", "fontSize": 40, "fontWeight": 800}
    },
    "dark": {
      "card": {"background": "#101820", "radius": 22}
    }
  }
}
''';

void main() {
  test('组件覆盖落到对应子主题且不串台', () {
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(sample));

    expect(
      theme.appBarTheme.backgroundColor,
      const Color(0xFF101820).withValues(alpha: 0.9),
    );
    expect(theme.appBarTheme.foregroundColor, const Color(0xFFF2F6F2));
    expect(theme.appBarTheme.toolbarHeight, 64);
    expect(theme.appBarTheme.titleTextStyle?.fontSize, 22);
    expect(theme.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w700);

    final cardShape = theme.cardTheme.shape! as RoundedSuperellipseBorder;
    expect(cardShape.borderRadius, BorderRadius.circular(30));
    expect(cardShape.side.color, const Color(0xFF445566));
    expect(cardShape.side.width, 2);

    final button = theme.filledButtonTheme.style!;
    expect(button.minimumSize!.resolve({}), const Size(48, 56));
    expect(
      button.padding!.resolve({}),
      const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    );
    expect(
      (button.shape!.resolve({})! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(14),
      reason: '卡片圆角 30 不能泄漏到按钮',
    );

    expect(theme.chipTheme.backgroundColor, const Color(0xFF22303D));
    expect(theme.inputDecorationTheme.fillColor, const Color(0xFF1B2632));
    expect(
      theme.dialogTheme.backgroundColor,
      const Color(0xFF17222D).withValues(alpha: 0.96),
    );
    expect(
      theme.bottomSheetTheme.backgroundColor,
      const Color(0xFF141F29).withValues(alpha: 0.98),
    );
    expect(theme.listTileTheme.textColor, const Color(0xFFE6EFEA));
  });

  test('亮/暗两套组件样式互不影响', () {
    final tokens = parseThemeTokens(sample);
    final dark = buildLedgerTheme(Brightness.dark, tokens);
    final darkCard = dark.cardTheme.shape! as RoundedSuperellipseBorder;
    expect(darkCard.borderRadius, BorderRadius.circular(22));
    expect(dark.appBarTheme.backgroundColor, isNot(const Color(0xFF101820)));
  });

  test('旧全局按钮尺寸是缺省基准，组件覆盖存在时优先', () {
    const legacy = '''
{
  "schema": 2, "id": "legacy-button", "name": "旧按钮", "version": 1,
  "light": {"seed": "#123E35"},
  "components": {"buttonMinHeight": 40, "buttonPaddingX": 18, "buttonPaddingY": 10}
}
''';
    final inherited = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(legacy),
    );
    expect(
      inherited.filledButtonTheme.style!.minimumSize!.resolve({}),
      const Size(48, 40),
    );
    expect(
      inherited.filledButtonTheme.style!.padding!.resolve({}),
      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    );

    const overridden = '''
{
  "schema": 2, "id": "override-button", "name": "新按钮", "version": 1,
  "light": {"seed": "#123E35"},
  "components": {"buttonMinHeight": 40},
  "componentStyles": {"light": {"button": {"height": 56}}}
}
''';
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(overridden),
    );
    expect(
      theme.filledButtonTheme.style!.minimumSize!.resolve({}),
      const Size(48, 56),
    );
  });

  test('schema 1 主题包仍产出默认主题外观', () {
    const v1 = '''
{
  "schema": 1, "id": "v1", "name": "旧包", "version": 1,
  "light": {"seed": "#123E35"}
}
''';
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(v1));
    expect(theme.extension<LedgerComponentStyles>()!.styles, isEmpty);
    expect(theme.scaffoldBackgroundColor, isNot(Colors.transparent));
  });

  testWidgets('金额样式只在调用点未传值时生效', (tester) async {
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(sample));
    late TextStyle themed;
    late TextStyle explicit;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            themed = ledgerMoneyStyle(context);
            explicit = ledgerMoneyStyle(
              context,
              size: 18,
              color: Colors.white,
              weight: FontWeight.w600,
            );
            return const SizedBox();
          },
        ),
      ),
    );
    expect(themed.fontSize, 40);
    expect(themed.color, const Color(0xFFAA0000));
    expect(themed.fontWeight, FontWeight.w800);
    expect(explicit.fontSize, 18);
    expect(explicit.color, Colors.white);
    expect(explicit.fontWeight, FontWeight.w600);
  });
}
