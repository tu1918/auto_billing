import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/widgets/merge_candidate_sheet.dart';

final _at = DateTime(2026, 9, 29, 6, 52);

Txn _candidate(int index) => Txn(
  id: 'txn:$index',
  accountId: 'acct:支付宝小荷包(生活费)',
  occurredAt: _at.add(Duration(minutes: index)),
  amountCents: 1000,
  direction: Direction.outflow,
  counterparty: '褚良永',
  description: '小荷包消费',
  externalId: 'E$index',
  status: TxnStatus.ok,
  flow: FlowKind.transfer,
  sources: const {TxnSource.csv, TxnSource.pouch, TxnSource.notify},
  groupId: null,
  rawId: 'r$index',
  rowIndex: index,
);

Future<void> _openSheet(
  WidgetTester tester, {
  void Function(MergeCandidateChoice?)? onDone,
}) async {
  final candidates = [for (var i = 0; i < 4; i++) _candidate(i)];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              final choice = await showMergeCandidateSheet(
                context,
                candidates: candidates,
                accountNames: const {'acct:支付宝小荷包(生活费)': '支付宝小荷包(生活费)'},
              );
              onDone?.call(choice);
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('四条候选在手机高度的弹层里不溢出，操作按钮仍可见', (tester) async {
    tester.view.physicalSize = const Size(1080, 2358);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _openSheet(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('不是同一笔'), findsOneWidget);
    expect(find.text('合并为一笔'), findsOneWidget);
  });

  testWidgets('可以取消部分候选，只合并选中的子集', (tester) async {
    tester.view.physicalSize = const Size(1080, 2358);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    MergeCandidateChoice? choice;
    await _openSheet(tester, onDone: (value) => choice = value);

    for (final id in ['txn:2', 'txn:3']) {
      final checkbox = find.byKey(ValueKey('merge-candidate-select-$id'));
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
    }

    expect(find.text('将合并'), findsOneWidget);
    expect(find.text('不合并'), findsNWidgets(2));
    expect(find.text('合并选中的 2 条'), findsOneWidget);

    await tester.tap(find.text('合并选中的 2 条'));
    await tester.pumpAndSettle();

    expect(choice, isNotNull);
    expect(choice!.merge, isTrue);
    expect(choice!.keepTxnId, 'txn:0');
  });

  testWidgets('候选流水明确标出保留与将合并，并随选择切换', (tester) async {
    tester.view.physicalSize = const Size(1080, 2358);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _openSheet(tester);

    expect(find.text('保留'), findsOneWidget);
    expect(find.text('将合并'), findsNWidgets(3));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('merge-candidate-row-txn:0')),
        matching: find.text('保留'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('merge-candidate-keep-txn:1')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('merge-candidate-row-txn:0')),
        matching: find.text('将合并'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('merge-candidate-row-txn:1')),
        matching: find.text('保留'),
      ),
      findsOneWidget,
    );
  });
}
