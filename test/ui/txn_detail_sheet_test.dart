import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/payment_path.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';

const account = Account(
  id: 'acct:零钱',
  displayName: '微信零钱',
  type: AccountType.wechatWallet,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

Txn txn({
  required String id,
  required String counterparty,
  required String description,
  required int amountCents,
  required FlowKind flow,
  required PaymentLayer layer,
  Direction direction = Direction.outflow,
  String? externalId,
  String? channel,
  Set<TxnSource> sources = const {TxnSource.csv},
  Set<TxnPlatform> platforms = const {TxnPlatform.wechat},
  DateTime? occurredAt,
  int rowIndex = 0,
}) => Txn(
  id: id,
  accountId: account.id,
  occurredAt: occurredAt ?? DateTime(2026, 11, 9, 12),
  amountCents: amountCents,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: externalId,
  status: TxnStatus.ok,
  flow: flow,
  sources: sources,
  groupId: null,
  rawId: 'r-$id',
  rowIndex: rowIndex,
  platforms: platforms,
  layer: layer,
  channel: channel,
);

LedgerView viewWith(List<Txn> txns, {PaymentPath? path}) => LedgerView(
  accounts: const [account],
  txns: txns,
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: const {'acct:零钱': 0},
  netInvestedCents: const {},
  paths: [?path],
);

Future<void> pumpSheet(
  WidgetTester tester, {
  required Txn txn,
  required LedgerView view,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  showTxnDetailSheet(context, txn: txn, view: view),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开详情'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('详情展示完整字段与同一次支付', (tester) async {
    final order = txn(
      id: 'order',
      counterparty: '美团外卖',
      description: '午餐订单',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.order,
      channel: 'meituan',
      sources: const {TxnSource.marketplace},
      platforms: const {TxnPlatform.meituan},
      occurredAt: DateTime(2026, 11, 9, 12),
    );
    final payment = txn(
      id: 'payment',
      counterparty: '支付宝',
      description: '支付成功',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.payment,
      channel: 'alipay',
      sources: const {TxnSource.notify},
      platforms: const {TxnPlatform.alipay},
      occurredAt: DateTime(2026, 11, 9, 12, 3),
    );
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
      externalId: '4200001234',
      channel: 'wechat',
      occurredAt: DateTime(2026, 11, 9, 12, 5),
      rowIndex: 7,
    );
    final view = viewWith(
      [order, payment, leg],
      path: const PaymentPath(
        id: 'path:order',
        orderTxnId: 'order',
        paymentTxnId: 'payment',
        legTxnId: 'leg',
        state: PathState.complete,
        confidence: 1,
      ),
    );

    await pumpSheet(tester, txn: leg, view: view);

    expect(find.text('流水详情'), findsOneWidget);
    expect(find.text('便利店'), findsWidgets);
    expect(find.text('-¥ 12.00'), findsWidgets);
    expect(find.text('微信零钱'), findsWidgets);
    expect(find.text('2026-11-09 12:05:00'), findsOneWidget);
    expect(find.text('支出 · 正常'), findsOneWidget);
    expect(find.text('账单导入'), findsOneWidget);
    expect(find.text('4200001234'), findsOneWidget);
    expect(find.text('资金腿'), findsWidgets);
    expect(find.text('微信'), findsWidgets);
    expect(find.text('第 7 行'), findsOneWidget);

    expect(find.text('同一次支付'), findsOneWidget);
    expect(find.text('订单、支付、资金腿齐全'), findsOneWidget);
    expect(find.textContaining('美团外卖'), findsOneWidget);
    expect(find.textContaining('支付宝'), findsOneWidget);
    expect(find.textContaining('当前'), findsOneWidget);
  });

  testWidgets('没有关联路径时不显示同一次支付', (tester) async {
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(tester, txn: leg, view: viewWith([leg]));

    expect(find.text('流水详情'), findsOneWidget);
    expect(find.text('同一次支付'), findsNothing);
  });
}
