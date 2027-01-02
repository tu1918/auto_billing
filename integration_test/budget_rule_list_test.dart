// ignore_for_file: deprecated_member_use
// iPhone 17 模拟器验收：预算规则的当期预算卡出现在分配页「支出预算」列表。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/budget_entry_plan_adapter.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';
import 'package:flowledger/ui/widgets/budget_entry_dialog.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/planning_test_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('预算规则当期预算卡显示在分配页支出预算列表', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final nodeId = await createUnifiedBudgetFromEntry(
      session: session,
      input: const BudgetEntryInput(
        direction: PlanDirection.outflow,
        period: BudgetPeriodUnit.month,
        scope: BudgetScope.total,
        allocatedCents: 100000,
      ),
    );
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

    expect(find.byKey(ValueKey('rule-node-$nodeId')), findsOneWidget);
    expect(find.text('¥ 0.00 / ¥ 1000.00'), findsOneWidget);
    expect(
      find.byKey(ValueKey('rule-${session.planRecurrences.current.keys.single}')),
      findsNothing,
    );
  });
}
