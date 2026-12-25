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
    // 点规则行先看详情；编辑收在详情页的「更多操作 → 编辑」里。
    await tester.tap(find.byKey(ValueKey('rule-$ruleId')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-page')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('recurring-rule-detail-edit')));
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

    await tester.tap(find.byKey(ValueKey('rule-$ruleId')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-page')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('recurring-rule-detail-delete')));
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

    // 重新启用：进节点详情，在右上「更多操作」里重新启用。
    await tester.tap(find.byKey(ValueKey('rule-node-$rootId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-node-detail-page')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-reopen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds.contains(rootId),
      isFalse,
    );
    expect(find.textContaining('已封存'), findsNothing);

    // 删除：同样在节点详情的「更多操作」里。
    await tester.tap(find.byKey(ValueKey('rule-node-$rootId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-node-delete')));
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

  testWidgets('周期计划详情：模板卡带状态灯，期次按未完成 / 进行中 / 未开始分段，未开始默认只铺一期', (
    tester,
  ) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final ruleId = await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 11, 15),
      endingOn: DateTime(2027, 3, 15),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(5));
    // 周期规则生成的期次起止日期相同，就是发生的那一天。
    for (final occurrence in occurrences) {
      expect(occurrence.period.end, occurrence.period.start);
    }
    expect(
      session.planBudgetView.byId(occurrences.first.nodeId)!.period.end,
      DateTime(2026, 11, 15),
    );
    await _pumpRules(tester, session, PlanRuleCategory.allocation);
    await tester.tap(find.byKey(ValueKey('rule-$ruleId')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('recurring-rule-detail-page')),
      findsOneWidget,
    );
    // 模板卡：频率、结束时间与状态灯。
    expect(find.text('每月 15 日'), findsOneWidget);
    expect(find.text('结束时间：2027.03.15'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-status-light')),
      findsOneWidget,
    );
    expect(find.text('进行中'), findsWidgets);

    // 未完成：11.15 那一期，逾期 30 天。
    expect(find.text('未完成'), findsOneWidget);
    expect(find.text('2026.11.15'), findsOneWidget);
    expect(find.textContaining('逾期 30 天'), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    // 进行中：当天 12.15 那一期，有它才显示卡片。
    await tester.scrollUntilVisible(
      find.text('2026.12.15'),
      200,
      scrollable: scrollable,
    );
    expect(find.textContaining('第 2 期 · 今天'), findsOneWidget);
    expect(find.text('无进行中计划'), findsNothing);

    // 未开始：有截止日期才报共 3 个；默认只铺最近一期（2027.01.15）。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('recurring-rule-detail-upcoming-total')),
      200,
      scrollable: scrollable,
    );
    expect(find.text('共 3 个'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('2027.01.15'),
      200,
      scrollable: scrollable,
    );
    expect(find.text('2027.02.15'), findsNothing);

    // 点击加载更多：逐条放出下一期。
    final loadMore = find.byKey(
      const ValueKey('recurring-rule-detail-load-more'),
    );
    await tester.scrollUntilVisible(loadMore, 200, scrollable: scrollable);
    await tester.tap(loadMore);
    await tester.pumpAndSettle();
    expect(find.text('2027.02.15'), findsOneWidget);
    expect(find.text('2027.03.15'), findsNothing);
  });
}
