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

    final label = tester.getRect(find.text('透明度'));
    final track = tester.getRect(find.byType(GlassSlider));
    final valueText = tester.getRect(find.text('50%'));
    expect(label.right, lessThan(track.left));
    expect(track.right, lessThan(valueText.left));
  });

  testWidgets('滑块轨道上下空隙也能横向拖动', (tester) async {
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

    final sliderCenter = tester.getCenter(find.byType(GlassSlider));
    final gesture = await tester.startGesture(
      sliderCenter + const Offset(-30, 16),
    );
    await gesture.moveBy(const Offset(60, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(value, greaterThan(0.5));
  });
}
