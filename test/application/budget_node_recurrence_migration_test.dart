import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_migration.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';

import '../support/planning_test_support.dart';

void main() {
  test('旧的一次性预算节点迁成周期预算规则，原节点成为首期', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '12 月支出预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        usage: PlanUsage.budget,
        categoryId: null,
      ),
    );

    final summary = await PlanMigrationUseCase(session: session).migrate();

    expect(summary.migratedBudgetNodes, 1);
    final rule = session.planRecurrences.current.values.single;
    expect(rule.defaults.usage, PlanUsage.budget);
    expect(rule.unit, PlanRecurrenceUnit.month);
    expect(rule.anchorDate, DateTime(2026, 12, 1));
    expect(rule.amountCents, 100000);
    expect(session.planRecurrences.occurrencesOf(rule.id).single.nodeId, ref.id);

    // 重复执行不重复建规则。
    final again = await PlanMigrationUseCase(session: session).migrate();
    expect(again.migratedBudgetNodes, 0);
    expect(session.planRecurrences.current, hasLength(1));
  });

  test('旧预算迁移后跨月仍能接着物化当期预算', () async {
    final (session, clock) = await planningSession(now: DateTime(2026, 12, 15));
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '12 月支出预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: ref.id, usage: PlanUsage.budget),
    );
    await PlanMigrationUseCase(session: session).migrate();

    clock.value = DateTime(2027, 1, 2, 12);
    final ruleId = session.planRecurrences.current.keys.single;
    await PlanRecurrenceUseCase(session: session).materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 1, 2),
      ),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2027, 1, 1));
    expect(envelope.planId, isNot(ref.id));
    expect(envelope.allocatedCents, 100000);
  });
}
