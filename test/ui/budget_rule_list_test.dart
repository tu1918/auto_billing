// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/budget_entry_plan_adapter.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';
import 'package:flowledger/ui/widgets/budget_entry_dialog.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<String> _createBudget(dynamic session) => createUnifiedBudgetFromEntry(
  session: session,
  input: const BudgetEntryInput(
    direction: PlanDirection.outflow,
    period: BudgetPeriodUnit.month,
    scope: BudgetScope.total,
    allocatedCents: 100000,
  ),
);

Future<void> _pumpAllocation(WidgetTester tester, dynamic session) async {
  usePhoneHeight(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PlanRulesView(
          session: session,
          category: PlanRuleCategory.allocation,
          bottomInset: 0,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('预算规则当期预算卡显示在分配页支出预算列表里', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final nodeId = await _createBudget(session);

    await _pumpAllocation(tester, session);

    expect(find.byKey(ValueKey('rule-node-$nodeId')), findsOneWidget);
    expect(find.text('¥ 0.00 / ¥ 1000.00'), findsOneWidget);
    expect(find.text('生活费预算、旅游经费、大额支出目标都在这里。'), findsNothing);
  });

  testWidgets('预算规则不再作为周期支出规则行重复出现', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await _createBudget(session);
    final rule = session.planRecurrences.current.values.single;

    await _pumpAllocation(tester, session);

    expect(find.byKey(ValueKey('rule-${rule.id}')), findsNothing);
    expect(find.text('周期支出规则'), findsOneWidget);
  });

  testWidgets('跨月后打开分配页自动物化当期预算并显示', (tester) async {
    final (session, clock) = await planningSession(now: DateTime(2026, 12, 15));
    await _createBudget(session);
    clock.value = DateTime(2027, 1, 2, 12);

    await _pumpAllocation(tester, session);

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2027, 1, 1));
    expect(find.byKey(ValueKey('rule-node-${envelope.planId}')), findsOneWidget);
  });
}
