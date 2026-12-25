// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> pumpRules(
  WidgetTester tester,
  LedgerSession session, {
  PlanRuleCategory category = PlanRuleCategory.allocation,
}) async {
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

Future<void> openCreate(
  WidgetTester tester,
  String choiceKey, {
  String? typeKey,
}) async {
  final key = switch (choiceKey) {
    'plan-create-expensePlan' => 'allocation-add-expense',
    'plan-create-savingPlan' => 'allocation-add-saving',
    'plan-create-recurringEvent' => 'allocation-add-recurring',
    _ => throw ArgumentError(choiceKey),
  };
  await tester.pumpAndSettle();
  final target = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  if (typeKey != null) {
    await tester.tap(find.byKey(ValueKey(typeKey)));
    await tester.pumpAndSettle();
  }
}

/// 新建攒钱计划走两级底部弹层：固定攒 / 随意攒，固定攒再选目标攒 / 无目标。
Future<void> openSavingCreate(
  WidgetTester tester,
  List<String> trayKeys,
) async {
  await tester.pumpAndSettle();
  final target = find.byKey(const ValueKey('allocation-add-saving'));
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  for (final key in trayKeys) {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }
}

/// 编辑器页的页面级动作收在右上角「更多操作」里，先展开菜单再点动作。
Future<void> tapMoreAction(WidgetTester tester, String actionKey) async {
  await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(actionKey)));
  await tester.pumpAndSettle();
}

Future<void> tapNode(WidgetTester tester, String nodeId) async {
  final target = find.byKey(ValueKey('rule-node-$nodeId'));
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// 节点卡片的编辑入口收在详情页右上「更多操作 → 编辑」里。
Future<void> editNode(WidgetTester tester, String nodeId) async {
  final target = find.byKey(ValueKey('rule-node-$nodeId'));
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('plan-node-edit')));
  await tester.pumpAndSettle();
}

