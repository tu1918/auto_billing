import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/ui/widgets/ledger_undo_snackbar.dart';

void main() {
  testWidgets('撤销通知有倒计时进度并会在到期后自动收起', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showLedgerUndoSnackBar(
                  context,
                  message: '已删除流水',
                  onUndo: () {},
                ),
                child: const Text('删除'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, ledgerUndoDuration);
    expect(snackBar.persist, isFalse);
    expect(find.text('已删除流水'), findsOneWidget);
    final progress = find.byKey(const ValueKey('ledger-undo-progress'));
    expect(progress, findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    final midway = tester.widget<LinearProgressIndicator>(progress);
    expect(midway.value, lessThan(0.8));

    await tester.pump(ledgerUndoDuration);
    await tester.pumpAndSettle();
    expect(find.text('已删除流水'), findsNothing);
  });
}
