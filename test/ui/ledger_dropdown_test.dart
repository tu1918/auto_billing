import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:flowledger/ui/widgets/ledger_dropdown.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';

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
    final offSize = tester.getSize(find.byType(LedgerGlassSurface));
    expect(find.byType(LedgerGlassSurface), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<int>), findsOneWidget);

    await tester.pumpWidget(
      _page(
        mode: GlassEffectMode.regular,
        tuning: const GlassTuning(blurTransparency: 0.4),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(LedgerGlassSurface)), offSize);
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

    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('两周').last);
    await tester.pumpAndSettle();

    expect(selected, 2);
  });
}
