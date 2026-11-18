import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';

const _glassTheme = '''
{
  "schema": 1,
  "id": "glass",
  "name": "玻璃",
  "version": 1,
  "light": {"seed": "#123E35"},
  "effects": {
    "surfaceOpacity": 0.8,
    "blurSigma": 12,
    "shadowOpacity": 0.2,
    "shadowBlur": 16,
    "shadowOffsetY": 4
  }
}
''';

const _navigationTheme = '''
{
  "schema": 1,
  "id": "nav",
  "name": "导航",
  "version": 1,
  "light": {"seed": "#123E35"},
  "effects": {
    "navigationSurfaceOpacity": 0.9,
    "navigationBlurSigma": 8
  }
}
''';

Widget _page(ThemeData theme, {bool navigation = false}) => MaterialApp(
  theme: theme,
  home: Scaffold(
    body: Center(
      child: LedgerGlassSurface(
        navigation: navigation,
        color: Colors.blue,
        radius: 20,
        padding: const EdgeInsets.all(8),
        child: const Text('glass'),
      ),
    ),
  ),
);

void main() {
  testWidgets('默认主题下就是普通纯色表面', (tester) async {
    await tester.pumpWidget(_page(buildLedgerTheme()));
    expect(find.byType(BackdropFilter), findsNothing);
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(LedgerGlassSurface),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.color!.a, 1);
    expect(decoration.boxShadow, isEmpty);
  });

  testWidgets('效果开启后有模糊、透明度与阴影', (tester) async {
    await tester.pumpWidget(
      _page(buildLedgerTheme(Brightness.light, parseThemeTokens(_glassTheme))),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(LedgerGlassSurface),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.color!.a, closeTo(0.8, 0.001));
    expect(decoration.boxShadow, hasLength(1));
    expect(decoration.boxShadow!.single.blurRadius, 16);
    expect(decoration.boxShadow!.single.offset.dy, 4);
  });

  testWidgets('导航栏效果只作用于导航表面', (tester) async {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(_navigationTheme),
    );
    DecoratedBox boxOf(WidgetTester tester) => tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(LedgerGlassSurface),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );

    await tester.pumpWidget(_page(theme, navigation: true));
    expect(find.byType(BackdropFilter), findsOneWidget);
    final navigation = boxOf(tester).decoration as BoxDecoration;
    expect(navigation.color!.a, closeTo(0.9, 0.001));

    await tester.pumpWidget(_page(theme));
    expect(find.byType(BackdropFilter), findsNothing);
    final regular = boxOf(tester).decoration as BoxDecoration;
    expect(regular.color!.a, 1);
  });
}
