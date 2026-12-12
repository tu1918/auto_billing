import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

    final sliderTheme = SliderTheme.of(tester.element(find.byType(Slider)));
    expect(sliderTheme.trackHeight, 5);
    expect(sliderTheme.thumbShape, isA<RoundSliderThumbShape>());

    final label = tester.getRect(find.text('透明度'));
    final track = tester.getRect(find.byType(Slider));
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

    final sliderCenter = tester.getCenter(find.byType(Slider));
    final gesture = await tester.startGesture(
      sliderCenter + const Offset(-30, 16),
    );
    await gesture.moveBy(const Offset(60, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(value, greaterThan(0.5));
  });
}
