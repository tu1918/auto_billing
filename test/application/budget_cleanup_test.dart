import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/budget_cleanup.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/adapters/budget_entry_plan_adapter.dart';
import 'package:flowledger/ui/widgets/budget_entry_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('启动清理会停用全部遗留预算，重复执行不再写入', () async {
    final (session, _) = await planningSession();
    final budget = BudgetUseCase(session: session);
    await budget.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 1000000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await budget.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 1099000,
      anchorDate: DateTime(2026, 11, 1),
    );
    expect(session.budgetNow.envelopes, hasLength(2));

    final cleanup = BudgetCleanupUseCase(session: session);
    expect(await cleanup.closeLegacyBudgets(), 2);
    expect(session.budgetNow.envelopes, isEmpty);

    expect(await cleanup.closeLegacyBudgets(), 0);
    expect(session.budgetNow.envelopes, isEmpty);
  });

  test('当期已出现过、但停用日落在周期中间时仍要清掉这一期', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final budget = BudgetUseCase(session: session);
    await budget.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 1000000,
      anchorDate: DateTime(2026, 12, 1),
    );
    await budget.close('id-0', effectiveFrom: session.now);
    final range = [DateTime(2026, 12, 14), DateTime(2026, 12, 21)];
    expect(session.budgetForRange(range[0], range[1]).envelopes, hasLength(1));

    final cleanup = BudgetCleanupUseCase(session: session);
    expect(await cleanup.closeLegacyBudgets(), 1);
    expect(session.budgetForRange(range[0], range[1]).envelopes, isEmpty);
    expect(await cleanup.closeLegacyBudgets(), 0);
  });

  test('启动清理会封存统一预算节点和周期规则，但保留计划与目标', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await createUnifiedBudgetFromEntry(
      session: session,
      input: const BudgetEntryInput(
        direction: PlanDirection.outflow,
        period: BudgetPeriodUnit.month,
        scope: BudgetScope.total,
        allocatedCents: 1000000,
      ),
    );
    await createUnifiedBudgetFromEntry(
      session: session,
      input: const BudgetEntryInput(
        direction: PlanDirection.outflow,
        period: BudgetPeriodUnit.month,
        scope: BudgetScope.total,
        allocatedCents: 1099000,
      ),
    );
    final goalId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '换电脑',
        targetCents: 800000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    expect(session.budgetNow.envelopes, hasLength(2));

    final cleanup = BudgetCleanupUseCase(session: session);
    expect(await cleanup.closeRoutineBudgets(), greaterThan(0));
    expect(session.budgetNow.envelopes, isEmpty);
    expect(
      session.budgetForRange(DateTime(2026, 12, 15), DateTime(2026, 12, 22))
          .envelopes,
      isEmpty,
    );
    expect(
      session.planView.summaries.where((item) => item.plan.id == goalId),
      hasLength(1),
    );
    expect(session.planRecurrences.stoppedOn, hasLength(2));

    // 没有语义记录的旧预算节点（预算工作区直接创建的）也要一并封存。
    final legacyNodeId = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '旧预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    ).then((ref) => ref.id);
    expect(session.budgetNow.envelopes, hasLength(1));
    expect(await cleanup.closeRoutineBudgets(), 1);
    expect(session.budgetNow.envelopes, isEmpty);
    expect(session.planBudgetView.byId(legacyNodeId), isNotNull);
    expect(await cleanup.closeRoutineBudgets(), 0);
  });
}
