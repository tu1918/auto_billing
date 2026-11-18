import 'package:flutter/cupertino.dart'
    show CupertinoSlidingSegmentedControl, CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';

const _cupertino = '''
{
  "schema": 1,
  "id": "cupertino-controls",
  "name": "Cupertino 控件",
  "version": 1,
  "light": {"seed": "#007AFF"},
  "components": {"controlStyle": "cupertino"}
}
''';

Widget _page(ThemeData theme) => MaterialApp(
  theme: theme,
  home: Scaffold(
    body: Column(
      children: [
        LedgerSwitch(
          controlKey: const ValueKey('switch'),
          value: true,
          onChanged: (_) {},
        ),
        LedgerSwitchListTile(
          controlKey: const ValueKey('switch-tile'),
          value: true,
          onChanged: (_) {},
          title: const Text('开关行'),
        ),
        LedgerSegmentedButton<int>(
          controlKey: const ValueKey('segments'),
          segments: const [
            ButtonSegment(value: 0, label: Text('收支')),
            ButtonSegment(value: 1, label: Text('不计入')),
          ],
          selected: const {0},
          onSelectionChanged: (_) {},
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('默认主题保留 Material 控件', (tester) async {
    await tester.pumpWidget(_page(buildLedgerTheme()));
    expect(find.byType(Switch), findsWidgets);
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.byType(SegmentedButton<int>), findsOneWidget);
    expect(find.byType(CupertinoSwitch), findsNothing);
  });

  testWidgets('Cupertino 控件 token 切换开关与分段控件', (tester) async {
    await tester.pumpWidget(
      _page(buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino))),
    );
    expect(find.byType(CupertinoSwitch), findsNWidgets(2));
    expect(find.byType(CupertinoSlidingSegmentedControl<int>), findsOneWidget);
    expect(find.byType(SegmentedButton<int>), findsNothing);
    expect(find.byKey(const ValueKey('switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('switch-tile')), findsOneWidget);
  });

  testWidgets('Cupertino 分段控件仍回调选中值', (tester) async {
    Set<int>? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(
          Brightness.light,
          parseThemeTokens(_cupertino),
        ),
        home: Scaffold(
          body: LedgerSegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('收支')),
              ButtonSegment(value: 1, label: Text('不计入')),
            ],
            selected: const {0},
            onSelectionChanged: (value) => picked = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    expect(picked, {1});
  });
}
