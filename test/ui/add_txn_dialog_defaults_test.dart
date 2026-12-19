import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/ui/widgets/add_txn_dialog.dart';
import 'package:flowledger/ui/widgets/recurring_params_dialog.dart';

void main() {
  testWidgets('创建入口选中的分期意图随流水一起返回', (tester) async {
    AddTxnResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showAddTxnDialog(
                  context,
                  view: LedgerView.empty(),
                  now: DateTime(2026, 12, 9),
                  accountTrackingEnabled: false,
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
    await tester.tap(find.byKey(const ValueKey('add-txn-actions-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-installment')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, '金额（元）'), '1200');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(result, isA<AddTxnEntry>());
    expect(
      (result as AddTxnEntry).input.planMode,
      RecurringPlanMode.installment,
    );
  });

  testWidgets('通知补记预填金额、时间和说明，并要求选择账户', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAddTxnDialog(
                context,
                view: LedgerView.empty(),
                now: DateTime(2026, 12, 9, 21),
                defaults: ManualTxnDefaults(
                  flow: FlowKind.expense,
                  amountCents: 100,
                  occurredAt: DateTime(2026, 12, 9, 20, 4, 31),
                  description: '微信转账',
                  requireAccountChoice: true,
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('1.00'), findsOneWidget);
    expect(find.text('微信转账'), findsOneWidget);
    expect(find.text('20:04'), findsOneWidget);
    final accountFields = tester
        .widgetList<TextFormField>(find.byType(TextFormField))
        .where((field) => field.controller?.text.isNotEmpty ?? false)
        .map((field) => field.controller!.text);
    expect(accountFields, isNot(contains('现金')));
  });

  testWidgets('已有账户时仍不默认选择第一个账户', (tester) async {
    const account = Account(
      id: 'acct:零钱',
      displayName: '微信零钱',
      type: AccountType.wechatWallet,
      claimed: true,
      openingBalanceCents: 0,
      countsAsAsset: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAddTxnDialog(
                context,
                view: const LedgerView(
                  accounts: [account],
                  txns: [],
                  groups: [],
                  pending: [],
                  gaps: [],
                  borrows: [],
                  balancesCents: {},
                  netInvestedCents: {},
                ),
                now: DateTime(2026, 12, 9, 21),
                defaults: const ManualTxnDefaults(
                  flow: FlowKind.expense,
                  amountCents: 100,
                  requireAccountChoice: true,
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('微信零钱'), findsNothing);
    expect(find.text('请选择账户'), findsWidgets);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请选择账户'), findsWidgets);
  });

  testWidgets('账户选择使用与流水详情一致的账户卡片菜单', (tester) async {
    const account = Account(
      id: 'acct:零钱',
      displayName: '微信零钱',
      type: AccountType.wechatWallet,
      claimed: true,
      openingBalanceCents: 0,
      countsAsAsset: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAddTxnDialog(
                context,
                view: const LedgerView(
                  accounts: [account],
                  txns: [],
                  groups: [],
                  pending: [],
                  gaps: [],
                  borrows: [],
                  balancesCents: {},
                  netInvestedCents: {},
                ),
                now: DateTime(2026, 12, 9, 21),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final picker = find.byKey(const ValueKey('add-txn-account-picker'));
    expect(picker, findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();

    expect(find.text('微信零钱'), findsWidgets);
    expect(find.text('微信零钱 · 已登记'), findsWidgets);
    expect(find.text('其他（手动输入）'), findsOneWidget);
  });

  testWidgets('关闭账户功能时支出仍可直接记入智能还款计划', (tester) async {
    AddTxnResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showAddTxnDialog(
                  context,
                  view: LedgerView.empty(),
                  now: DateTime(2026, 12, 9),
                  accountTrackingEnabled: false,
                  repaymentPlans: builtInSmartRepaymentPlanProfiles,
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

    // 智能还款计划只在右上角「更多操作 → 待还」里选。
    await tester.tap(find.byKey(const ValueKey('add-txn-actions-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();
    expect(find.text('这笔支出会计入「花呗」的待还'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '88.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(result, isA<AddTxnEntry>());
    final input = (result! as AddTxnEntry).input;
    expect(input.smartRepaymentPlanId, huabeiRepaymentPlanId);
    expect(input.accountHint, isNull);
  });

  testWidgets('尚未建号的负债计划也能直接承担一笔支出', (tester) async {
    AddTxnResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showAddTxnDialog(
                  context,
                  view: LedgerView.empty(),
                  now: DateTime(2026, 12, 9),
                  repaymentPlans: builtInSmartRepaymentPlanProfiles,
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

    await tester.tap(find.byKey(const ValueKey('add-txn-actions-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '66.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(result, isA<AddTxnEntry>());
    expect(
      (result! as AddTxnEntry).input.smartRepaymentPlanId,
      huabeiRepaymentPlanId,
    );
  });

  testWidgets('已有负债账户可以直接作为支出的入账账户', (tester) async {
    const liability = Account(
      id: huabeiPlanAccountId,
      displayName: '花呗',
      type: AccountType.huabei,
      claimed: true,
      openingBalanceCents: 0,
      countsAsAsset: false,
    );
    AddTxnResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showAddTxnDialog(
                  context,
                  view: const LedgerView(
                    accounts: [liability],
                    txns: [],
                    groups: [],
                    pending: [],
                    gaps: [],
                    borrows: [],
                    balancesCents: {},
                    netInvestedCents: {},
                  ),
                  now: DateTime(2026, 12, 9),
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

    expect(find.text('花呗'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '66.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final input = (result! as AddTxnEntry).input;
    expect(input.accountHint, '花呗');
    expect(input.smartRepaymentPlanId, isNull);
  });
}
