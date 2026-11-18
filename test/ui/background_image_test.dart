import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_backdrop.dart';

import '../fixtures/test_images.dart';

void main() {
  testWidgets('有背景图时 motif 暴露图片、scaffold 透明并渲染图片层', (tester) async {
    final tokens = parseThemeTokens('''
{
  "schema": 2, "id": "bg", "name": "图", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png", "imageFit": "contain", "imageOpacity": 0.8, "scrim": "#101820", "scrimOpacity": 0.3}
}
''');
    final theme = buildLedgerThemeWithBackground(
      Brightness.light,
      tokens,
      null,
      backgroundImageBytes: onePixelPng,
    );
    expect(theme.scaffoldBackgroundColor, Colors.transparent);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: LedgerBackdrop(child: Text('内容'))),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ledger-backdrop-image')), findsOneWidget);
    expect(find.text('内容'), findsOneWidget);
    final image = tester.widget<Image>(
      find.byKey(const ValueKey('ledger-backdrop-image')),
    );
    expect(image.fit, BoxFit.contain);
    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('ledger-backdrop-image-opacity')),
          )
          .opacity,
      0.8,
    );
  });

  testWidgets('背景图缺失时回落到渐变且不崩溃', (tester) async {
    final theme = buildLedgerThemeWithBackground(
      Brightness.light,
      parseThemeTokens('''{
        "schema": 2, "id": "bg2", "name": "图", "version": 1,
        "light": {"seed": "#123E35"},
        "background": {"image": "background.png", "color": "#112233", "accent": "#445566"}
      }'''),
      null,
      backgroundImagePath: '/definitely/missing/background.png',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: LedgerBackdrop(child: Text('回退'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ledger-backdrop')), findsOneWidget);
    expect(find.text('回退'), findsOneWidget);
  });

  testWidgets('没有背景图时不改变现有背景行为', (tester) async {
    final theme = buildLedgerTheme();
    expect(theme.scaffoldBackgroundColor, isNot(Colors.transparent));
  });
}
