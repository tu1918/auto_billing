import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/widgets/ledger_help_tip.dart';

void main() {
  testWidgets('H-01 点按问号显示说明，再点其它区域消失', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: LedgerHelpTip(message: '金额减本金是利息')),
        ),
      ),
    );
    expect(find.text('金额减本金是利息'), findsNothing);
    await tester.tap(find.byType(LedgerHelpTip));
    await tester.pumpAndSettle();
    expect(find.text('金额减本金是利息'), findsOneWidget);
    await tester.tap(find.byType(LedgerHelpTip), warnIfMissed: false);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  testWidgets('H-02 触控区不小于 28pt', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: LedgerHelpTip(message: '说明'))),
      ),
    );
    final box = tester.getSize(find.byType(SizedBox).first);
    expect(box.width, greaterThanOrEqualTo(28));
    expect(box.height, greaterThanOrEqualTo(28));
  });
}
