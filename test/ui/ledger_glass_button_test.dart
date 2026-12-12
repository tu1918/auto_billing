import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/ui/widgets/ledger_glass_button.dart';

void main() {
  testWidgets('文本按钮使用 Liquid Glass 的胶囊尺寸预设', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: LedgerGlassButton(
              onPressed: null,
              variant: LedgerGlassButtonVariant.prominent,
              child: Text('完成'),
            ),
          ),
        ),
      ),
    );

    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.size, GlassButtonSize.medium);
    expect(button.shape, isA<LiquidRoundedSuperellipse>());
    expect(button.style, GlassButtonStyle.prominent);
  });
}
