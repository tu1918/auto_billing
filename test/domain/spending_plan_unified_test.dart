import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

DateTime get _dec1 => DateTime(2026, 12, 1);

DateTime get _jan1 => DateTime(2027, 1, 1);

Future<void> _seedPool(LedgerSession session, int cents) async {
  await ClaimAccountUseCase(session: session)(
    name: '零钱',
    type: AccountType.cash,
    openingBalanceCents: cents,
  );
}

void main() {
  test('统一预算根节点进入可支配曲线：整笔作为硬占位', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 500000);

    await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '十二月预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    final view = session.spendingPlan(rangeStart: _dec1, rangeEnd: _jan1);

    expect(view.poolCents, 500000);
    expect(view.maxSpendableCents, 200000);
    expect(view.hardOutflowCents, 300000);
    expect(view.budgetCents, 300000);
    expect(view.nodes, isEmpty);
  });

  test('统一明细节点作为计划支出进入可支配曲线', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 500000);

    final budget = PlanBudgetUseCase(session: session);
    final detail = await budget.create(
      CreatePlanBudget(
        title: '机票',
        direction: PlanBudgetDirection.outflow,
        amountCents: 60000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 8),
          end: DateTime(2026, 12, 8),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: detail.id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.detail,
      ),
    );

    final view = session.spendingPlan(rangeStart: _dec1, rangeEnd: _jan1);

    expect(view.maxSpendableCents, 440000);
    expect(view.hardOutflowCents, 60000);
    expect(view.nodes.single.day, DateTime(2026, 12, 8));
    expect(view.nodes.single.deltaCents, -60000);
  });

  test('统一攒钱目标语义进入可支配曲线：每月留存按月扣减', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 1000000);

    final budget = PlanBudgetUseCase(session: session);
    final goal = await budget.create(
      CreatePlanBudget(
        title: '旅行金',
        direction: PlanBudgetDirection.inflow,
        amountCents: 30000,
        period: PlanBudgetPeriod(start: DateTime(2026, 12, 1)),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: goal.id,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.goal,
        periodicSaveCents: 10000,
        goalTargetCents: 30000,
      ),
    );

    final view = session.spendingPlan(rangeStart: _dec1, rangeEnd: _jan1);

    expect(view.maxSpendableCents, 970000);
    expect(view.savingCents, 30000);
    expect(view.allocationCents, 30000);
  });

  test('统一周期预算规则：未物化期次也进曲线，物化后不重复扣', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 1000000);
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '每月预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        maxOccurrences: 3,
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.budget),
      ),
    );

    final before = session.spendingPlan(rangeStart: _dec1, rangeEnd: _jan1);
    expect(before.maxSpendableCents, 700000);
    expect(before.budgetCents, 300000);

    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 1, 15),
      ),
    );
    final after = session.spendingPlan(rangeStart: _dec1, rangeEnd: _jan1);
    expect(after.maxSpendableCents, 700000);
    expect(after.budgetCents, 300000);
  });
}
