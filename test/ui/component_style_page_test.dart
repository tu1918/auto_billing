import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/pages/component_style_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

void main() {
  testWidgets('卡片设置页修改圆角并清除单项覆盖', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tokens = parseThemeTokens('''
{
  "schema": 2, "id": "draft", "name": "草稿", "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {"light": {"card": {"radius": 22, "opacity": 0.8}}}
}
''');
    ThemeComponentStyle? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, tokens),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<ThemeComponentStyle?>(
                MaterialPageRoute(
                  builder: (_) => ComponentStylePage(
                    kind: ThemeComponentKind.card,
                    style:
                        tokens.lightComponentStyles[ThemeComponentKind.card]!,
                    tokens: tokens,
                    dark: false,
                  ),
                ),
              );
            },
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final opacitySlider = tester.widget<Slider>(
      find.descendant(
        of: find.byKey(const ValueKey('component-style-card-opacity')),
        matching: find.byType(Slider),
      ),
    );
    expect(opacitySlider.divisions, 20);

    await tester.tap(
      find.byKey(const ValueKey('component-style-reset-card-radius')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('component-style-done')));
    await tester.pumpAndSettle();

    expect(result!.radius, isNull);
    expect(result!.opacity, 0.8);
  });
}
