// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_tree_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flowledger/ui/pages/recurring_rule_detail_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('周期规则详情可以展开归属预算的子计划并进入详情', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final budgetId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );
    final subPlanId = await addSubPlan(
      session: session,
      parentId: budgetId,
      title: '餐饮',
      amountCents: 30000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final nestedId = await addSubPlan(
      session: session,
      parentId: subPlanId,
      title: '外卖',
      amountCents: 10000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final ruleId = await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 20000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 20),
      budgetId: budgetId,
    );
    final occurrence = session.planRecurrences
        .occurrencesOf(ruleId)
        .firstWhere((item) => item.period.containsDay(DateTime(2026, 12, 20)));

    usePhoneHeight(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: RecurringRuleDetailPage(session: session, ruleId: ruleId),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('归属预算：12 月支出预算'), findsOneWidget);
    expect(
      find.byKey(ValueKey('recurring-rule-detail-budget-child-$subPlanId')),
      findsNothing,
    );

    // 点归属预算展开：子计划、子计划的子计划与挂在预算下的期次都列出来。
    await tester.tap(
      find.byKey(const ValueKey('recurring-rule-detail-budget')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('recurring-rule-detail-budget-child-$subPlanId')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('recurring-rule-detail-budget-child-$nestedId')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey(
          'recurring-rule-detail-budget-child-${occurrence.nodeId}',
        ),
      ),
      findsOneWidget,
    );

    // 再点一次收起。
    await tester.tap(
      find.byKey(const ValueKey('recurring-rule-detail-budget')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('recurring-rule-detail-budget-child-$subPlanId')),
      findsNothing,
    );

    // 展开后点子计划进入计划详情。
    await tester.tap(
      find.byKey(const ValueKey('recurring-rule-detail-budget')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('recurring-rule-detail-budget-child-$subPlanId')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-node-detail-page')), findsOneWidget);
  });
}
