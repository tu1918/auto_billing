import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('只创建需要提前留存的目标不会改变现有预算', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 1000000,
      anchorDate: DateTime(2026, 11, 1),
    );
    final before = session.budgetNow.envelopes.single;

    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        startAt: DateTime(2026, 11, 25),
        endAt: DateTime(2026, 12, 31),
        targetCents: 300000,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
    );

    final after = session.budgetNow.envelopes.single;
    expect(after.effectiveAllocatedCents, before.effectiveAllocatedCents);
    expect(after.reservedForPlansCents, before.reservedForPlansCents);
    expect(after.spendableCents, before.spendableCents);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('填写每月留存建议仍是需求建议而不是资金安排', () async {
    final (session, _) = await planningSession();
    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '储备金',
        targetCents: 1200000,
        targetDirection: PlanTargetDirection.inflow,
        periodicSaveCents: 100000,
      ),
    );

    expect(session.budgetNow.envelopes, isEmpty);
    expect(session.view.balancesCents, isEmpty);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('普通未来支出只进入规划，不改变预算', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 1000000,
      anchorDate: DateTime(2026, 11, 1),
    );
    final before = session.budgetNow.envelopes.single.spendableAvailableCents;

    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '年货',
      amountCents: 80000,
      expectedAt: DateTime(2026, 11, 29),
      commitment: CommitmentKind.committed,
    );

    expect(session.budgetNow.envelopes.single.spendableAvailableCents, before);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('建议的每月留存不进入基础资金预测', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:cash',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 100000,
    );
    final before = session.rollingForecast(days: 90);

    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '储备金',
        targetCents: 60000,
        endAt: DateTime(2027, 2),
        targetDirection: PlanTargetDirection.inflow,
      ),
    );

    final after = session.rollingForecast(days: 90);
    expect(after.planMonthlySavingCents, 0);
    expect(after.allInMinCents, before.allInMinCents);
    expect(after.freePoolCents, before.freePoolCents);
  });
}
