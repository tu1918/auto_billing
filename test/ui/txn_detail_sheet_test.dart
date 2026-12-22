import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/payment_path.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/page_themes.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';

import '../fixtures/test_images.dart';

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
  String? accountId,
  Direction direction = Direction.outflow,
  FlowKind? statFlow,
  String? externalId,
  String? channel,
  Set<TxnSource> sources = const {TxnSource.csv},
  Set<TxnPlatform> platforms = const {TxnPlatform.wechat},
  DateTime? occurredAt,
  int rowIndex = 0,
  String? categoryId,
  String? categoryPath,
  CategorySource categorySource = CategorySource.none,
  String? advanceId,
  AdvanceRole advanceRole = AdvanceRole.none,
  AdvanceKind? advanceKind,
  AdvanceState? advanceState,
  bool withAccount = true,
}) => Txn(
  id: id,
  accountId: withAccount ? accountId ?? account.id : null,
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
  statFlow: statFlow,
  categoryId: categoryId,
  categoryPath: categoryPath,
  categorySource: categorySource,
  advanceId: advanceId,
  advanceRole: advanceRole,
  advanceKind: advanceKind,
  advanceState: advanceState,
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
  List<Borrow> borrows = const [],
  CategoryTree categories = CategoryTree.empty,
}) => LedgerView(
  accounts: accounts,
  txns: txns,
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: borrows,
  balancesCents: {for (final item in accounts) item.id: 0},
  netInvestedCents: const {},
  categories: categories,
  paths: [?path],
);

TxnDetailActions noopActions({
  Future<void> Function(FlowKind flow)? setFlow,
  Future<void> Function()? delete,
  Future<void> Function(String? categoryId)? setCategory,
}) => (
  setFlow: setFlow ?? (_) async {},
  setTransfer: ({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  }) async {},
  setAccount: (_) async {},
  setCounterparty: (_) async {},
  setCategory: setCategory ?? (_) async {},
  setDetails: ({String? title, int? amountCents, String? description}) async {},
  delete: delete ?? () async {},
  onChanged: null,
);

