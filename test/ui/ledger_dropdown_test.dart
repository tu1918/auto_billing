import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:flowledger/ui/widgets/ledger_dropdown.dart';

Widget _page({
  GlassEffectMode mode = GlassEffectMode.regular,
  GlassTuning tuning = GlassTuning.defaults,
}) => MaterialApp(
  theme: buildLedgerTheme(),
  home: GlassTuningScope(
    notifier: ValueNotifier(tuning),
    child: GlassEffectScope(
      notifier: ValueNotifier(mode),
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: 220,
            child: LedgerSelect<int>(
              controlKey: const ValueKey('ledger-select'),
              initialValue: 1,
              onChanged: (_) {},
              items: const [
                DropdownMenuItem(value: 1, child: Text('一周')),
                DropdownMenuItem(value: 2, child: Text('两周')),
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('下拉触发器不受底部托盘玻璃档位影响', (tester) async {
    await tester.pumpWidget(_page());
    final control = find.byKey(const ValueKey('ledger-select'));
    final offSize = tester.getSize(control);
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.shape, isA<LiquidRoundedSuperellipse>());
    expect(find.byType(GlassPopover), findsOneWidget);
    expect(find.byType(GlassButton), findsOneWidget);

    await tester.pumpWidget(
      _page(
        mode: GlassEffectMode.regular,
        tuning: const GlassTuning(blurTransparency: 0.4),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(control), offSize);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('下拉菜单可正常选择并回写值', (tester) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: LedgerSelect<int>(
            initialValue: 1,
            onChanged: (value) => selected = value,
            items: const [
              DropdownMenuItem(value: 1, child: Text('一周')),
              DropdownMenuItem(value: 2, child: Text('两周')),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('一周'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('两周').last);
    await tester.pumpAndSettle();

    expect(selected, 2);
  });

  testWidgets('动作菜单触发器保持胶囊几何', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: LedgerPopupMenu<int>(
            initialValue: 1,
            itemBuilder: (context) => const [
              PopupMenuItem<int>(value: 1, child: Text('一周')),
            ],
            child: const SizedBox(width: 118, height: 32),
          ),
        ),
      ),
    );

    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.shape, isA<LiquidRoundedSuperellipse>());
  });
}
