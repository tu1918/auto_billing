// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_tree_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';
import 'package:flowledger/ui/widgets/budget_pace_bar.dart';

import '../support/planning_test_support.dart';

Future<void> _pumpRules(
  WidgetTester tester,
  dynamic session,
  PlanRuleCategory category,
) async {
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PlanRulesView(
          session: session,
          category: category,
          bottomInset: 0,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('收入与分配页按规则语义分组，互不串页', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await createRecurringActivity(
      session: session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 2000000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
    );
    await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
    );
    await createRecurringActivity(
      session: session,
      title: '每月存一点',
      direction: PlanBudgetDirection.inflow,
      amountCents: 50000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
      savingPlan: true,
    );
    await createExpenseBudgetTree(
      session: session,
      title: '生活费',
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      totalCents: 200000,
      ownCents: 200000,
      items: const [],
    );
    await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '旅行基金',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2027, 6, 1),
        targetCents: 500000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    final incomeRef = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '年终奖',
        direction: PlanBudgetDirection.inflow,
        amountCents: 500000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 20),
          end: DateTime(2026, 12, 20),
        ),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(
              day: DateTime(2026, 12, 20),
              amountCents: 500000,
            ),
          ],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: incomeRef.id, usage: PlanUsage.detail),
    );

    await _pumpRules(tester, session, PlanRuleCategory.income);
    expect(find.text('工资'), findsOneWidget);
    expect(find.text('年终奖'), findsOneWidget);
    expect(find.byKey(const ValueKey('income-rules-list')), findsOneWidget);
    expect(find.text('房租'), findsNothing);
    expect(find.text('生活费'), findsNothing);
    expect(find.text('旅行基金'), findsNothing);
    expect(find.text('每月存一点'), findsNothing);

    await _pumpRules(tester, session, PlanRuleCategory.allocation);
    expect(find.text('房租'), findsOneWidget);
    expect(find.text('生活费'), findsOneWidget);
    expect(find.text('旅行基金'), findsOneWidget);
    expect(find.text('每月存一点'), findsOneWidget);
    expect(find.byKey(const ValueKey('allocation-rules-list')), findsOneWidget);
    expect(find.text('工资'), findsNothing);
    expect(find.text('年终奖'), findsNothing);
  });

  testWidgets('预算进度条末端画灰色垫付占用段，并显示原预算公式', (tester) async {
    final envelope = BudgetEnvelope(
      planId: 'plan-1',
      period: BudgetPeriodUnit.month,
      periodStart: DateTime(2026, 12, 1),
      periodEnd: DateTime(2027, 1, 1),
      direction: PlanDirection.outflow,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      actualCents: 20000,
      committedCents: 0,
      forecastCents: 0,
      rolloverPolicy: BudgetRolloverPolicy.none,
      advanceOccupiedCents: 30000,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              BudgetPaceBar(envelope: envelope),
              const SizedBox(height: 12),
              BudgetAvailabilityBars(envelope: envelope),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('budget-advance-occupied:plan-1')),
      findsOneWidget,
    );
    expect(
      find.text('原预算 ¥ 1000.00 − 垫付 ¥ 300.00 = 实际预算 ¥ 700.00'),
      findsOneWidget,
    );
    expect(envelope.actualBudgetCents, 70000);
    expect(envelope.spendableAvailableCents, 50000);
  });
  testWidgets('攒钱计划、支出预算、收入目标各自一张独立卡片，进度挂在各自节点行下', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final savingId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '旅行基金',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2027, 6, 1),
        targetCents: 500000,
        targetDirection: PlanTargetDirection.inflow,
      ),
      initialSavedCents: 100000,
    );
    final budgetId = await createExpenseBudgetTree(
      session: session,
      title: '生活费',
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      totalCents: 200000,
      ownCents: 200000,
      items: const [],
    );
    final incomeId = await createUnifiedIncomePlan(
      session: session,
      title: '年终奖目标',
      amountCents: 400000,
      day: DateTime(2026, 12, 1),
      end: DateTime(2027, 3, 31),
      target: true,
    );

    await _pumpRules(tester, session, PlanRuleCategory.allocation);
    // 每个计划一张独立卡片，进度挂在节点自己那一行下面。
    final savingCard = find.byKey(ValueKey('plan-card:$savingId'));
    final budgetCard = find.byKey(ValueKey('plan-card:$budgetId'));
    expect(savingCard, findsOneWidget);
    expect(budgetCard, findsOneWidget);
    final savingBar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byKey(ValueKey('rule-node-$savingId')),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(savingBar.value, closeTo(0.2, 0.001));
    expect(find.text('¥ 1000.00 / ¥ 5000.00'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('rule-node-$budgetId')),
        matching: find.byType(BudgetPaceBar),
      ),
      findsOneWidget,
    );
    // 父计划（支出预算）和子计划一样，数字收在进度条右侧，日期里不再挂类型标签。
    expect(find.text('¥ 0.00 / ¥ 2000.00'), findsOneWidget);

    await _pumpRules(tester, session, PlanRuleCategory.income);
    final incomeCard = find.byKey(ValueKey('plan-card:$incomeId'));
    expect(incomeCard, findsOneWidget);
    final incomeBar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byKey(ValueKey('rule-node-$incomeId')),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(incomeBar.value, closeTo(0, 0.001));
    expect(find.text('¥ 0.00 / ¥ 4000.00'), findsOneWidget);
  });

  testWidgets('父计划和每个子计划各自画自己的进度条，互不汇总', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '生活费',
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      totalCents: 200000,
      ownCents: 120000,
      items: const [],
    );
    final childId = await addSubPlan(
      session: session,
      parentId: rootId,
      title: '餐饮',
      amountCents: 80000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    await _pumpRules(tester, session, PlanRuleCategory.allocation);
    final rootRow = find.byKey(ValueKey('rule-node-$rootId'));
    final childRow = find.byKey(ValueKey('rule-node-$childId'));
    expect(rootRow, findsOneWidget);
    expect(childRow, findsOneWidget);
    // 同一张卡里：父计划是预算节奏条，子计划按自己的金额给比例进度。
    expect(
      find.descendant(of: rootRow, matching: find.byType(BudgetPaceBar)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: childRow, matching: find.byType(BudgetPaceBar)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: childRow,
        matching: find.byType(LinearProgressIndicator),
      ),
      findsOneWidget,
    );
    final childBar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: childRow,
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(childBar.value, closeTo(0, 0.001));
    expect(find.text('¥ 0.00 / ¥ 800.00'), findsOneWidget);
    expect(find.text('¥ 0.00 / ¥ 2000.00'), findsOneWidget);
    // 支出预算节点的日期不再带「预算」类型标签。
    expect(find.textContaining('2026-12-01 ~ 2026-12-31'), findsWidgets);
    expect(find.textContaining('· 预算'), findsNothing);
    // 两条进度条各在自己的行里：子计划在父计划下面，并按层级向右缩进。
    final rootRect = tester.getRect(
      find.descendant(of: rootRow, matching: find.byType(BudgetPaceBar)),
    );
    final childRect = tester.getRect(
      find.descendant(
        of: childRow,
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(childRect.top, greaterThan(rootRect.bottom));
    expect(childRect.left, greaterThan(rootRect.left));
  });
}
