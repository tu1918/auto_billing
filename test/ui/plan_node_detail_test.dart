// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/account_tracking_scope.dart';
import 'package:flowledger/ui/pages/plan_node_detail_page.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> _openMenuItem(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('统一节点详情可以记一笔结算、修改名称金额并封存', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '兼职结算',
        direction: PlanBudgetDirection.inflow,
        amountCents: 320000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 320000)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.detail),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('兼职结算'), findsWidgets);
    // 已结 / 总额改成进度条，金额标签在进度条右侧。
    expect(find.byKey(const ValueKey('plan-node-progress')), findsOneWidget);
    expect(find.text('¥ 0.00 / ¥ 3200.00'), findsOneWidget);
    expect(find.textContaining('还差'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('plan-node-settle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-settle-confirm')));
    await tester.pumpAndSettle();
    expect(session.planFunding.actualReceivedByNode(ref.id), 320000);

    await _openMenuItem(tester, 'plan-node-edit');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-revise-title')),
      '年终奖',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-revise-amount')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-revise-confirm')));
    await tester.pumpAndSettle();
    final node = session.planBudgetView.byId(ref.id)!;
    expect(node.title, '年终奖');
    expect(node.amountCents, 500000);

    await _openMenuItem(tester, 'plan-node-seal');
    await tester.pumpAndSettle();
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds,
      contains(ref.id),
    );
    expect(find.byKey(const ValueKey('plan-node-settle')), findsNothing);
  });

  testWidgets('统一节点详情可以修改计划时间，结束日可清空为长期', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '旅行',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.subPlan),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openMenuItem(tester, 'plan-node-edit');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('plan-node-revise-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-revise-end-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-revise-confirm')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.byId(ref.id)!;
    expect(node.period.start, DateTime(2026, 12, 10));
    expect(node.period.end, isNull);
  });

  testWidgets('统一节点详情可以关联已有流水，只占用其中一部分金额', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 12),
      counterparty: '便利店',
      description: '午饭',
    );
    final txn = session.view.txnsOf().single;
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 50000)],
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final balanceBefore = session.view.balancesCents[accountId];
    final txnCountBefore = session.view.txnsOf().length;

    await _openMenuItem(tester, 'plan-node-link');
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('plan-node-link-txn:${txn.id}')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-link-amount')),
      '120',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-link-confirm')));
    await tester.pumpAndSettle();

    expect(session.planFunding.actualPaidByNode(ref.id), 12000);
    expect(session.planFunding.settlements.single.ledgerTxnId, txn.id);
    // 关联不重复记账：不写新流水，也不改变余额。
    expect(session.view.txnsOf(), hasLength(txnCountBefore));
    expect(session.view.balancesCents[accountId], balanceBefore);
  });

  testWidgets('统一节点详情可以新增子计划，额度从父计划让出', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '兼职结算',
        direction: PlanBudgetDirection.inflow,
        amountCents: 320000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 320000)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.subPlan),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('可以把这笔计划拆成几部分，各自结算。'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-node-add-child')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-title')),
      '定金部分',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-amount')),
      '1200',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-child-confirm')));
    await tester.pumpAndSettle();

    final children = session.planBudgetView.childrenOf(ref.id).toList();
    expect(children, hasLength(2));
    final child = children.singleWhere((node) => node.title == '定金部分');
    expect(child.amountCents, 120000);
    expect(child.parentId, ref.id);
    // 新增子计划后父计划不再「自己负责」：剩余 2000 也拆成另一个子计划。
    expect(session.planBudgetView.ownAmountAt(ref.id), 0);
    final remainder = children.singleWhere((node) => node.title == '剩余额度');
    expect(remainder.amountCents, 200000);
    final policy = session.planSemantics.of(child.id)!;
    expect(policy.usage, PlanUsage.subPlan);
    expect(find.text('定金部分'), findsWidgets);

    // 点子计划行进入子计划自己的详情。
    await tester.tap(find.byKey(ValueKey('plan-node-child-${child.id}')));
    await tester.pumpAndSettle();
    expect(find.text('可以把这笔计划拆成几部分，各自结算。'), findsOneWidget);
  });

  testWidgets('父计划带预计落点账户时，新增子计划会把账户下移到叶子', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '报销款',
        direction: PlanBudgetDirection.inflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 50000)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        usage: PlanUsage.subPlan,
        preferredAccountId: accountId,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('plan-node-add-child')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-title')),
      '第一笔报销',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-amount')),
      '300',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-child-confirm')));
    await tester.pumpAndSettle();

    final child = session.planBudgetView
        .childrenOf(ref.id)
        .singleWhere((node) => node.title == '第一笔报销');
    // 账户关联只留在叶子上：父计划清空，默认预填给新子计划。
    expect(session.planSemantics.of(ref.id)!.preferredAccountId, isNull);
    expect(session.planSemantics.of(child.id)!.preferredAccountId, accountId);

    // 第二个子计划可以明确不挂账户。
    await tester.tap(find.byKey(const ValueKey('plan-node-add-child')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-title')),
      '第二笔报销',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-amount')),
      '200',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-child-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('结算时再定').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-child-confirm')));
    await tester.pumpAndSettle();

    final children = session.planBudgetView.childrenOf(ref.id).toList();
    expect(children, hasLength(2));
    expect(
      session.planSemantics.of(children.last.id)!.preferredAccountId,
      isNull,
    );
  });

  testWidgets('子计划额度超过父计划总额时按追加扩大根计划', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '年货',
        direction: PlanBudgetDirection.outflow,
        amountCents: 320000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 320000)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.subPlan),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: ref.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-add-child')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-title')),
      '大件',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-amount')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-child-confirm')));
    await tester.pumpAndSettle();

    final parent = session.planBudgetView.byId(ref.id)!;
    expect(parent.amountCents, 500000);
    expect(session.planBudgetView.ownAmountAt(ref.id), 0);
    expect(
      session.planBudgetView.childrenOf(ref.id).single.amountCents,
      500000,
    );
  });

  testWidgets('账户关闭时节点详情不露出预计账户和入账动作', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final day = DateTime(2026, 12, 20);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '押金',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [PlanBudgetAmountOnDay(day: day, amountCents: 50000)],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        usage: PlanUsage.detail,
        preferredAccountId: accountId,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AccountTrackingScope(
          enabled: false,
          child: Scaffold(
            body: PlanNodeDetailPage(session: session, nodeId: ref.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('账户'), findsNothing);
    expect(find.byKey(const ValueKey('plan-node-settle')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-node-link')), findsOneWidget);
  });

  testWidgets('攒钱计划详情隐藏子计划卡片，编辑/关联/封存/删除收进更多操作', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '旅行基金',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 16),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: goalId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('子计划'), findsNothing);
    expect(find.text('用途'), findsNothing);
    expect(find.text('承诺'), findsNothing);
    expect(find.byKey(const ValueKey('plan-save-one')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-node-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-node-link')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-node-seal')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-node-delete')), findsOneWidget);
  });
}
