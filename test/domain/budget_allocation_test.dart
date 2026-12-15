import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/funding_allocation.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('明确的预算额度安排才会降低本期可消费额度', () async {
    final (session, _) = await planningSession();
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11),
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 50000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await FundingAllocationUseCase(session: session).allocate(
      demandId: planId,
      source: SpendingAllowanceSource(budgetId),
      amountCents: 30000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2026, 12),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.allocatedCents, 100000);
    expect(envelope.planAllocatedCents, 30000);
    expect(envelope.spendableCents, 70000);
    expect(envelope.spendableAvailableCents, 70000);
  });

  test('安排超过预算时保留超排缺口而不把基础额度改小', () async {
    final (session, _) = await planningSession();
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11),
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 120000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await FundingAllocationUseCase(session: session).allocate(
      demandId: planId,
      source: SpendingAllowanceSource(budgetId),
      amountCents: 120000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2026, 12),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.allocatedCents, 100000);
    expect(envelope.availableBeforePlansCents, 100000);
    expect(envelope.overAllocatedCents, 20000);
    expect(envelope.spendableCents, 0);
  });

  test('收回本期预算安排后释放消费额度', () async {
    final (session, _) = await planningSession();
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11),
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 50000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    final allocations = FundingAllocationUseCase(session: session);
    final id = await allocations.allocate(
      demandId: planId,
      source: SpendingAllowanceSource(budgetId),
      amountCents: 30000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2026, 12),
    );
    await allocations.revoke(id, effectiveFrom: DateTime(2026, 11, 22));

    expect(session.budgetNow.envelopes.single.planAllocatedCents, 0);
    expect(session.budgetNow.envelopes.single.spendableCents, 100000);
  });
}
