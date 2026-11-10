import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/widgets/payment_path_sheet.dart';

final t0 = DateTime(2026, 11, 9, 10);

Txn txn({
  required String id,
  required PaymentLayer layer,
  int amount = 3000,
  String account = '零钱',
}) => Txn(
  id: id,
  accountId: 'acct:$account',
  occurredAt: t0,
  amountCents: amount,
  direction: Direction.outflow,
  counterparty: '美团外卖',
  description: '外卖',
  externalId: id,
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'r1',
  rowIndex: 1,
  layer: layer,
);

void main() {
  testWidgets('路径弹层选定一条后返回确认结果', (tester) async {
    final txns = {
      for (final item in [
        txn(id: 'o1', layer: PaymentLayer.order),
        txn(id: 'o2', layer: PaymentLayer.order),
        txn(id: 'p1', layer: PaymentLayer.payment),
      ])
        item.id: item,
    };
    PathCandidateChoice? choice;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                choice = await showPaymentPathSheet(
                  context,
                  candidatePaths: const [
                    ['o1', 'p1'],
                    ['o2', 'p1'],
                  ],
                  txnsById: txns,
                  accountNames: const {'acct:零钱': '零钱'},
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('路径待确认'), findsOneWidget);
    expect(find.textContaining('美团外卖'), findsWidgets);

    await tester.tap(find.text('确认这条路径'));
    await tester.pumpAndSettle();

    expect(choice, isNotNull);
    expect(choice!.confirm, isTrue);
    expect(choice!.txnIds, ['o1', 'p1']);
  });

  testWidgets('不是同一次时把所有候选交给调用方', (tester) async {
    final txns = {
      for (final item in [
        txn(id: 'o1', layer: PaymentLayer.order),
        txn(id: 'o2', layer: PaymentLayer.order),
        txn(id: 'p1', layer: PaymentLayer.payment),
      ])
        item.id: item,
    };
    PathCandidateChoice? choice;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                choice = await showPaymentPathSheet(
                  context,
                  candidatePaths: const [
                    ['o1', 'p1'],
                    ['o2', 'p1'],
                  ],
                  txnsById: txns,
                  accountNames: const {},
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不是同一次'));
    await tester.pumpAndSettle();

    expect(choice, isNotNull);
    expect(choice!.confirm, isFalse);
    expect(choice!.txnIds.toSet(), {'o1', 'o2', 'p1'});
  });
}
