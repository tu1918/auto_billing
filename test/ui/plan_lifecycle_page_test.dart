// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/pages/expense_plan_editor_page.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> _pumpRules(
  WidgetTester tester,
  LedgerSession session,
  PlanRuleCategory category,
) async {
  usePhoneHeight(tester);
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
  testWidgets('已停止的周期规则仍可点开编辑，保存后重新生效', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final ruleId = await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2027, 1, 15),
    );
    await stopRecurringActivity(session: session, ruleId: ruleId);
    await _pumpRules(tester, session, PlanRuleCategory.allocation);

    expect(find.textContaining('已停止'), findsOneWidget);
    // 已停止的规则行仍可点开编辑。
    await tester.tap(find.byKey(ValueKey('rule-$ruleId')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('recurring-event-stopped-hint')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '3500',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await tester.pumpAndSettle();

    final active = session.planRecurrences.activeRules.single;
    expect(active.amountCents, 350000);
    // 旧规则连同停止状态一起隐藏，不再留下「已停止」残影。
    expect(session.planRecurrences.deletedIds.contains(ruleId), isTrue);
    expect(find.textContaining('已停止'), findsNothing);
    expect(find.text('房租'), findsOneWidget);
  });

  testWidgets('已停止的周期规则可以从更多操作删除', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final ruleId = await createRecurringActivity(
      session: session,
      title: '会员订阅',
      direction: PlanBudgetDirection.outflow,
      amountCents: 2500,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2027, 1, 15),
    );
    await stopRecurringActivity(session: session, ruleId: ruleId);
    await _pumpRules(tester, session, PlanRuleCategory.allocation);

    await tester.tap(find.byKey(ValueKey('rule-menu-$ruleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(session.planRecurrences.deletedIds.contains(ruleId), isTrue);
    expect(session.planRecurrences.visibleRules, isEmpty);
    expect(find.text('会员订阅'), findsNothing);
  });

  testWidgets('计划节点封存后标记已封存，可重新启用与删除', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '生活费预算',
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );
    await PlanBudgetUseCase(session: session)
        .sealTree(SealPlanBudget(nodeId: rootId, effectiveOn: session.now));
    await _pumpRules(tester, session, PlanRuleCategory.allocation);

    expect(find.textContaining('已封存'), findsOneWidget);

    // 重新启用：已封存标记消失，节点恢复生效。
    await tester.tap(find.byKey(ValueKey('rule-node-menu-$rootId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新启用'));
    await tester.pumpAndSettle();
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds.contains(rootId),
      isFalse,
    );
    expect(find.textContaining('已封存'), findsNothing);

    // 删除：连同子项一起从列表消失。
    await tester.tap(find.byKey(ValueKey('rule-node-menu-$rootId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(session.planBudgetView.byId(rootId), isNull);
    expect(find.text('生活费预算'), findsNothing);
  });

  testWidgets('支出预算编辑页：保存与更多操作是并排的独立药丸，新增明细/子计划在菜单里', (tester) async {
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
    usePhoneHeight(tester);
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

    // 保存与更多操作分别是一颗独立的药丸（两个分组），共用一个融合层。
    expect(find.byKey(const ValueKey('expense-plan-save')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-tool-trigger')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('expense-plan-toolbar-group-0-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('expense-plan-toolbar-group-1-1')),
      findsOneWidget,
    );

    // 明细卡与子计划卡里的内联新建按钮已收起。
    expect(find.byKey(const ValueKey('expense-plan-add-item')), findsNothing);
    expect(
      find.byKey(const ValueKey('expense-plan-add-sub-plan')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expense-plan-add-item')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('expense-plan-add-sub-plan')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('expense-plan-delete')), findsOneWidget);
  });
}
