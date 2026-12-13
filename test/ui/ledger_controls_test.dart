import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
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

Widget _page(
  ThemeData theme, {
  GlassEffectMode mode = GlassEffectMode.regular,
  GlassTuning tuning = GlassTuning.defaults,
}) => MaterialApp(
  theme: theme,
  home: GlassTuningScope(
    notifier: ValueNotifier(tuning),
    child: GlassEffectScope(
      notifier: ValueNotifier(mode),
      child: Scaffold(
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
    ),
  ),
);

void main() {
  testWidgets('开关几何不受底部托盘玻璃档位影响', (tester) async {
    await tester.pumpWidget(_page(buildLedgerTheme()));
    expect(find.byType(GlassSwitch), findsNWidgets(2));
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(GlassSegmentedControl), findsOneWidget);

    final offSize = tester.getSize(find.byType(LedgerSwitch).first);
    await tester.pumpWidget(
      _page(
        buildLedgerTheme(),
        mode: GlassEffectMode.regular,
        tuning: const GlassTuning(blurTransparency: 0.4),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(LedgerSwitch).first), offSize);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('玻璃开关把手势和液态动画留给 GlassSwitch', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: LedgerSwitch(value: true, onChanged: (_) {}, liquid: true),
        ),
      ),
    );

    expect(find.byType(GlassSwitch), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(GlassSwitch),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('主题控件 token 不再改变玻璃开关与分段控件', (tester) async {
    await tester.pumpWidget(
      _page(buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino))),
    );
    expect(find.byType(GlassSwitch), findsNWidgets(2));
    expect(find.byType(GlassSegmentedControl), findsOneWidget);
    expect(find.byType(SegmentedButton<int>), findsNothing);
    expect(find.byKey(const ValueKey('switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('switch-tile')), findsOneWidget);
  });

  testWidgets('Cupertino 分段控件仍回调选中值', (tester) async {
    Set<int>? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino)),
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

  testWidgets('开关自身与整行点击都只切换一次', (tester) async {
    var value = false;
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                LedgerSwitch(
                  controlKey: const ValueKey('standalone-switch'),
                  value: value,
                  onChanged: (next) => setState(() {
                    value = next;
                    calls++;
                  }),
                ),
                LedgerSwitchListTile(
                  value: value,
                  onChanged: (next) => setState(() {
                    value = next;
                    calls++;
                  }),
                  title: const Text('整行开关'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('standalone-switch')));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(calls, 1);

    await tester.tap(find.text('整行开关'));
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(calls, 2);
  });

  testWidgets('开关行内的开关点击不会重复触发整行回调', (tester) async {
    var value = true;
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => LedgerSwitchListTile(
              controlKey: const ValueKey('nested-switch'),
              value: value,
              onChanged: (next) => setState(() {
                value = next;
                calls++;
              }),
              title: const Text('嵌套开关'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('nested-switch')));
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(calls, 1);
  });

  testWidgets('液态模式使用完整质量并保留独立按压层', (tester) async {
    await tester.pumpWidget(
      _page(buildLedgerTheme(), mode: GlassEffectMode.liquid),
    );
    await tester.pumpAndSettle();

    final switches = tester
        .widgetList<GlassSwitch>(find.byType(GlassSwitch))
        .toList();
    expect(switches, hasLength(2));
    expect(
      switches.every((item) => item.quality == GlassQuality.premium),
      isTrue,
    );

    final segments = tester.widget<GlassSegmentedControl>(
      find.byType(GlassSegmentedControl),
    );
    expect(segments.quality, GlassQuality.premium);
    expect(segments.useOwnLayer, isTrue);
  });
}
