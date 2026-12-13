import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_glass_card.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';

const _glassTheme = '''
{
  "schema": 1,
  "id": "glass",
  "name": "玻璃",
  "version": 1,
  "light": {"seed": "#123E35"},
  "effects": {"surfaceOpacity": 0.82, "blurSigma": 12}
}
''';

const _narrowCardTheme = '''
{
  "schema": 1,
  "id": "narrow-card",
  "name": "窄卡片",
  "version": 1,
  "light": {"seed": "#123E35"},
  "spacing": {"cardMaxWidth": 320}
}
''';

Widget _page(ThemeData theme) => MaterialApp(
  theme: theme,
  home: const Scaffold(
    body: LedgerGlassCard(
      margin: EdgeInsets.all(8),
      child: SizedBox(height: 40, child: Text('card')),
    ),
  ),
);

void main() {
  testWidgets('默认主题下仍然渲染原生 Card，并使用连续圆角', (tester) async {
    await tester.pumpWidget(_page(buildLedgerTheme()));
    expect(find.byType(Card), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    final shape = Theme.of(tester.element(find.byType(Card))).cardTheme.shape!;
    expect(shape, isA<RoundedSuperellipseBorder>());
  });

  testWidgets('cardMaxWidth 直接限制卡片宽度并居中', (tester) async {
    await tester.pumpWidget(
      _page(
        buildLedgerTheme(Brightness.light, parseThemeTokens(_narrowCardTheme)),
      ),
    );
    final card = tester.getSize(find.byType(Card));
    expect(card.width, lessThanOrEqualTo(320));
  });

  testWidgets('主题开启效果后切换为毛玻璃卡片', (tester) async {
    await tester.pumpWidget(
      _page(buildLedgerTheme(Brightness.light, parseThemeTokens(_glassTheme))),
    );
    expect(find.byType(Card), findsNothing);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  const styledCard = '''
{
  "schema": 2,
  "id": "styled-card",
  "name": "卡片",
  "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {
    "light": {
      "card": {"background": "#112233", "radius": 30, "opacity": 0.6, "blur": 8, "border": "#445566", "borderWidth": 2}
    }
  }
}
''';

  testWidgets('卡片覆盖决定颜色、圆角、透明度、模糊与边框', (tester) async {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(styledCard),
    );
    await tester.pumpWidget(_page(theme));
    await tester.pumpAndSettle();

    final surface = tester.widget<LedgerGlassSurface>(
      find.byType(LedgerGlassSurface),
    );
    expect(surface.color, const Color(0xFF112233));
    expect(surface.radius, 30);
    expect(surface.squircle, isTrue);
    expect(surface.opacity, 0.6);
    expect(surface.blurSigma, 8);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });
}
