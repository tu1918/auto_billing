import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/widgets/transfer_mark_dialog.dart';

const _source = Account(
  id: 'acct:支付宝小荷包(生活费)',
  displayName: '支付宝小荷包(生活费？(每月3k))',
  type: AccountType.savingsPouch,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

const _target = Account(
  id: 'acct:工商银行',
  displayName: '中国工商银行储蓄卡(5590)***杰',
  type: AccountType.bankCard,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

final _txn = Txn(
  id: 'txn:1',
  accountId: _source.id,
  occurredAt: DateTime(2026, 11, 13, 10),
  amountCents: 1000,
  direction: Direction.outflow,
  counterparty: '收钱码收款',
  description: '消费',
  externalId: null,
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'r1',
  rowIndex: 1,
);

void main() {
  testWidgets('长账户名的资金转移下拉框在手机宽度内不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2358);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTransferMarkDialog(
                context,
                txn: _txn,
                accounts: const [_source, _target],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('转出账户'), findsOneWidget);
    expect(find.text('转入账户'), findsOneWidget);
  });
}
