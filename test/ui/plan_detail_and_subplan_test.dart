// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_tree_adapter.dart';
import 'package:flowledger/ui/pages/expense_plan_editor_page.dart';
import 'package:flowledger/ui/pages/plan_node_detail_page.dart';
import 'package:flowledger/ui/widgets/ledger_glass_card.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

PlanBudgetPeriod december() =>
    PlanBudgetPeriod(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 31));

void main() {
  test('旧的活动节点按明细读回', () {
    expect(planUsageOf('activity'), PlanUsage.detail);
    expect(planUsageOf('detail'), PlanUsage.detail);
    expect(planUsageOf('subPlan'), PlanUsage.subPlan);
    expect(planUsageOf(null), PlanUsage.budget);
  });

  testWidgets('支出预算上子计划与明细分成两张卡', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: december(),
      totalCents: 100000,
      ownCents: 60000,
      items: [
        ExpenseBudgetItemInput(
          title: '房租',
          amountCents: 40000,
          date: DateTime(2026, 12, 5),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExpensePlanEditorPage(
            session: session,
            initialPeriod: ReportPeriod.covering(
              DateTime(2026, 12, 15),
              ReportPeriodUnit.month,
            ),
            nodeId: rootId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 两张卡都在，各自只列自己的东西。
    expect(find.text('明细'), findsOneWidget);
    expect(find.text('子计划'), findsOneWidget);
    expect(find.text('房租'), findsOneWidget);
    expect(find.text('交通'), findsNothing);

    // 新增子计划收在右上角「更多操作」里：落在子计划卡里，不进明细卡。
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-plan-add-sub-plan')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-sub-plan-title')),
      '交通',
    );
    await tester.enterText(
      find.byKey(const ValueKey('budget-sub-plan-amount')),
      '200',
    );
    await tester.tap(find.byKey(const ValueKey('budget-sub-plan-confirm')));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('交通'),
      40,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('交通'), findsOneWidget);
    // 两张卡互不串：交通不在明细卡里，房租不在子计划卡里。
    final detailCard = find.ancestor(
      of: find.byKey(const ValueKey('expense-plan-item-0')),
      matching: find.byType(LedgerGlassCard),
    );
    final subPlanCard = find.ancestor(
      of: find.text('交通'),
      matching: find.byType(LedgerGlassCard),
    );
    expect(detailCard, findsOneWidget);
    expect(subPlanCard, findsOneWidget);
    expect(
      find.descendant(of: detailCard, matching: find.text('交通')),
      findsNothing,
    );
    expect(
      find.descendant(of: subPlanCard, matching: find.text('房租')),
      findsNothing,
    );

    final view = session.planBudgetView;
    final root = view.byId(rootId)!;
    final subPlan = view
        .childrenOf(rootId)
        .singleWhere((node) => node.title == '交通');
    expect(session.planSemantics.of(subPlan.id)!.usage, PlanUsage.subPlan);
    // 额度守恒：总额 = 自己负责 + 子计划 + 明细。新增子计划后，父预算剩下
    // 的 400 不再是「自己负责」，而是拆成一个「剩余额度」子计划。
    expect(root.amountCents, 100000);
    expect(view.ownAmountAt(rootId), 0);
    expect(view.allocatedByParent(rootId), 100000);
    final remainder = view
        .childrenOf(rootId)
        .singleWhere((node) => node.title == '剩余额度');
    expect(remainder.amountCents, 40000);
    expect(
      view.ownAmountAt(rootId) + view.allocatedByParent(rootId),
      root.amountCents,
    );
  });

  test('子计划与明细不重复计入计划列表与预算承诺', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: december(),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );
    final subPlanId = await addSubPlan(
      session: session,
      parentId: rootId,
      title: '交通',
      amountCents: 20000,
      start: DateTime(2026, 12, 15),
      end: DateTime(2026, 12, 15),
    );
    await addPlanDetail(
      session: session,
      parentId: subPlanId,
      title: '机票',
      amountCents: 15000,
      date: DateTime(2026, 12, 15),
    );

    // 计划列表：子计划只剩自己负责的 50，明细 150，合计还是 200。
    final planned = session.planning.flows
        .where((flow) => flow.spec.id == subPlanId || flow.spec.title == '机票')
        .fold<int>(0, (sum, flow) => sum + flow.spec.amount.expectedCents);
    expect(planned, 20000);

    // 预算卡的承诺 / 预计同样不重复：子计划、它的明细和剩余额度子计划
    // 各占各的，合起来正好是整笔预算。
    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.committedCents + envelope.forecastCents, 100000);
  });

  testWidgets('子计划下面还能再挂明细，两张卡各归各的', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: december(),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanNodeDetailPage(session: session, nodeId: rootId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 预算根上先加一个子计划。
    await tester.tap(find.byKey(const ValueKey('plan-node-add-child')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-title')),
      '交通',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-amount')),
      '200',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-child-confirm')));
    await tester.pumpAndSettle();

    final subPlan = session.planBudgetView
        .childrenOf(rootId)
        .singleWhere((node) => node.title == '交通');
    expect(session.planSemantics.of(subPlan.id)!.usage, PlanUsage.subPlan);

    // 进子计划里加一笔明细。
    await tester.tap(find.byKey(ValueKey('plan-node-child-${subPlan.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-add-detail')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plan-detail-title')),
      '机票',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-detail-amount')),
      '150',
    );
    await tester.tap(find.byKey(const ValueKey('plan-detail-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('机票'), findsOneWidget);
    final detail = session.planBudgetView.childrenOf(subPlan.id).single;
    expect(session.planSemantics.of(detail.id)!.usage, PlanUsage.detail);
    // 子计划自己的额度让给明细：200 = 明细 150 + 自己负责 50。
    expect(session.planBudgetView.ownAmountAt(subPlan.id), 5000);
    expect(session.planBudgetView.allocatedByParent(subPlan.id), 15000);
    // 明细不能再往下挂东西。
    await expectLater(
      addPlanDetail(
        session: session,
        parentId: detail.id,
        title: '再拆一笔',
        amountCents: 10000,
        date: DateTime(2026, 12, 10),
      ),
      throwsA(isA<ArgumentError>()),
    );
  });
}
