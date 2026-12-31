// ignore_for_file: deprecated_member_use
// iPhone 17 模拟器验收：支出预算新增子计划后，剩余金额拆成「剩余额度」子计划。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/pages/plan_node_detail_page.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/planning_test_support.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('支出预算新增子计划后剩余金额拆成另一个子计划', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final rootId = await createExpenseBudgetTree(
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
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: PlanNodeDetailPage(session: session, nodeId: rootId),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('plan-node-add-child')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-title')),
      '交通',
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-node-child-amount')),
      '200',
    );
    await tester.tap(find.byKey(const ValueKey('plan-node-child-confirm')));
    await _settle(tester);

    expect(find.text('剩余额度'), findsWidgets);
    final view = session.planBudgetView;
    expect(view.ownAmountAt(rootId), 0);
    final remainder = view
        .childrenOf(rootId)
        .singleWhere((node) => node.title == '剩余额度');
    expect(remainder.amountCents, 80000);
    expect(view.allocatedByParent(rootId), 100000);
  });
}
