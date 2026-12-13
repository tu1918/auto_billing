import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/settings_control_rows.dart';

void main() {
  testWidgets('滑块放在文字后，轨道和触摸区加厚', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: SliderRow(
              label: '透明度',
              value: 0.5,
              min: 0.1,
              max: 1,
              divisions: 18,
              format: (value) => '${(value * 100).round()}%',
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    final slider = tester.widget<GlassSlider>(find.byType(GlassSlider));
    expect(slider.trackHeight, 5);
    expect(slider.thumbRadius, 10);
    expect(slider.useOwnLayer, isFalse);
    expect(slider.quality, GlassQuality.minimal);

    final label = tester.getRect(find.text('透明度'));
    final track = tester.getRect(find.byType(GlassSlider));
    final valueText = tester.getRect(find.text('50%'));
    expect(label.right, lessThan(track.left));
    expect(track.right, lessThan(valueText.left));
  });

  testWidgets('GlassSlider 可以从当前值横向拖动', (tester) async {
    var value = 0.5;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: SliderRow(
              label: '透明度',
              value: value,
              min: 0.1,
              max: 1,
              divisions: 18,
              onChanged: (next) => value = next,
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.byType(GlassSlider), const Offset(60, 0));
    await tester.pumpAndSettle();

    expect(value, greaterThan(0.5));
  });
}
