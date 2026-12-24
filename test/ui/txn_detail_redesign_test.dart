import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/widgets/ledger_glass_button.dart';
import 'package:flowledger/ui/widgets/recurring_params_dialog.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';

const _wechatAccountId = 'acct:零钱';

const _wechat = Account(
  id: _wechatAccountId,
  displayName: '微信零钱',
  type: AccountType.wechatWallet,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

const _bank = Account(
  id: 'acct:银行卡',
  displayName: '招商银行',
  type: AccountType.bankCard,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

Txn _txn({String? accountId = _wechatAccountId}) => Txn(
  id: 'txn',
  accountId: accountId,
  occurredAt: DateTime(2026, 12, 9, 12),
  amountCents: 12860,
  direction: Direction.outflow,
  counterparty: '盒马鲜生',
  description: '今晚的菜和水果',
  externalId: '4200002',
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'raw',
  rowIndex: 1,
  platforms: const {TxnPlatform.wechat},
  layer: PaymentLayer.leg,
  categoryId: 'cat:expense.food.lunch',
  categoryPath: '餐饮 / 午餐',
  categorySource: CategorySource.user,
  billCategoryHint: '食品生鲜',
);

LedgerView _view() => LedgerView(
  accounts: const [_wechat, _bank],
  txns: [_txn()],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: {_wechat.id: 0, _bank.id: 0},
  netInvestedCents: const {},
  categories: const CategoryTree(nodes: builtInCategories),
  paths: const [],
);

TxnDetailActions _actions({
  Future<void> Function(String accountId)? setAccount,
  Future<void> Function(String counterparty)? setCounterparty,
  Future<void> Function({String? title, int? amountCents, String? description})?
  setDetails,
}) => (
  setFlow: (_) async {},
  setTransfer: ({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  }) async {},
  setAccount: setAccount ?? (_) async {},
  setCounterparty: setCounterparty ?? (_) async {},
  setCategory: (_) async {},
  setDetails:
      setDetails ??
      ({String? title, int? amountCents, String? description}) async {},
  delete: () async {},
  onChanged: null,
);

Future<void> _pumpSheet(
  WidgetTester tester, {
  required TxnDetailActions actions,
  Txn? txn,
  LedgerView? view,
  AdvanceActions? advanceActions,
  RecurringActions? recurringActions,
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
                txn: txn ?? _txn(),
                view: view ?? _view(),
                actions: actions,
                advanceActions: advanceActions,
                recurringActions: recurringActions,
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

/// 右上角「更多操作」与顶栏的更多工具共用同一套玻璃菜单组件。
Future<void> _openTxnMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
  await tester.pumpAndSettle();
}

RecurringActions _recurringActions({
  RecurringFromTxn? Function()? onCreate,
  List<RecurringFromTxn> created = const [],
  void Function(String ruleId, DateTime effectiveFrom)? onStop,
  RecurringRule? Function(Txn txn)? ruleOf,
}) => RecurringActions(
  createFromTxn: (input) async {
    onCreate?.call();
    created.add(input);
    return 'rule-new';
  },
  revise: (_, __) async {},
  stop: (ruleId, {required effectiveFrom}) async {
    onStop?.call(ruleId, effectiveFrom);
  },
  ruleOf: ruleOf,
);

AdvanceActions _advanceActions({
  void Function(DateTime? dueAt)? onMarkReimbursable,
  void Function(DateTime? dueAt)? onMarkPayable,
  void Function(String txnId, String profileId)? onAssignRepaymentPlan,
  List<SmartRepaymentPlanProfile> repaymentPlans = const [],
}) => AdvanceActions(
  markReimbursable:
      ({
        required txnId,
        required externalParty,
        dueAt,
        reason,
        settleToOrigin = true,
        budgetId,
      }) async {
        onMarkReimbursable?.call(dueAt);
      },
  markPayable:
      ({
        required txnId,
        required externalParty,
        dueAt,
        reason,
        settleToOrigin = true,
      }) async {
        onMarkPayable?.call(dueAt);
      },
  settle: ({required borrowId, required amountCents, txnId}) async {},
  close: (_) async {},
  cancel: (_) async {},
  repaymentPlans: repaymentPlans,
  assignToRepaymentPlan: onAssignRepaymentPlan == null
      ? null
      : ({required txnId, required profileId}) async =>
            onAssignRepaymentPlan(txnId, profileId),
);

Future<void> _pumpMarkAdvance(
  WidgetTester tester, {
  required bool payable,
  required AdvanceActions advanceActions,
  Txn? txn,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => markTxnAdvance(
                context,
                txn: txn ?? _txn(),
                view: _view(),
                payable: payable,
                advanceActions: advanceActions,
                onChanged: null,
              ),
              child: const Text('打开标记'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开标记'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).last, '示例公司');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('party-create')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('消费可以标记到内置智能还款计划，不再要求选择往来对象', (tester) async {
    String? assignedTxn;
    String? assignedProfile;
    final actions = AdvanceActions(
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
      close: (_) async {},
      cancel: (_) async {},
      repaymentPlans: builtInSmartRepaymentPlanProfiles,
      assignToRepaymentPlan: ({required txnId, required profileId}) async {
        assignedTxn = txnId;
        assignedProfile = profileId;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => markTxnAdvance(
                context,
                txn: _txn(),
                view: _view(),
                payable: true,
                advanceActions: actions,
                onChanged: null,
              ),
              child: const Text('打开标记'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开标记'));
    await tester.pumpAndSettle();

    expect(find.text('加入哪个智能还款计划？'), findsOneWidget);
    expect(find.text('花呗'), findsOneWidget);
    expect(find.text('抖音月付'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();

    expect(assignedTxn, 'txn');
    expect(assignedProfile, huabeiRepaymentPlanId);
    expect(find.textContaining('已加入花呗还款计划'), findsOneWidget);
  });

  testWidgets('D-01 分类页与记一笔共用收支分组，资金转移归入不计入', (tester) async {
    await _pumpSheet(tester, actions: _actions());

    expect(find.text('流水详情'), findsNothing);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.lunch_dining), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsOneWidget);
    expect(find.byKey(const ValueKey('entry-primary-group')), findsOneWidget);
    expect(find.text('收入'), findsOneWidget);
    expect(find.text('待收'), findsOneWidget);
    // 周期是方式不是类型：修改分类的记法里不再有方式型选项。
    expect(find.text('周期性支出'), findsNothing);
    expect(find.text('资金转移'), findsNothing);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('entry-variant-receivable')),
          )
          .selected,
      isFalse,
    );

    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    expect(find.text('资金转移'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('周期性收入'), findsNothing);
  });

  testWidgets('D-02 账户行直接展开下拉并保存选择', (tester) async {
    String? changed;
    await _pumpSheet(
      tester,
      actions: _actions(setAccount: (id) async => changed = id),
    );

    await tester.tap(find.byKey(const ValueKey('txn-account-dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('招商银行'), findsOneWidget);

    await tester.tap(find.text('招商银行'));
    await tester.pumpAndSettle();

    expect(changed, _bank.id);
  });

  testWidgets('账户下拉只列账户，不混入智能还款计划', (tester) async {
    await _pumpSheet(
      tester,
      actions: _actions(),
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
        onAssignRepaymentPlan: (_, _) {},
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-account-dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('花呗'), findsNothing);
    expect(find.text('智能还款计划 · 记入待还'), findsNothing);
  });

  testWidgets('负债账户里的消费在详情中自动关联对应还款计划', (tester) async {
    const huabei = Account(
      id: huabeiPlanAccountId,
      displayName: '花呗',
      type: AccountType.huabei,
      claimed: true,
      openingBalanceCents: 0,
      countsAsAsset: false,
    );
    final txn = _txn(accountId: huabeiPlanAccountId)
        .copyWith(accountKind: AccountKind.debt);
    final view = LedgerView(
      accounts: const [_wechat, _bank, huabei],
      txns: [txn],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {
        _wechatAccountId: 0,
        'acct:银行卡': 0,
        huabeiPlanAccountId: -12860,
      },
      netInvestedCents: const {},
      categories: const CategoryTree(nodes: builtInCategories),
      paths: const [],
    );

    await _pumpSheet(
      tester,
      txn: txn,
      view: view,
      actions: _actions(),
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
      ),
    );

    final row = find.byKey(const ValueKey('txn-repayment-plan'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('负债')), findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.textContaining('花呗还款计划')),
      findsOneWidget,
    );
  });

  testWidgets('支出详情可直接记入尚未建号的智能还款计划', (tester) async {
    String? assignedTxn;
    String? assignedProfile;
    await _pumpSheet(
      tester,
      actions: _actions(),
      recurringActions: _recurringActions(),
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
        onAssignRepaymentPlan: (txnId, profileId) {
          assignedTxn = txnId;
          assignedProfile = profileId;
        },
      ),
    );

    // 支出右上角同时有待收、待还、分期、周期；待还才是智能还款计划入口。
    await _openTxnMenu(tester);
    expect(find.text('待收'), findsOneWidget);
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-mark-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();

    expect(assignedTxn, 'txn');
    expect(assignedProfile, huabeiRepaymentPlanId);
    expect(find.text('已加入花呗还款计划'), findsOneWidget);
  });

  testWidgets('关闭账户功能时支出详情仍可选择智能还款计划', (tester) async {
    final txn = _txn(accountId: null);
    final view = LedgerView(
      accounts: const [],
      txns: [txn],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
      categories: const CategoryTree(nodes: builtInCategories),
      paths: const [],
    );
    String? assignedTxn;
    String? assignedProfile;
    await _pumpSheet(
      tester,
      txn: txn,
      view: view,
      actions: _actions(),
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
        onAssignRepaymentPlan: (txnId, profileId) {
          assignedTxn = txnId;
          assignedProfile = profileId;
        },
      ),
    );

    // 关闭账户功能时没有账户下拉，智能还款计划仍然只在右上角菜单里。
    expect(find.byKey(const ValueKey('txn-account-dropdown')), findsNothing);
    await _openTxnMenu(tester);
    await tester.tap(find.byKey(const ValueKey('txn-mark-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();

    expect(assignedTxn, 'txn');
    expect(assignedProfile, huabeiRepaymentPlanId);
    expect(find.text('已加入花呗还款计划'), findsOneWidget);
  });

  testWidgets('支出详情可选择已有负债账户', (tester) async {
    const liability = Account(
      id: huabeiPlanAccountId,
      displayName: '花呗',
      type: AccountType.huabei,
      claimed: true,
      openingBalanceCents: 0,
      countsAsAsset: false,
    );
    final txn = _txn();
    final view = LedgerView(
      accounts: const [_wechat, liability],
      txns: [txn],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
      categories: const CategoryTree(nodes: builtInCategories),
      paths: const [],
    );
    String? changed;
    await _pumpSheet(
      tester,
      txn: txn,
      view: view,
      actions: _actions(setAccount: (id) async => changed = id),
    );

    await tester.tap(find.byKey(const ValueKey('txn-account-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('花呗').last);
    await tester.pumpAndSettle();

    expect(changed, huabeiPlanAccountId);
  });

  testWidgets('关闭账户功能时收入详情不提供智能还款计划选择', (tester) async {
    final txn = _txn(accountId: null)
        .copyWith(flow: FlowKind.income, direction: Direction.inflow);
    final view = LedgerView(
      accounts: const [],
      txns: [txn],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
      categories: const CategoryTree(nodes: builtInCategories),
      paths: const [],
    );
    await _pumpSheet(
      tester,
      txn: txn,
      view: view,
      actions: _actions(),
      accountTrackingEnabled: false,
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
        onAssignRepaymentPlan: (_, _) {},
      ),
    );

    expect(find.byKey(const ValueKey('txn-account-dropdown')), findsNothing);
    expect(find.text('记入智能还款计划'), findsNothing);
  });

  testWidgets('D-03 对方和说明无需全局编辑即可修改', (tester) async {
    String? counterparty;
    String? savedDescription;
    await _pumpSheet(
      tester,
      actions: _actions(
        setCounterparty: (value) async => counterparty = value,
        setDetails:
            ({String? title, int? amountCents, String? description}) async {
              savedDescription = description;
            },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-edit-counterparty')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '街角咖啡');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(counterparty, '街角咖啡');

    await tester.tap(find.byKey(const ValueKey('txn-edit-description')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '和朋友');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(savedDescription, '和朋友');
  });

  testWidgets('D-04 更多信息直接展示且不再展示账单分类', (tester) async {
    await _pumpSheet(tester, actions: _actions());

    expect(find.text('更多信息'), findsOneWidget);
    expect(find.text('账单分类'), findsNothing);
    expect(find.text('归类来源'), findsOneWidget);
    expect(find.text('账单分类'), findsNothing);
  });

  testWidgets('D-05 卡片图标和编辑标签共用左侧基线', (tester) async {
    await _pumpSheet(tester, actions: _actions());

    final icon = find.byKey(const ValueKey('txn-account-leading'));
    final counterparty = find.byKey(
      const ValueKey('txn-edit-counterparty-label'),
    );
    final description = find.byKey(
      const ValueKey('txn-edit-description-label'),
    );

    expect(icon, findsOneWidget);
    expect(counterparty, findsOneWidget);
    expect(description, findsOneWidget);
    final left = tester.getTopLeft(icon).dx;
    // GlassButton keeps its spring transform at rest; allow sub-pixel matrix
    // rounding without weakening the shared-baseline check.
    expect(tester.getTopLeft(counterparty).dx, closeTo(left, 0.01));
    expect(tester.getTopLeft(description).dx, closeTo(left, 0.01));
  });

  testWidgets('D-06 收入底部提供待还主按钮和删除描边按钮', (tester) async {
    String? markedTxn;
    final income = _txn().copyWith(
      direction: Direction.inflow,
      flow: FlowKind.income,
    );
    await _pumpSheet(
      tester,
      txn: income,
      actions: _actions(),
      advanceActions: AdvanceActions(
        markReimbursable: ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
          settleToOrigin = true,
          budgetId,
        }) async {},
        markPayable:
            ({
              required txnId,
              required externalParty,
              dueAt,
              reason,
              settleToOrigin = true,
            }) async {
              markedTxn = txnId;
            },
        settle: ({required borrowId, required amountCents, txnId}) async {},
        close: (_) async {},
        cancel: (_) async {},
      ),
    );

    final delete = find.byKey(const ValueKey('txn-delete'));
    final deleteSize = tester.getSize(delete);
    expect(tester.widget(delete), isA<LedgerGlassButton>());
    expect(deleteSize.height, 50);
    // 长条药丸：铺满底栏内容宽，远宽于高。
    expect(deleteSize.width, greaterThan(deleteSize.height * 4));

    // 待还与删除分开：待还收在右上角「更多操作」，删除是底部长条药丸。
    await _openTxnMenu(tester);
    expect(find.text('待还'), findsOneWidget);
    expect(
      tester.widget(find.byKey(const ValueKey('txn-mark-payable'))),
      isA<GlassMenuItem>(),
    );
    await tester.tap(find.byKey(const ValueKey('txn-mark-payable')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '小李');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '标记'));
    await tester.pumpAndSettle();

    expect(markedTxn, income.id);
  });

  testWidgets('M-01 标记待收不设日期时不传默认到期日', (tester) async {
    DateTime? savedDueAt;
    await _pumpMarkAdvance(
      tester,
      payable: false,
      advanceActions: _advanceActions(
        onMarkReimbursable: (dueAt) => savedDueAt = dueAt,
      ),
    );

    expect(find.textContaining('垫付期间不计消费支出'), findsNothing);
    expect(find.byKey(const ValueKey('txn-advance-due-date')), findsOneWidget);
    expect(find.text('补回原账户'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('txn-advance-settle-origin')),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, '标记'));
    await tester.pumpAndSettle();

    expect(savedDueAt, isNull);
  });

  testWidgets('M-03 原流水没有账户时不提供补回原账户', (tester) async {
    await _pumpMarkAdvance(
      tester,
      payable: false,
      txn: _txn(accountId: null),
      advanceActions: _advanceActions(),
    );

    expect(find.text('补回原账户'), findsNothing);
    expect(
      find.byKey(const ValueKey('txn-advance-settle-origin')),
      findsNothing,
    );
  });

  testWidgets('M-02 标记待收可以选择约定归还日期', (tester) async {
    DateTime? savedDueAt;
    await _pumpMarkAdvance(
      tester,
      payable: false,
      advanceActions: _advanceActions(
        onMarkReimbursable: (dueAt) => savedDueAt = dueAt,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-advance-due-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('-12-15'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '标记'));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    expect(savedDueAt, DateTime(now.year, now.month, 15, 12));
  });

  testWidgets('R-01 消费右上角把加入智能还款计划、分期和周期作为独立动作', (tester) async {
    final created = <RecurringFromTxn>[];
    await _pumpSheet(
      tester,
      actions: _actions(),
      advanceActions: _advanceActions(),
      recurringActions: _recurringActions(created: created),
    );

    // 一次性是账单本身的状态，不再作为按钮出现；周期动作收在「更多操作」，
    // 菜单收起时这些动作不在树上。
    expect(find.text('一次性'), findsNothing);
    expect(find.text('删除'), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-recurring')), findsNothing);

    await _openTxnMenu(tester);
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);

    // 「周期」直接进入参数窗，不再先进入中间的二选一弹层。
    await tester.tap(find.byKey(const ValueKey('txn-recurring')));
    await tester.pumpAndSettle();

    // 参数窗：默认每月、首期推到下一期，保存后规则带上来源流水。
    await tester.tap(find.byKey(const ValueKey('recurring-save')));
    await tester.pumpAndSettle();

    expect(created, hasLength(1));
    final input = created.single;
    expect(input.kind, PlanKind.expense);
    expect(input.amountCents, 12860);
    expect(input.sourceTxnId, 'txn');
    expect(input.recurrence.interval, 1);
    expect(input.recurrence.unit, RecurrenceUnit.month);
    expect(input.accountId, 'acct:零钱');
    expect(input.categoryId, 'cat:expense.food.lunch');
    expect(input.firstDueAt, DateTime(2027, 1, 9));

    // 创建后菜单项显示频率标签，再点开是修改与停止。
    // 等创建提示的 SnackBar 自动消失，别挡住底部按钮。
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await _openTxnMenu(tester);
    expect(find.text('每月'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-recurring')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('txn-recurring-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-recurring-stop')), findsOneWidget);
  });

  testWidgets('R-04 待收流水可以设分期，规则挂欠条并按期数均摊', (tester) async {
    final created = <RecurringFromTxn>[];
    final advanceTxn = _txn().copyWith(
      advanceId: 'borrow-1',
      advanceRole: AdvanceRole.origin,
      advanceKind: AdvanceKind.reimbursement,
      advanceState: AdvanceState.claimable,
    );
    await _pumpSheet(
      tester,
      actions: _actions(),
      txn: advanceTxn,
      recurringActions: _recurringActions(created: created),
    );

    // 待收流水同样通过右上角的三个入口规划；分期是独立动作。
    await _openTxnMenu(tester);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-installment')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('recurring-occurrences')),
      '12',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-save')));
    await tester.pumpAndSettle();

    expect(created, hasLength(1));
    final input = created.single;
    expect(input.kind, PlanKind.receivable);
    expect(input.advanceId, 'borrow-1');
    // 128.60 元分 12 期，每期向上取整到分。
    expect(input.amountCents, (12860 / 12).ceil());
    expect(input.endDate, isNotNull);
  });

  testWidgets('R-02 分期固定期数，规则挂在流水上后显示期数并可停止', (tester) async {
    final created = <RecurringFromTxn>[];
    String? stoppedRuleId;
    final rule = RecurringRule(
      id: 'rule-1',
      anchorDate: DateTime(2026, 12, 9),
      versions: [
        RecurringRuleVersion(
          effectiveFrom: DateTime(2027, 1, 9),
          kind: PlanKind.expense,
          title: '盒马鲜生',
          amount: AmountPolicy.fixed(12860),
          recurrence: RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
          timingCertainty: TimingCertainty.fixed,
          accountId: _wechat.id,
          endDate: DateTime(2027, 12, 9),
          sourceTxnId: 'txn',
        ),
      ],
    );
    await _pumpSheet(
      tester,
      actions: _actions(),
      recurringActions: _recurringActions(
        created: created,
        onStop: (ruleId, _) => stoppedRuleId = ruleId,
        ruleOf: (txn) => rule,
      ),
    );

    // 打开更多操作就知道这笔已经挂在周期规则上：每月 · 12期。
    expect(find.text('一次性'), findsNothing);
    await _openTxnMenu(tester);
    expect(find.text('每月 · 12期'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-recurring')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-recurring-stop')));
    await tester.pumpAndSettle();

    expect(stoppedRuleId, 'rule-1');
    // 停止后菜单项回到「周期」动作，不再出现「一次性」这个伪选项。
    expect(find.text('一次性'), findsNothing);
    await _openTxnMenu(tester);
    expect(find.text('周期'), findsOneWidget);
  });

  testWidgets('R-03 不计入的流水不提供周期记法', (tester) async {
    await _pumpSheet(
      tester,
      actions: _actions(),
      txn: _txn().copyWith(flow: FlowKind.excluded),
    );
    expect(find.byKey(const ValueKey('txn-actions-menu')), findsNothing);
  });

  testWidgets('支出标记待收后仍能加入智能还款计划', (tester) async {
    String? assignedTxn;
    String? assignedProfile;
    final base = _txn();
    final txn = base.copyWith(
      advanceId: 'adv',
      advanceRole: AdvanceRole.origin,
      advanceKind: AdvanceKind.reimbursement,
      advanceState: AdvanceState.claimable,
    );
    final borrow = Borrow(
      id: 'adv',
      fromAccountId: _wechatAccountId,
      toAccountId: null,
      amountCents: 12860,
      borrowedAt: DateTime(2026, 12, 9, 12),
      dueAt: null,
      reason: '同事垫付',
      repaidCents: 0,
      advanceKind: AdvanceKind.reimbursement,
      originTxnId: base.id,
      externalParty: '同事',
    );
    final view = LedgerView(
      accounts: const [_wechat, _bank],
      txns: [txn],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: [borrow],
      balancesCents: const {_wechatAccountId: 0, 'acct:银行卡': 0},
      netInvestedCents: const {},
      categories: const CategoryTree(nodes: builtInCategories),
      paths: const [],
    );
    await _pumpSheet(
      tester,
      txn: txn,
      view: view,
      actions: _actions(),
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
        onAssignRepaymentPlan: (txnId, profileId) {
          assignedTxn = txnId;
          assignedProfile = profileId;
        },
      ),
    );

    // 待收已经挂上了，待还（智能还款计划）仍然可选。
    await _openTxnMenu(tester);
    expect(find.text('待收'), findsOneWidget);
    expect(find.text('待还'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-mark-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();

    expect(assignedTxn, txn.id);
    expect(assignedProfile, huabeiRepaymentPlanId);
    expect(find.text('已加入花呗还款计划'), findsOneWidget);
  });

  testWidgets('支出归入智能还款计划后仍能标记待收', (tester) async {
    String? markedTxn;
    const huabei = Account(
      id: huabeiPlanAccountId,
      displayName: '花呗',
      type: AccountType.huabei,
      claimed: true,
      openingBalanceCents: 0,
      countsAsAsset: false,
    );
    final txn = _txn(accountId: huabeiPlanAccountId)
        .copyWith(accountKind: AccountKind.debt);
    final view = LedgerView(
      accounts: const [_wechat, _bank, huabei],
      txns: [txn],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {
        _wechatAccountId: 0,
        'acct:银行卡': 0,
        huabeiPlanAccountId: -12860,
      },
      netInvestedCents: const {},
      categories: const CategoryTree(nodes: builtInCategories),
      paths: const [],
    );
    await _pumpSheet(
      tester,
      txn: txn,
      view: view,
      actions: _actions(),
      advanceActions: _advanceActions(
        repaymentPlans: builtInSmartRepaymentPlanProfiles,
        onMarkReimbursable: (_) => markedTxn = txn.id,
      ),
    );

    await _openTxnMenu(tester);
    expect(find.text('待收'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-mark-receivable')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '同事');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '标记'));
    await tester.pumpAndSettle();

    expect(markedTxn, txn.id);
  });
}
