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

Widget _page(ThemeData theme) => MaterialApp(
  theme: theme,
  home: const Scaffold(
    body: Center(
      child: LedgerGlassSurface(
        color: Colors.blue,
        radius: 20,
        padding: EdgeInsets.all(8),
        child: Text('glass'),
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
}
