import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_glass_card.dart';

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
  testWidgets('默认主题下仍然渲染原生 Card', (tester) async {
    await tester.pumpWidget(_page(buildLedgerTheme()));
    expect(find.byType(Card), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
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
}