/// 点周期规则行先打开详情。
Future<void> openRuleDetail(WidgetTester tester, String ruleId) async {
  final target = find.byKey(ValueKey('rule-$ruleId'));
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// 保存支出预算；没有收入信息或超出收入负债比上限时会先弹出确认，
/// 无收入约束的场景统一确认后继续保存。
Future<void> saveExpensePlan(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
  await tester.pumpAndSettle();
  final confirm = find.byKey(const ValueKey('income-leverage-confirm'));
  if (confirm.evaluate().isNotEmpty) {
    await tester.tap(confirm);
    await tester.pumpAndSettle();
  }
}

Future<void> revealInList(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 12 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('新建静态支出预算', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-budget',
    );

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '十二月预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await saveExpensePlan(tester);

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.direction, PlanDirection.outflow);
    expect(envelope.allocatedCents, 100000);
    // 新计划默认今天开始（2026-12-15），结束日默认到本月底。
    expect(envelope.periodStart, DateTime(2026, 12, 15));
    expect(envelope.periodEnd, DateTime(2027, 1, 1));
    expect(session.planSemantics.of(envelope.planId)?.usage, PlanUsage.budget);
    expect(find.text('十二月预算'), findsOneWidget);
  });

  testWidgets('新建支出计划可清空结束日；动态今日可用要先有结束日', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-budget',
    );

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

    await saveExpensePlan(tester);

    final node = session.planBudgetView.nodes.single;
    expect(node.period.start, DateTime(2026, 12, 15));
    expect(node.period.end, isNull);
    expect(session.planSemantics.of(node.id)!.dailyPacingEnabled, isFalse);
  });

  testWidgets('新建动态预算按明细反推总额', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-budget',
    );

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '按事项预算',
    );
    await tester.tap(find.text('动态预算'));
    await tester.pumpAndSettle();

    await tapMoreAction(tester, 'expense-plan-add-item');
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

    await tapMoreAction(tester, 'expense-plan-add-item');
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

    await saveExpensePlan(tester);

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

  testWidgets('新建周期支出规则并物化未来期次', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(tester, 'plan-create-recurringEvent');

    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-title')),
      '房租',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '2000',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await tester.pumpAndSettle();

    final rule = session.planRecurrences.current.values.single;
    expect(rule.title, '房租');
    expect(rule.direction, PlanBudgetDirection.outflow);
    expect(rule.defaults.usage, PlanUsage.detail);
    expect(session.planRecurrences.occurrencesOf(rule.id), isNotEmpty);
    expect(find.byKey(ValueKey('rule-${rule.id}')), findsOneWidget);
  });

  testWidgets('收入页新建周期收入规则默认收入方向', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session, category: PlanRuleCategory.income);
    final add = find.byKey(const ValueKey('income-add-recurring'));
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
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
    expect(find.byKey(ValueKey('rule-${rule.id}')), findsOneWidget);
  });

  testWidgets('收入页新建一次性收入计划并归入收入规则', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session, category: PlanRuleCategory.income);
    await tester.tap(find.byKey(const ValueKey('income-add-plan')));
    await tester.pumpAndSettle();
    // 一次性收入 / 收入目标先在托盘里选类型。
    await tester.tap(find.byKey(const ValueKey('income-plan-create-oneOff')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('income-plan-title')),
      '年终奖',
    );
    await tester.enterText(
      find.byKey(const ValueKey('income-plan-amount')),
      '5000',
    );
    await tester.tap(find.byKey(const ValueKey('income-plan-save')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.nodes.single;
    expect(node.title, '年终奖');
    expect(node.direction, PlanBudgetDirection.inflow);
    expect(node.amountCents, 500000);
    expect(session.planSemantics.of(node.id)?.usage, PlanUsage.detail);
    expect(find.text('年终奖'), findsOneWidget);
  });

  testWidgets('固定攒无目标只填每月攒钱金额', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openSavingCreate(tester, [
      'saving-plan-create-fixed',
      'saving-plan-create-monthly',
    ]);

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '每月存一点',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-periodic')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-periodic')),
      '500',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('plan-editor-save')));
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.nodes.single;
    expect(node.title, '每月存一点');
    expect(node.amountCents, 0);
    final policy = session.planSemantics.of(node.id)!;
    expect(policy.savingPlan, isTrue);
    expect(policy.goalTargetCents, isNull);
    expect(policy.periodicSaveCents, 50000);
  });

  testWidgets('目标攒按已攒、目标金额和目标日反算每月攒多少钱', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openSavingCreate(tester, [
      'saving-plan-create-fixed',
      'saving-plan-create-goal',
    ]);

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '旅行基金',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-target')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-target')),
      '1800',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-initial-saved')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-initial-saved')),
      '300',
    );
    await tester.pumpAndSettle();

    // 默认时间范围是今天（2026-12-15）到 6 个月后，共 6 期：
    // (1800 - 300) / 6 = 250 元/月。
    expect(
      find.byKey(const ValueKey('plan-editor-monthly-computed')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('plan-editor-monthly-computed')),
          )
          .data,
      contains('每月攒 ¥ 250'),
    );
    // 目标攒不用再手填每月攒多少钱。
    expect(find.byKey(const ValueKey('plan-editor-periodic')), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('plan-editor-save')));
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.nodes.single;
    expect(node.title, '旅行基金');
    expect(node.amountCents, 180000);
    final policy = session.planSemantics.of(node.id)!;
    expect(policy.goalTargetCents, 180000);
    expect(policy.periodicSaveCents, 25000);
    expect(session.planSavingLedger.savedCentsOf(node.id), 30000);
  });

  testWidgets('随意攒想攒多少攒多少，没有目标也没有固定月额', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openSavingCreate(tester, ['saving-plan-create-free']);

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '随手攒',
    );
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.nodes.single;
    expect(node.title, '随手攒');
    expect(node.amountCents, 0);
    final policy = session.planSemantics.of(node.id)!;
    expect(policy.savingPlan, isTrue);
    expect(policy.goalTargetCents, isNull);
    expect(policy.periodicSaveCents, isNull);
  });

  testWidgets('支出预算可以打开编辑器修订和删除', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-budget',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '可编辑预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await saveExpensePlan(tester);

    final envelope = session.budgetNow.envelopes.single;
    await editNode(tester, envelope.planId);
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1500',
    );
    await saveExpensePlan(tester);
    expect(session.budgetNow.envelopes.single.allocatedCents, 150000);
    // 编辑器关掉后回到计划详情，先退回列表再进下一轮。
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    await editNode(tester, envelope.planId);
    await tapMoreAction(tester, 'expense-plan-delete');
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(session.budgetNow.envelopes, isEmpty);
  });

  testWidgets('周期事件可以修订和删除', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2027, 1, 15),
    );
    await pumpRules(tester, session);
    final first = session.planRecurrences.current.values.single;
    await openRuleDetail(tester, first.id);
    expect(
      find.byKey(const ValueKey('recurring-rule-detail-page')),
      findsOneWidget,
    );
    await tapMoreAction(tester, 'recurring-rule-detail-edit');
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

    await openRuleDetail(tester, active.id);
    await tapMoreAction(tester, 'recurring-rule-detail-delete');
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(
      session.planRecurrences.current.values.where(
        (rule) => !session.planRecurrences.stoppedOn.containsKey(rule.id),
      ),
      isEmpty,
    );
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
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-budget',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '静态预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await saveExpensePlan(tester);

    final envelope = session.budgetNow.envelopes.single;
    await editNode(tester, envelope.planId);
    await tapMoreAction(tester, 'expense-plan-add-item');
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

  testWidgets('支出目标从托盘进入独立创建页，只填目标字段', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-goal',
    );

    // 目标创建页不再混入预算额度分段与预算总额字段。
    expect(find.text('新建支出目标'), findsOneWidget);
    expect(find.byKey(const ValueKey('expense-plan-kind')), findsNothing);
    expect(find.byKey(const ValueKey('expense-plan-amount')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '换手机',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-target')),
      '5000',
    );
    await saveExpensePlan(tester);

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
    await pumpRules(tester, session);
    await editNode(tester, rootId);
    expect(find.byKey(const ValueKey('expense-plan-target')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-target')),
      '6000',
    );
    await saveExpensePlan(tester);

    expect(session.planSemantics.of(rootId)!.goalTargetCents, 600000);
    expect(session.planBudgetView.byId(rootId)!.amountCents, 600000);
  });

  testWidgets('攒钱计划编辑器不再提供支出计划分段', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openSavingCreate(tester, [
      'saving-plan-create-fixed',
      'saving-plan-create-goal',
    ]);

    expect(find.byKey(const ValueKey('plan-editor-page')), findsOneWidget);
    expect(find.text('支出计划'), findsNothing);
  });

  testWidgets('点击攒钱节点先看详情，编辑收在更多操作里', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openSavingCreate(tester, [
      'saving-plan-create-fixed',
      'saving-plan-create-goal',
    ]);

    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '旅行基金',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-target')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-target')),
      '3000',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('plan-editor-save')));
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final planId = session.planView.summaries.single.plan.id;
    await tapNode(tester, planId);
    // 点卡片先看详情，不直接进编辑器。
    expect(find.byKey(const ValueKey('plan-node-detail-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-editor-page')), findsNothing);
    // 编辑收在「更多操作 → 编辑」里。
    await tapMoreAction(tester, 'plan-node-edit');
    expect(find.byKey(const ValueKey('plan-editor-page')), findsOneWidget);
  });

  testWidgets('新建支出预算超出收入负债比上限时先确认，确认后仍可保存', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session);
    await openCreate(
      tester,
      'plan-create-expensePlan',
      typeKey: 'expense-plan-create-budget',
    );

    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-title')),
      '超前消费预算',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-plan-amount')),
      '1000',
    );
    await tester.tap(find.byKey(const ValueKey('expense-plan-save')));
    await tester.pumpAndSettle();

    // 没有收入计划与实际收入，任何缺口都算超出上限，先弹出确认。
    expect(find.text('超出收入负债比上限'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('income-leverage-rebalance')),
      findsOneWidget,
    );
    expect(session.budgetNow.envelopes, isEmpty);

    await tester.tap(find.byKey(const ValueKey('income-leverage-confirm')));
    await tester.pumpAndSettle();

    expect(session.budgetNow.envelopes, hasLength(1));
    expect(session.budgetNow.envelopes.single.allocatedCents, 100000);
    expect(find.text('超前消费预算'), findsOneWidget);
  });

  testWidgets('收入周期规则可以填写基准金额并物化到期次', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    await pumpRules(tester, session, category: PlanRuleCategory.income);
    final add = find.byKey(const ValueKey('income-add-recurring'));
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-title')),
      '自由职业',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-amount')),
      '20000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recurring-event-baseline')),
      '12000',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-event-save')));
    await tester.pumpAndSettle();

    final rule = session.planRecurrences.current.values.single;
    expect(rule.defaults.baselineCents, 1200000);
    final nodeId = session.planRecurrences.occurrencesOf(rule.id).first.nodeId;
    expect(session.planSemantics.of(nodeId)?.baselineCents, 1200000);
    expect(session.planBudgetView.byId(nodeId)?.amountCents, 2000000);
  });

  testWidgets('攒钱计划里攒一笔：从支出计划预算里调一部分进来', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final budgetId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '吃饭',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    final goalId = await createUnifiedSavingPlan(
      session: session,
      title: '随手攒',
      mode: SavingPlanCreateMode.free,
      startAt: DateTime(2026, 12, 15),
    );
    await pumpRules(tester, session);
    await tapNode(tester, goalId);

    final deposit = find.byKey(const ValueKey('plan-save-one'));
    await tester.scrollUntilVisible(
      deposit,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(deposit);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('saving-deposit-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('吃饭').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('saving-deposit-amount')),
      '200',
    );
    await tester.tap(find.byKey(const ValueKey('saving-deposit-save')));
    await tester.pumpAndSettle();

    expect(session.planSavingLedger.savedCentsOf(goalId), 20000);
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 80000);
    final record = session.planSavingLedger.recordsOf(goalId).single;
    expect(record.source.refId, budgetId);
    final transfer = session.view.txnsOf().firstWhere(
      (txn) => txn.flow == FlowKind.transfer,
    );
    expect(transfer.amountCents, 20000);
    expect(transfer.affectsBalance, isFalse);
    expect(record.ledgerTxnId, transfer.id);

    // 攒钱计划详情里看关联流水：调拨流水与支出计划详情用同款流水行。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-node-linked-transactions')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('关联流水'), findsOneWidget);
    expect(find.textContaining('随手攒'), findsWidgets);
    expect(find.textContaining('¥ 200.00'), findsWidgets);
  });

  testWidgets('固定攒选一个来源计划并自动攒：直接占用该计划预算', (tester) async {
    final (session, clock) = await planningSession(now: DateTime(2026, 12, 15));
    final budgetId = (await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '生活费',
        direction: PlanBudgetDirection.outflow,
        amountCents: 500000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2027, 6, 30),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    )).id;
    await pumpRules(tester, session);
    await openSavingCreate(tester, [
      'saving-plan-create-fixed',
      'saving-plan-create-monthly',
    ]);
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-title')),
      '每月攒一点',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-periodic')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('plan-editor-periodic')),
      '300',
    );
    await tester.pumpAndSettle();
    // 打开「每月自动攒」。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-auto-save')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(
      find.byKey(const ValueKey('plan-editor-auto-save-switch')),
    );
    await tester.pumpAndSettle();
    // 来源选「一个计划」，默认选中唯一的支出预算。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-source-mode')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('一个计划'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plan-editor-source-single')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('plan-editor-source-single')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('生活费').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('plan-editor-save')));
    await tester.tap(find.byKey(const ValueKey('plan-editor-save')));
    await tester.pumpAndSettle();

    final node = session.planBudgetView.nodes
        .where((item) => item.direction == PlanBudgetDirection.inflow)
        .single;
    final policy = session.planSemantics.of(node.id)!;
    expect(policy.savingAuto, isTrue);
    expect(policy.savingSourceBudgets, {budgetId: 30000});
    // 本月自动攒一笔，从生活费预算里直接占用 300 元。
    expect(session.planSavingLedger.savedCentsOf(node.id), 30000);
    expect(session.planBudgetView.byId(budgetId)!.amountCents, 470000);
    expect(clock.value, isNotNull);
  });
}
