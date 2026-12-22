import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_editor_plan_adapter.dart';
import 'package:flowledger/ui/adapters/recurring_event_plan_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('删除生效中的周期规则：停止并关闭未来期次，同时从规则列表隐藏', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final ruleId = await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
    );
    final futureOccurrences = session.planRecurrences
        .occurrencesOf(ruleId)
        .where((item) => !item.period.start.isBefore(DateTime(2027, 1, 1)))
        .toList();
    expect(futureOccurrences, isNotEmpty);

    await deleteRecurringActivity(session: session, ruleId: ruleId);

    final view = session.planRecurrences;
    expect(view.stoppedOn.containsKey(ruleId), isTrue);
    expect(view.deletedIds.contains(ruleId), isTrue);
    expect(view.byId(ruleId), isNull);
    expect(view.visibleRules, isEmpty);
    expect(view.activeRules, isEmpty);
    // 未来未结算期次已关闭。
    final lifecycle = session.planBudgetLifecycleOn(session.now);
    expect(
      futureOccurrences.every(
        (occurrence) =>
            !lifecycle.isActive(session.planBudgetView, occurrence.nodeId),
      ),
      isTrue,
    );
  });

  test('已停止的周期规则也能删除，删除后不再出现在可见规则里', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final ruleId = await createRecurringActivity(
      session: session,
      title: '订阅',
      direction: PlanBudgetDirection.outflow,
      amountCents: 5000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
    );
    await stopRecurringActivity(session: session, ruleId: ruleId);
    expect(session.planRecurrences.stoppedOn.containsKey(ruleId), isTrue);
    expect(session.planRecurrences.visibleRules.map((rule) => rule.id), [
      ruleId,
    ]);

    await deleteRecurringActivity(session: session, ruleId: ruleId);

    expect(session.planRecurrences.deletedIds.contains(ruleId), isTrue);
    expect(session.planRecurrences.visibleRules, isEmpty);
    expect(visibleActivityRules(session), isEmpty);
  });

  test('编辑周期规则后旧规则被隐藏，不再留下「已停止」残影', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final oldRuleId = await createRecurringActivity(
      session: session,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 1000000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
    );

    final newRuleId = await replaceRecurringActivity(
      session: session,
      oldRuleId: oldRuleId,
      title: '工资',
      direction: PlanBudgetDirection.inflow,
      amountCents: 1200000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2027, 1, 1),
    );

    expect(session.planRecurrences.stoppedOn.containsKey(oldRuleId), isTrue);
    expect(session.planRecurrences.deletedIds.contains(oldRuleId), isTrue);
    expect(session.planRecurrences.visibleRules.map((rule) => rule.id), [
      newRuleId,
    ]);
    expect(session.planRecurrences.byId(oldRuleId), isNull);
  });

  test('计划节点删除按子树从计划树移除，重新启用恢复封存状态', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月预算',
      period: PlanBudgetPeriod(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      totalCents: 100000,
      ownCents: 60000,
      items: [
        ExpenseBudgetItemInput(
          title: '房租',
          amountCents: 40000,
          date: DateTime(2026, 12, 5),
        ),
      ],
    );
    final childId = session.planBudgetView.childrenOf(rootId).single.id;

    // 封存：节点保留但不再形成计划。
    await PlanBudgetUseCase(session: session)
        .sealTree(SealPlanBudget(nodeId: rootId, effectiveOn: session.now));
    expect(
      session.planBudgetLifecycleOn(session.now).closedNodeIds,
      containsAll([rootId, childId]),
    );
    expect(session.planBudgetView.byId(rootId), isNotNull);

    // 重新启用：子树恢复生效。
    await PlanBudgetUseCase(session: session)
        .reopenTree(ReopenPlanBudget(nodeId: rootId, effectiveOn: session.now));
    final lifecycle = session.planBudgetLifecycleOn(session.now);
    expect(lifecycle.isActive(session.planBudgetView, rootId), isTrue);
    expect(lifecycle.isActive(session.planBudgetView, childId), isTrue);

    // 删除：连同子树一起从计划树移除。
    await deleteExpenseBudgetTree(session: session, nodeId: rootId);
    expect(session.planBudgetView.byId(rootId), isNull);
    expect(session.planBudgetView.byId(childId), isNull);
    expect(session.budgetNow.envelopes, isEmpty);
  });

  test('删除计划节点后语义与明细一并失效，不影响其他节点', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final budget = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '保留预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final temp = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '临时预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 20000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanBudgetUseCase(session: session)
        .deleteTree(SealPlanBudget(nodeId: temp.id, effectiveOn: session.now));
    expect(session.planBudgetView.byId(temp.id), isNull);
    expect(session.planBudgetView.byId(budget.id), isNotNull);
    expect(
      session.budgetNow.envelopes.map((item) => item.planId),
      contains(budget.id),
    );
  });

  test('已停止规则的物化不会因为规则被隐藏而抛错', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final ruleId = await createRecurringActivity(
      session: session,
      title: '房租',
      direction: PlanBudgetDirection.outflow,
      amountCents: 300000,
      unit: PlanRecurrenceUnit.month,
      interval: 1,
      firstDate: DateTime(2026, 12, 1),
    );
    await deleteRecurringActivity(session: session, ruleId: ruleId);
    await expectLater(
      PlanRecurrenceUseCase(session: session)
          .materializeAllThrough(DateTime(2027, 6, 1)),
      completes,
    );
  });

  test('计划树删除只隐藏被删子树，其他节点语义仍可读', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final rootId = await createUnifiedGoalFromEditor(
      session: session,
      spec: PlanSpec(
        title: '旅行',
        startAt: null,
        endAt: null,
        targetCents: 300000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    expect(session.planSemantics.of(rootId)?.usage, PlanUsage.goal);
    await deleteExpenseBudgetTree(session: session, nodeId: rootId);
    expect(session.planBudgetView.byId(rootId), isNull);
  });
}
