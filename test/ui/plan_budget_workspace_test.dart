import 'package:flowledger/ui/pages/plan_budget_workspace_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  testWidgets('工作台从统一命令创建分配容器和子计划并显示余额', (tester) async {
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(home: PlanBudgetWorkspacePage(session: session)),
    );

    await tester.tap(find.byKey(const ValueKey('plan-budget-add-root')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '生活费');
    await tester.enterText(find.byType(TextField).at(1), '1000');
    await tester.tap(find.text('总额中的全部由自己直接负责'));
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(session.planBudgetView.nodes, hasLength(1));
    expect(session.planBudgetView.nodes.single.title, '生活费');
    expect(
      session.planBudgetView.availableAt(
        session.planBudgetView.nodes.single.id,
      ),
      100000,
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增子计划'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '吃饭');
    await tester.enterText(find.byType(TextField).at(1), '600');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(session.planBudgetView.nodes, hasLength(2));
    expect(find.textContaining('吃饭'), findsOneWidget);
    final parent = session.planBudgetView.nodes.firstWhere(
      (node) => node.title == '生活费',
    );
    expect(session.planBudgetView.availableAt(parent.id), 40000);
  });
}
