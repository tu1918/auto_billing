import 'package:flowledger/application/queries/plan_queries.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/plan_budget_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod _period() =>
    PlanBudgetPeriod(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 3));

void main() {
  test('计划进度、每日值和累计值从同一投影与实际流水计算', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '三天预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 3000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanFundingUseCase(session: session).confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: plan.id,
        accountId: accountId,
        amountCents: 1500,
        occurredOn: DateTime(2026, 12, 2),
      ),
    );

    final queries = PlanQueries(session: session);
    final progress = queries.progressOf(plan.id, DateTime(2026, 12, 2));
    expect(progress.plannedCents, 2000);
    expect(progress.actualCents, 1500);
    expect(progress.remainingCents, 500);
    expect(progress.overageCents, 0);

    final daily = queries.dailyAndCumulative(
      plan.id,
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 3),
    );
    expect(daily.map((value) => value.plannedCents), [1000, 1000, 1000]);
    expect(daily.map((value) => value.actualCents), [0, 1500, 0]);
    expect(daily.map((value) => value.cumulativePlannedCents), [
      1000,
      2000,
      3000,
    ]);
    expect(daily.map((value) => value.cumulativeActualCents), [0, 1500, 1500]);
  });

  test('到期缺口区分确定覆盖与条件收入，预计余额逐日纳入真实流水与预留', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final plans = PlanBudgetUseCase(session: session);
    final expense = await plans.create(
      CreatePlanBudget(
        title: '支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 3000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final income = await plans.create(
      CreatePlanBudget(
        title: '收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final funding = PlanFundingUseCase(session: session);
    final needId = await funding.createNeed(
      CreatePlanFundingNeed(
        nodeId: expense.id,
        amountCents: 3000,
        dueOn: DateTime(2026, 12, 3),
      ),
    );
    await funding.reserve(
      ReserveAccountFunds(
        needId: needId,
        accountId: accountId,
        amountCents: 1000,
        reservedOn: DateTime(2026, 12, 1),
      ),
    );
    await funding.coverWithIncome(
      CoverPlanFundingNeed(
        needId: needId,
        inflowNodeId: income.id,
        amountCents: 1000,
        expectedOn: DateTime(2026, 12, 2),
      ),
    );
    await funding.confirmIncomeReceived(
      ConfirmPlanIncomeReceived(
        nodeId: income.id,
        accountId: accountId,
        amountCents: 10000,
        occurredOn: DateTime(2026, 12, 2),
      ),
    );
    await funding.confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: expense.id,
        accountId: accountId,
        amountCents: 3000,
        occurredOn: DateTime(2026, 12, 3),
      ),
    );

    final queries = PlanQueries(session: session);
    final gaps = queries.uncoveredFunding(DateTime(2026, 12, 3));
    expect(gaps, hasLength(1));
    expect(gaps.single.confirmedGapCents, 2000);
    expect(gaps.single.unbackedGapCents, 1000);

    expect(
      queries
          .projectAccount(accountId, DateTime(2026, 12, 1))
          .expectedBalanceCents,
      100000,
    );
    final day2 = queries.projectAccount(accountId, DateTime(2026, 12, 2));
    expect(day2.expectedBalanceCents, 110000);
    expect(day2.reservedCents, 1000);
    expect(day2.availableBalanceCents, 109000);
    expect(
      queries
          .projectAccount(accountId, DateTime(2026, 12, 3))
          .expectedBalanceCents,
      107000,
    );
  });

  test('重分配预览标出直接节点、后代和父节点可用额变化，不写入事件', () async {
    final (session, _) = await planningSession();
    final plans = PlanBudgetUseCase(session: session);
    final parent = await plans.create(
      CreatePlanBudget(
        title: '父',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        ownAmountCents: 2000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await plans.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '子',
        direction: PlanBudgetDirection.outflow,
        amountCents: 4000,
        ownAmountCents: 2000,
        period: _period(),
      ),
    );
    final grandchild = await plans.create(
      CreatePlanBudget(
        parentId: child.id,
        title: '孙',
        direction: PlanBudgetDirection.outflow,
        amountCents: 2000,
        period: _period(),
      ),
    );
    final eventCount = session.evidence.decisions.length;

    final impact = PlanQueries(session: session).previewAllocation(
      RebalancePlanBudget(
        parentId: parent.id,
        children: [
          PlanBudgetAllocationChange(
            childId: child.id,
            amountCents: 5000,
            ownAmountCents: 2000,
          ),
        ],
      ),
    );
    expect(impact.isValid, isTrue);
    expect(impact.availableBeforeCents, 4000);
    expect(impact.availableAfterCents, 3000);
    expect(impact.changedChildIds, [child.id]);
    expect(impact.affectedDescendantIds, [grandchild.id]);
    expect(impact.issues, isEmpty);
    expect(session.evidence.decisions, hasLength(eventCount));

    final invalid = PlanQueries(session: session).previewAllocation(
      RebalancePlanBudget(
        parentId: parent.id,
        children: [
          PlanBudgetAllocationChange(childId: grandchild.id, amountCents: 1000),
        ],
      ),
    );
    expect(
      invalid.issues.map((issue) => issue.kind),
      contains(PlanBudgetIssueKind.invalidCommand),
    );
  });
}
