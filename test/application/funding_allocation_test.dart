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
  test('安排预算额度只新增一条安排，不产生账户流水', () async {
    final (session, _) = await planningSession();
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 100000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 60000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );

    final allocationId = await FundingAllocationUseCase(session: session)
        .allocate(
          demandId: planId,
          source: SpendingAllowanceSource(budgetId),
          amountCents: 30000,
          startsOn: DateTime(2026, 11),
          endsOn: DateTime(2026, 12),
        );

    expect(session.fundingAllocations.single.id, allocationId);
    expect(session.fundingAllocations.single.amountCents, 30000);
    expect(session.view.txnsOf(), isEmpty);
    expect(session.view.balancesCents, isEmpty);
  });

  test('未知目标或未知预算不能形成安排', () async {
    final (session, _) = await planningSession();
    final usecase = FundingAllocationUseCase(session: session);

    await expectLater(
      usecase.allocate(
        demandId: 'missing',
        source: const FreeFundsSource(),
        amountCents: 100,
        startsOn: DateTime(2026, 11),
        endsOn: DateTime(2026, 12),
      ),
      throwsArgumentError,
    );
    await expectLater(
      usecase.allocate(
        demandId: 'missing-demand-for-source-check',
        source: const SpendingAllowanceSource('missing-budget'),
        amountCents: 100,
        startsOn: DateTime(2026, 11),
        endsOn: DateTime(2026, 12),
      ),
      throwsArgumentError,
    );
  });
}