Future<void> pumpSheet(
  WidgetTester tester, {
  required Txn txn,
  required LedgerView view,
  TxnDetailActions? actions,
  TxnDetailActions Function(Txn txn)? actionsFor,
  TransferGroup? transferGroup,
  List<Txn> transferMembers = const [],
  AdvanceActions? advanceActions,
  void Function(Txn txn)? onOpenTxn,
  bool accountTrackingEnabled = true,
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
                transferGroup: transferGroup,
                transferMembers: transferMembers,
                actions: actions,
                actionsFor: actionsFor,
                advanceActions: advanceActions,
                onOpenTxn: onOpenTxn,
                accountTrackingEnabled: accountTrackingEnabled,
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
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  testWidgets('账户关闭时详情不显示账户选择器和账户状态', (tester) async {
    final item = txn(
      id: 'no-account',
      counterparty: '便利店',
      description: '咖啡',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
      withAccount: false,
    );
    await pumpSheet(
      tester,
      txn: item,
      view: viewWith([item], accounts: const [account]),
      actions: noopActions(),
      accountTrackingEnabled: false,
    );

    expect(find.byKey(const ValueKey('txn-account-dropdown')), findsNothing);
    expect(find.text('账户状态'), findsNothing);
    expect(find.text('未记录账户'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('txn-edit-counterparty')));
    await tester.pumpAndSettle();
    expect(find.text('或从账户选择'), findsNothing);
  });

  testWidgets('详情路由沿用页面背景图且不遮住背景', (tester) async {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "detail-bg", "name": "详情背景", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {
    "transactions": {
      "background": {"image": "transactions.png", "scrimOpacity": 0}
    }
  }
}
''');
    final themes = LedgerPageThemes(
      tokens: tokens,
      pageBackgroundBytes: {ThemePageKind.transactions: solidRedPng},
    );
    final item = txn(
      id: 'backgrounded',
      counterparty: '便利店',
      description: '咖啡',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.order,
    );
    final view = viewWith([item]);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            final theme = themes.themeFor(
              ThemePageKind.transactions,
              Theme.of(context).brightness,
            );
            return Theme(
              data: theme,
              child: LedgerPageThemeScope(
                kind: ThemePageKind.transactions,
                themes: themes,
                child: Scaffold(
                  body: Center(
                    child: Builder(
                      builder: (buttonContext) => TextButton(
                        onPressed: () => showTxnDetailSheet(
                          buttonContext,
                          txn: item,
                          view: view,
                        ),
                        child: const Text('打开详情'),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const ValueKey('ledger-backdrop-image')), findsOneWidget);
    final sheetScaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
    expect(sheetScaffold.backgroundColor, anyOf(isNull, Colors.transparent));
  });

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

    expect(find.text('流水详情'), findsNothing);
    expect(find.text('便利店'), findsWidgets);
    expect(find.text('-¥ 12.00'), findsWidgets);
    expect(find.text('微信零钱'), findsWidgets);
    expect(find.text('2026-11-09 12:05'), findsOneWidget);
    expect(find.text('支出 · 未分类'), findsOneWidget);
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

    expect(find.text('流水详情'), findsNothing);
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
        setCategory: (_) async {},
        setDetails: ({
          String? title,
          int? amountCents,
          String? description,
        }) async {},
        delete: () async {},
        onChanged: null,
      ),
    );

    expect(find.text('账户、收支与对方可点击修改'), findsNothing);
    expect(find.text('点击下拉选择账户'), findsNothing);
    expect(find.byKey(const ValueKey('txn-account-dropdown')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('txn-edit-counterparty')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-account-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('招商银行'));
    await tester.pumpAndSettle();

    expect(accountId, bankAccount.id);
    expect(find.text('招商银行'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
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
        setCategory: (_) async {},
        setDetails: ({
          String? title,
          int? amountCents,
          String? description,
        }) async {},
        delete: () async {},
        onChanged: null,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '资金转移'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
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
        setCategory: (_) async {},
        setDetails: ({
          String? title,
          int? amountCents,
          String? description,
        }) async {},
        delete: () async {},
        onChanged: null,
      ),
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('txn-edit-counterparty')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-edit-counterparty')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '招商银行'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(counterparty, '招商银行');
  });

  testWidgets('详情里可以直接修改标题、金额与说明', (tester) async {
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
        setTransfer: ({
          String? fromAccountId,
          String? toAccountId,
          required bool needsRepay,
        }) async {},
        setAccount: (_) async {},
        setCounterparty: (_) async {},
        setCategory: (_) async {},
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

    expect(find.byKey(const ValueKey('txn-edit-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-edit-amount')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-edit-description')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-edit-title')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '街角咖啡');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(savedTitle, '街角咖啡');

    await tester.tap(find.byKey(const ValueKey('txn-edit-amount')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '88.80');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(savedAmountCents, 8880);

    await tester.ensureVisible(
      find.byKey(const ValueKey('txn-edit-description')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-edit-description')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '和朋友');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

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
        setCategory: (_) async {},
        setDetails: ({
          String? title,
          int? amountCents,
          String? description,
        }) async {},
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

  testWidgets('资金转移详情用标题切换账户视角', (tester) async {
    final out = txn(
      id: 'out',
      accountId: bankAccount.id,
      counterparty: '微信零钱',
      description: '资金转移',
      amountCents: 50000,
      flow: FlowKind.transfer,
      statFlow: FlowKind.expense,
      layer: PaymentLayer.leg,
      sources: const {TxnSource.manual},
      platforms: const {TxnPlatform.manual},
      occurredAt: DateTime(2026, 11, 9, 9, 4),
    );
    final incoming = txn(
      id: 'in',
      counterparty: '招商银行',
      description: '资金转移',
      amountCents: 50000,
      flow: FlowKind.transfer,
      statFlow: FlowKind.income,
      direction: Direction.inflow,
      layer: PaymentLayer.leg,
      sources: const {TxnSource.manual},
      platforms: const {TxnPlatform.manual},
      occurredAt: DateTime(2026, 11, 9, 9, 4),
    );
    const group = TransferGroup(
      id: 'g',
      txnIds: ['out', 'in'],
      confidence: 1,
      fromAccountId: 'acct:银行卡',
      toAccountId: 'acct:零钱',
    );

    await pumpSheet(
      tester,
      txn: out,
      view: viewWith([out, incoming], accounts: const [account, bankAccount]),
      actionsFor: (_) => noopActions(),
      transferGroup: group,
      transferMembers: [out, incoming],
    );

    expect(find.text('资金转移详情'), findsNothing);
    // 标题是账户 A → 账户 B 的页签，正文里不再重复双方列表。
    expect(find.byKey(const ValueKey('transfer-tab-acct:银行卡')), findsOneWidget);
    expect(find.byKey(const ValueKey('transfer-tab-acct:零钱')), findsOneWidget);
    expect(find.text('资金转移双方'), findsNothing);
    expect(find.text('-¥ 500.00'), findsOneWidget);
    expect(find.text('+¥ 500.00'), findsNothing);
    expect(find.text('资金转移（支出）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('transfer-tab-acct:零钱')));
    await tester.pumpAndSettle();

    // 仍在同一张详情里，金额与收支换成了转入侧视角。
    expect(find.text('资金转移详情'), findsNothing);
    expect(find.text('+¥ 500.00'), findsOneWidget);
    expect(find.text('-¥ 500.00'), findsNothing);
    expect(find.text('资金转移（收入）'), findsOneWidget);
  });

  testWidgets('资金转移改成支出后收起双方区块', (tester) async {
    final out = txn(
      id: 'out',
      accountId: bankAccount.id,
      counterparty: '微信零钱',
      description: '资金转移',
      amountCents: 50000,
      flow: FlowKind.transfer,
      statFlow: FlowKind.expense,
      layer: PaymentLayer.leg,
      sources: const {TxnSource.manual},
      platforms: const {TxnPlatform.manual},
    );
    final incoming = txn(
      id: 'in',
      counterparty: '招商银行',
      description: '资金转移',
      amountCents: 50000,
      flow: FlowKind.transfer,
      statFlow: FlowKind.income,
      direction: Direction.inflow,
      layer: PaymentLayer.leg,
      sources: const {TxnSource.manual},
      platforms: const {TxnPlatform.manual},
    );
    const group = TransferGroup(
      id: 'g',
      txnIds: ['out', 'in'],
      confidence: 1,
      fromAccountId: 'acct:银行卡',
      toAccountId: 'acct:零钱',
    );
    FlowKind? changed;

    await pumpSheet(
      tester,
      txn: out,
      view: viewWith([out, incoming], accounts: const [account, bankAccount]),
      actions: noopActions(setFlow: (flow) async => changed = flow),
      transferGroup: group,
      transferMembers: [out, incoming],
    );

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('支出'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    expect(changed, FlowKind.expense);
    expect(find.text('流水详情'), findsNothing);
    expect(find.byKey(const ValueKey('transfer-tab-acct:银行卡')), findsNothing);
    expect(find.text('已改为支出'), findsOneWidget);
  });

  testWidgets('转账详情的删除入口提示两侧一起移除', (tester) async {
    final out = txn(
      id: 'out',
      accountId: bankAccount.id,
      counterparty: '微信零钱',
      description: '资金转移',
      amountCents: 50000,
      flow: FlowKind.transfer,
      statFlow: FlowKind.expense,
      layer: PaymentLayer.leg,
      sources: const {TxnSource.manual},
      platforms: const {TxnPlatform.manual},
    );
    final incoming = txn(
      id: 'in',
      counterparty: '招商银行',
      description: '资金转移',
      amountCents: 50000,
      flow: FlowKind.transfer,
      statFlow: FlowKind.income,
      direction: Direction.inflow,
      layer: PaymentLayer.leg,
      sources: const {TxnSource.manual},
      platforms: const {TxnPlatform.manual},
    );
    const group = TransferGroup(
      id: 'g',
      txnIds: ['out', 'in'],
      confidence: 1,
      fromAccountId: 'acct:银行卡',
      toAccountId: 'acct:零钱',
    );
    var deleted = false;

    await pumpSheet(
      tester,
      txn: out,
      view: viewWith([out, incoming], accounts: const [account, bankAccount]),
      actions: noopActions(delete: () async => deleted = true),
      transferGroup: group,
      transferMembers: [out, incoming],
    );

    // 删除按钮固定在底部，不随内容滚走。
    final deleteButton = find.byKey(const ValueKey('txn-delete'));
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    expect(find.text('删除这笔资金转移？'), findsOneWidget);
    expect(find.text('转出与转入两侧会一起删除，原账单不受影响。'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(deleted, isTrue);
    expect(find.text('资金转移详情'), findsNothing);
  });

  testWidgets('详情里可以修改类目', (tester) async {
    String? saved;
    final leg = txn(
      id: 'leg',
      counterparty: '某餐厅',
      description: '午饭',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([
        leg,
      ], categories: const CategoryTree(nodes: builtInCategories)),
      actions: noopActions(
        setCategory: (categoryId) async => saved = categoryId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('午餐'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    expect(saved, 'cat:expense.food.lunch');
  });

  testWidgets('垫付原始流水显示状态并可结束垫付', (tester) async {
    String? closed;
    final leg = txn(
      id: 'leg',
      counterparty: '某酒店',
      description: '差旅住宿',
      amountCents: 1200,
      flow: FlowKind.expense,
      layer: PaymentLayer.leg,
      advanceId: 'adv',
      advanceRole: AdvanceRole.origin,
      advanceKind: AdvanceKind.reimbursement,
      advanceState: AdvanceState.claimable,
    );
    final borrow = Borrow(
      id: 'adv',
      fromAccountId: account.id,
      toAccountId: null,
      amountCents: 1200,
      borrowedAt: DateTime(2026, 11, 9, 12),
      dueAt: DateTime(2026, 12, 9),
      reason: '差旅',
      repaidCents: 0,
      advanceKind: AdvanceKind.reimbursement,
      originTxnId: leg.id,
      externalParty: '示例公司',
    );

    await pumpSheet(
      tester,
      txn: leg,
      view: viewWith([leg], borrows: [borrow]),
      actions: noopActions(),
      advanceActions: AdvanceActions(
        markReimbursable: ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
        budgetId,
        }) async {},
        markPayable: ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
        }) async {},
        settle: ({required borrowId, required amountCents, txnId}) async {},
        close: (borrowId) async => closed = borrowId,
        cancel: (_) async {},
      ),
    );

    expect(find.text('待收回'), findsOneWidget);
    expect(find.text('记收回'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('advance-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('advance-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '结束垫付'));
    await tester.pumpAndSettle();

    expect(closed, 'adv');
  });
}
