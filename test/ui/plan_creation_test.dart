// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_migration.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flowledger/ui/pages/planning_overview_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<GlobalKey<PlanningOverviewPageState>> pumpOverview(
  WidgetTester tester,
  LedgerSession session,
) async {
  usePhoneHeight(tester);
  final key = GlobalKey<PlanningOverviewPageState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PlanningOverviewPage(key: key, session: session),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

Future<void> openCreate(
  WidgetTester tester,
  GlobalKey<PlanningOverviewPageState> key,
  String choiceKey,
) async {
  key.currentState!.openPlanEditor();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(choiceKey)));
  await tester.pumpAndSettle();
}

Future<void> revealPlanningKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  for (var attempt = 0; attempt < 12; attempt++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      return;
    }
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('新建静态支出预算', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-expensePlan');

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '十二月预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.direction, PlanDirection.outflow);
    expect(envelope.allocatedCents, 100000);
    // 新计划默认今天开始（2026-12-15），结束日默认到本月底。
    expect(envelope.periodStart, DateTime(2026, 12, 15));
    expect(envelope.periodEnd, DateTime(2027, 1, 1));
    expect(session.planSemantics.of(envelope.planId)?.usage, PlanUsage.budget);
  });

  testWidgets('新建支出计划可清空结束日；动态今日可用要先有结束日', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-expensePlan');

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '长期预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-end-clear')));
    await tester.pumpAndSettle();
    expect(find.text('没有结束日时，动态显示今日可用按关闭处理'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const ValueKey('expense-plan-pacing')),
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-pacing')));
    await tester.pumpAndSettle();
    expect(find.text('先设置结束日，才能开启动态显示今日可用'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.nodes.single;
    expect(node.period.start, DateTime(2026, 12, 15));
    expect(node.period.end, isNull);
    expect(session.planSemantics.of(node.id)!.dailyPacingEnabled, isFalse);
  });

  testWidgets('新建动态预算按明细反推总额', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-expensePlan');

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '按事项预算',
    );
    await tester.tap(find.text('动态预算'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('expense-plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-title')),
      '房租',
    );
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-amount')),
      '300',
    );
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('expense-plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-title')),
      '吃饭',
    );
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-amount')),
      '200',
    );
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.allocatedCents, 50000);
    expect(session.planBudgetView.childrenOf(envelope.planId), hasLength(2));
    expect(
      session.planBudgetView
          .childrenOf(envelope.planId)
          .map((node) => node.title)
          .toSet(),
      {'房租', '吃饭'},
    );
  });

  testWidgets('新建周期事件并物化未来期次', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-recurringEvent');

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-title')),
      '工资',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '20000',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await tester.pumpAndSettle();

    final rule = session.planRecurrences.current.values.single;
    expect(rule.title, '工资');
    expect(rule.direction, PlanBudgetDirection.inflow);
    expect(rule.defaults.usage, PlanUsage.detail);
    expect(session.planRecurrences.occurrencesOf(rule.id), isNotEmpty);
  });

  testWidgets('攒钱计划支持无目标金额', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-savingPlan');

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '每月存一点',
    );
    await tester.tap(find.text('无目标'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-periodic')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-periodic')),
      '500',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('plan-editor-save')));
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final rule = session.planRecurrences.current.values.single;
    expect(rule.title, '每月存一点');
    expect(rule.amountCents, 50000);
    expect(rule.defaults.savingPlan, isTrue);
    expect(rule.unit, PlanRecurrenceUnit.month);
  });

  testWidgets('支出预算可以修订和删除', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-expensePlan');
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '可编辑预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    await openDetails(tester);
    await tapInDetails(
      tester,
      find.byKey(
        ValueKey(
          'budget-row:${envelope.planId}:'
          '${envelope.periodStart.microsecondsSinceEpoch}',
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1500',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();
    expect(session.budgetNow.envelopes.single.allocatedCents, 150000);

    final updated = session.budgetNow.envelopes.single;
    await openDetails(tester);
    await tapInDetails(
      tester,
      find.byKey(
        ValueKey(
          'budget-row:${updated.planId}:'
          '${updated.periodStart.microsecondsSinceEpoch}',
        ),
      ),
    );
    // 页面底部还有子计划卡片，删除按钮要先滚到可见。
    final deleteButton = find.byKey(const ValueKey('expense-plan-delete'));
    for (var i = 0; i < 12 && deleteButton.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-plan-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(session.budgetNow.envelopes, isEmpty);
  });

  testWidgets('周期事件可以修订和删除', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpOverview(tester, session);
    await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2027, 1, 15),
    );
    await pumpOverview(tester, session);
    await openDetails(tester);

    final first = session.planRecurrences.current.values.single;
    expect(find.text('下期 01.15 · 时间外'), findsOneWidget);
    await tapInDetails(
      tester,
      find.byKey(ValueKey('planning-entry:rule:${first.id}')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '3500',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await tester.pumpAndSettle();

    final active = session.planRecurrences.current.values
        .where(
          (rule) => !session.planRecurrences.stoppedOn.containsKey(rule.id),
        )
        .single;
    expect(active.amountCents, 350000);

    await openDetails(tester);
    await tapInDetails(
      tester,
      find.byKey(ValueKey('planning-entry:rule:${active.id}')),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('recurring-event-delete')),
    );
    await tester.pumpAndSettle();
    // 这里只验证时间外计划能进入同一条编辑链路；删除结果由统一状态断言。
    await deleteRecurringActivity(session: session, ruleId: active.id);
    await tester.pumpAndSettle();
    expect(
      session.planRecurrences.current.values.where(
        (rule) => !session.planRecurrences.stoppedOn.containsKey(rule.id),
      ),
      isEmpty,
    );
  });

  testWidgets('无法转换的旧计划由按钮手动丢弃', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '浮动时间',
      amountCents: 5000,
      expectedAt: DateTime(2026, 12, 16),
      windowDays: 2,
    );
    await PlanMigrationUseCase(session: session).migrate();
    await pumpOverview(tester, session);

    expect(find.text('有 1 条旧计划无法自动转换'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-migration-discard')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('plan-migration-discard-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('有 1 条旧计划无法自动转换'), findsNothing);
    expect(session.planMigration.pending, isEmpty);
    // 旧计划丢弃后不再出现在明细列表里；它的流水不再进关键节点由数量断言覆盖。
  });

  test('伴生攒钱计划保留 servesBudgetId', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final budgetId = await createExpenseBudgetTree(
      session: session,
      title: '年度保险',
      period: PlanBudgetPeriod(
        start: DateTime(2027, 1, 1),
        end: DateTime(2027, 12, 31),
      ),
      totalCents: 600000,
      ownCents: 600000,
      items: const [],
    );
    await createCompanionSavingPlan(
      session: session,
      budgetId: budgetId,
      title: '年度保险·攒钱',
      amountCents: 600000,
      start: DateTime(2026, 12, 15),
      end: DateTime(2026, 12, 31),
    );
    final companion = session.planSemantics.all
        .where((policy) => policy.servesBudgetId == budgetId)
        .single;
    expect(companion.usage, PlanUsage.goal);
    expect(companion.goalTargetCents, 600000);

    await reviseUnifiedGoalFromEditor(
      session: session,
      nodeId: companion.nodeId,
      spec: PlanSpec(
        title: '年度保险·攒钱改名',
        startAt: DateTime(2026, 12, 15),
        endAt: DateTime(2026, 12, 31),
        targetCents: 600000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    expect(
      session.planSemantics.of(companion.nodeId)?.servesBudgetId,
      budgetId,
    );

    await deleteExpenseBudgetTree(session: session, nodeId: budgetId);
    final lifecycle = session.planBudgetLifecycleOn(DateTime(2026, 12, 15));
    expect(lifecycle.isActive(session.planBudgetView, budgetId), isFalse);
    expect(
      lifecycle.isActive(session.planBudgetView, companion.nodeId),
      isFalse,
    );
  });

  testWidgets('静态预算编辑时可以追加明细并从自己负责额度让出', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-expensePlan');
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '静态预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final envelope = session.budgetNow.envelopes.single;
    await openDetails(tester);
    await tapInDetails(
      tester,
      find.byKey(
        ValueKey(
          'budget-row:${envelope.planId}:'
          '${envelope.periodStart.microsecondsSinceEpoch}',
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-add-item')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-title')),
      '房租',
    );
    await tester.enterText(
      find.byKey(const ValueKey('budget-item-amount')),
      '300',
    );
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();

    final root = session.planBudgetView.byId(envelope.planId)!;
    expect(root.amountCents, 100000);
    expect(session.planBudgetView.ownAmountAt(root.id), 70000);
    expect(session.planBudgetView.allocatedByParent(root.id), 30000);
    expect(find.text('房租'), findsOneWidget);
  });

  testWidgets('支出目标在同一个编辑器里创建', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-expensePlan');

    expect(find.text('预算额度'), findsOneWidget);
    expect(find.text('支出目标'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '换手机',
    );
    await tester.tap(find.text('支出目标'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-target')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    final summary = session.planView.summaries.single;
    expect(summary.plan.spec.title, '换手机');
    expect(summary.plan.spec.targetCents, 500000);
    final node = session.planBudgetView.byId(summary.plan.id)!;
    expect(node.direction, PlanBudgetDirection.outflow);
    expect(session.planSemantics.of(node.id)!.usage, PlanUsage.goal);
  });

  testWidgets('支出目标修订走同一个支出计划编辑器', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '换手机',
        startAt: DateTime(2026, 12, 15),
        endAt: DateTime(2027, 6, 15),
        targetCents: 500000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    await pumpOverview(tester, session);
    await openDetails(tester);
    final card = find.byKey(ValueKey('plan-card:$rootId'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.longPress(card);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-action-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expense-plan-target')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-target')),
      '6000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    expect(session.planSemantics.of(rootId)!.goalTargetCents, 600000);
    expect(session.planBudgetView.byId(rootId)!.amountCents, 600000);
  });

  testWidgets('攒钱计划编辑器不再提供支出计划分段', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-savingPlan');

    expect(find.byKey(const ValueKey('plan-editor-page')), findsOneWidget);
    expect(find.text('支出计划'), findsNothing);
  });

  testWidgets('攒钱计划长按编辑仍走攒钱编辑器', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final key = await pumpOverview(tester, session);
    await openCreate(tester, key, 'plan-create-savingPlan');

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '旅行基金',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('plan-editor-target')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-target')),
      '3000',
    );
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final planId = session.planView.summaries.single.plan.id;
    await openDetails(tester);
    await tester.ensureVisible(find.byKey(ValueKey('plan-card:$planId')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(ValueKey('plan-card:$planId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-action-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-editor-page')), findsOneWidget);
  });
}

/// 打开规划页底部的「全部计划明细」浮层。
Future<void> openDetails(WidgetTester tester) async {
  final entry = find.byKey(const ValueKey('planning-details-entry'));
  await revealPlanningKey(tester, const ValueKey('planning-details-entry'));
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

/// 在明细浮层里点到某个计划卡 / 预算行 / 周期条目。
Future<void> tapInDetails(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}
