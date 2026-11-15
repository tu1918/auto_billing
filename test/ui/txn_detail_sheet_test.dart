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

const bankAccount = Account(
  id: 'acct:银行卡',
  displayName: '招商银行',
  type: AccountType.bankCard,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

LedgerView viewWith(
  List<Txn> txns, {
  PaymentPath? path,
  List<Account> accounts = const [account],
}) => LedgerView(
  accounts: accounts,
  txns: txns,
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: {for (final item in accounts) item.id: 0},
  netInvestedCents: const {},
  paths: [?path],
);

Future<void> pumpSheet(
  WidgetTester tester, {
  required Txn txn,
  required LedgerView view,
  TxnDetailActions? actions,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showTxnDetailSheet(
                context,
                txn: txn,
                view: view,
                actions: actions,
              ),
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
    expect(find.text('2026-11-09 12:05'), findsOneWidget);
    expect(find.text('支出'), findsOneWidget);
    expect(find.text('同一次支付'), findsOneWidget);
    expect(find.text('齐全'), findsOneWidget);
    expect(find.textContaining('美团外卖'), findsOneWidget);
    expect(find.textContaining('支付宝'), findsOneWidget);
    expect(find.textContaining('当前'), findsOneWidget);

    expect(find.text('更多信息'), findsOneWidget);
    expect(find.text('账单导入'), findsOneWidget);
    expect(find.text('4200001234'), findsOneWidget);
    expect(find.text('资金腿'), findsWidgets);
    expect(find.text('微信'), findsWidgets);
    expect(find.text('第 7 行'), findsOneWidget);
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

  testWidgets('详情里可以修改账户、收支与对方', (tester) async {
    String? accountId;
    FlowKind? flow;
    String? counterparty;
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([leg], accounts: const [account, bankAccount]),
      actions: (
        setFlow: (value) async => flow = value,
        setTransfer: ({
          String? fromAccountId,
          String? toAccountId,
          required bool needsRepay,
        }) async {},
        setAccount: (value) async => accountId = value,
        setCounterparty: (value) async => counterparty = value,
        setDetails:
            ({String? title, int? amountCents, String? description}) async {},
        delete: () async {},
        onChanged: null,
      ),
    );

    expect(find.text('账户、收支与对方可点击修改'), findsNothing);
    expect(find.text('点击下拉选择账户'), findsNothing);
    expect(find.byKey(const ValueKey('txn-edit-flow')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-edit-counterparty')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-edit-toggle')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('txn-edit-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('招商银行'));
    await tester.pumpAndSettle();

    expect(accountId, bankAccount.id);
    expect(find.text('招商银行'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('txn-edit-flow')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();

    expect(flow, FlowKind.income);
    expect(find.text('已改为收入'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-edit-counterparty')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '街角咖啡');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(counterparty, '街角咖啡');
    expect(find.text('街角咖啡'), findsWidgets);
  });

  testWidgets('详情里可以把流水改成资金转移并设置补回', (tester) async {
    String? fromId;
    String? toId;
    bool? repay;
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([leg], accounts: const [account, bankAccount]),
      actions: (
        setFlow: (_) async {},
        setTransfer:
            ({
              String? fromAccountId,
              String? toAccountId,
              required bool needsRepay,
            }) async {
              fromId = fromAccountId;
              toId = toAccountId;
              repay = needsRepay;
            },
        setAccount: (_) async {},
        setCounterparty: (_) async {},
        setDetails:
            ({String? title, int? amountCents, String? description}) async {},
        delete: () async {},
        onChanged: null,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-edit-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-edit-flow')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();

    expect(find.text('改为资金转移'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckboxListTile, '需要补回'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要补入 ¥ 12.00'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(fromId, account.id);
    expect(toId, bankAccount.id);
    expect(repay, isTrue);
    expect(find.text('已改为资金转移，需要补回'), findsOneWidget);
  });

  testWidgets('编辑对方可以直接选择一个账户', (tester) async {
    String? counterparty;
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([leg], accounts: const [account, bankAccount]),
      actions: (
        setFlow: (_) async {},
        setTransfer: ({
          String? fromAccountId,
          String? toAccountId,
          required bool needsRepay,
        }) async {},
        setAccount: (_) async {},
        setCounterparty: (value) async => counterparty = value,
        setDetails:
            ({String? title, int? amountCents, String? description}) async {},
        delete: () async {},
        onChanged: null,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-edit-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-edit-counterparty')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '招商银行'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(counterparty, '招商银行');
  });

  testWidgets('详情默认只读，点编辑后可以改标题、金额与说明', (tester) async {
    String? savedTitle;
    int? savedAmountCents;
    String? savedDescription;
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([leg]),
      actions: (
        setFlow: (_) async {},
        setTransfer:
            ({
              String? fromAccountId,
              String? toAccountId,
              required bool needsRepay,
            }) async {},
        setAccount: (_) async {},
        setCounterparty: (_) async {},
        setDetails:
            ({String? title, int? amountCents, String? description}) async {
              savedTitle = title;
              savedAmountCents = amountCents;
              savedDescription = description;
            },
        delete: () async {},
        onChanged: null,
      ),
    );

    expect(find.byKey(const ValueKey('txn-edit-title')), findsNothing);
    expect(find.byKey(const ValueKey('txn-edit-amount')), findsNothing);
    expect(find.byKey(const ValueKey('txn-edit-description')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('txn-edit-toggle')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('txn-edit-title')),
      '街角咖啡',
    );
    await tester.enterText(
      find.byKey(const ValueKey('txn-edit-amount')),
      '88.80',
    );
    await tester.enterText(
      find.byKey(const ValueKey('txn-edit-description')),
      '和朋友',
    );
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(savedTitle, '街角咖啡');
    expect(savedAmountCents, 8880);
    expect(savedDescription, '和朋友');
    expect(find.text('街角咖啡'), findsWidgets);
    expect(find.text('-¥ 88.80'), findsWidgets);
    expect(find.text('和朋友'), findsWidgets);
  });

  testWidgets('删除入口在详情最底部，确认后关闭弹层', (tester) async {
    var deleted = false;
    final leg = txn(
      id: 'leg',
      counterparty: '便利店',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([leg]),
      actions: (
        setFlow: (_) async {},
        setTransfer: ({
          String? fromAccountId,
          String? toAccountId,
          required bool needsRepay,
        }) async {},
        setAccount: (_) async {},
        setCounterparty: (_) async {},
        setDetails:
            ({String? title, int? amountCents, String? description}) async {},
        delete: () async => deleted = true,
        onChanged: null,
      ),
    );

    final deleteButton = find.byKey(const ValueKey('txn-delete'));
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    expect(find.text('删除这笔流水？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(deleted, isTrue);
    expect(find.text('流水详情'), findsNothing);
  });
}
