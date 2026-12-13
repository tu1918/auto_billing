import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('BD-01 实际、承诺和预计金额分桶且不重复', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 200000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
      categoryId: 'cat:expense.food.lunch',
      description: '午餐',
    );
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '已计划晚餐',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 28),
      categoryId: 'cat:expense.food',
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '可能吃的宵夜',
      amountCents: 20000,
      expectedAt: DateTime(2026, 11, 29),
      categoryId: 'cat:expense.food.snacks',
      commitment: CommitmentKind.discretionary,
    );

    final envelope = session.budgetNow.envelopes.single;

    expect(envelope.allocatedCents, 200000);
    expect(envelope.actualCents, 80000);
    expect(envelope.committedCents, 50000);
    expect(envelope.forecastCents, 20000);
    expect(envelope.availableCents, 120000);
    expect(envelope.freeAfterCommittedCents, 70000);
  });

  test('BD-02 父类目预算包含子类目实际流水', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 100000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 32000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 5),
      categoryId: 'cat:expense.food.dinner',
    );

    expect(session.budgetNow.envelopes.single.actualCents, 32000);
  });

  test('BD-02b 预算区间视图展开相交周期并按区间取数', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 40000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10),
    );

    final view = session.budgetForRange(
      DateTime(2026, 11, 1),
      DateTime(2027, 1, 1),
    );

    expect(view.envelopes, hasLength(2));
    expect(view.envelopes[0].periodStart, DateTime(2026, 11, 1));
    expect(view.envelopes[0].actualCents, 30000);
    expect(view.envelopes[1].periodStart, DateTime(2026, 12, 1));
    expect(view.envelopes[1].actualCents, 40000);
  });

  test('BD-03 未来计划与预算不改实际账本', () async {
    final (session, _) = await planningSession();
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );
    final beforeTxns = [
      for (final txn in session.view.txns)
        (
          id: txn.id,
          amountCents: txn.amountCents,
          direction: txn.direction,
          flow: txn.flow,
        ),
    ];
    final beforeBalances = {...session.view.balancesCents};
    final beforeIncome = session.view.incomeCents(DateTime(2026, 11));
    final beforeExpense = session.view.expenseCents(DateTime(2026, 11));

    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 5),
    );

    expect([
      for (final txn in session.view.txns)
        (
          id: txn.id,
          amountCents: txn.amountCents,
          direction: txn.direction,
          flow: txn.flow,
        ),
    ], beforeTxns);
    expect(session.view.balancesCents, beforeBalances);
    expect(session.view.incomeCents(DateTime(2026, 11)), beforeIncome);
    expect(session.view.expenseCents(DateTime(2026, 11)), beforeExpense);
  });

  test('BD-04 跨期后重新派生当前预算周期', () async {
    final (session, clock) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2026, 12, 1));
    expect(envelope.actualCents, 0);
  });

  test('BD-05 部分结算只把未结算差额列为已承诺', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 20000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '计划支出',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 10),
      commitment: CommitmentKind.committed,
    );
    final flow = session.planning.flows.single;
    await planning.linkSettlement(
      futureFlowId: flow.spec.id,
      txnId: session.view.txns.single.id,
      amountCents: 20000,
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.actualCents, 20000);
    expect(envelope.committedCents, 30000);
    expect(envelope.availableCents, 80000);
    expect(envelope.freeAfterCommittedCents, 50000);
  });

  test('BD-06 结转策略把上期剩余额度带进本期', () async {
    final (session, clock) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
      rolloverPolicy: BudgetRolloverPolicy.carryBalance,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2026, 12, 1));
    expect(envelope.allocatedCents, 200000);
    expect(envelope.carriedCents, 120000);
    expect(envelope.effectiveAllocatedCents, 320000);
    expect(envelope.actualCents, 0);
    expect(envelope.availableCents, 320000);
  });

  test('BD-07 不结转策略每期从基础额度重新开始', () async {
    final (session, clock) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.carriedCents, 0);
    expect(envelope.effectiveAllocatedCents, 200000);
    expect(envelope.availableCents, 200000);
  });

  test('BD-08 上期超支不会吞掉本期基础额度', () async {
    final (session, clock) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
      rolloverPolicy: BudgetRolloverPolicy.carryBalance,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 250000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.carriedCents, 0);
    expect(envelope.effectiveAllocatedCents, 200000);
    expect(envelope.availableCents, 200000);
  });

  test('BD-09 结转跨多期累计且逐期使用各自版本额度', () async {
    final (session, clock) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
      rolloverPolicy: BudgetRolloverPolicy.carryBalance,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();
    // 12 月修订为 300000，再花 150000，剩余应为 300000 - 150000 = 150000。
    await usecase.revise(
      planId: session.budgetNow.envelopes.single.planId,
      effectiveFrom: DateTime(2026, 12, 1),
      allocatedCents: 300000,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 150000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10),
    );

    clock.value = DateTime(2026, 1, 2, 12).copyWith(year: 2027);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2027, 1, 1));
    // 11 月剩余 120000 + 12 月剩余 150000。
    expect(envelope.carriedCents, 270000);
    // 12 月修订的 300000 没写 endDate，1 月继续按它生效。
    expect(envelope.allocatedCents, 300000);
    expect(envelope.effectiveAllocatedCents, 570000);
    expect(envelope.actualCents, 0);
  });

  test('BD-10 自定义每两周周期按锚点推进', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 11, 20, 12),
    );
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.week,
      scope: BudgetScope.total,
      allocatedCents: 50000,
      anchorDate: DateTime(2026, 11, 2),
      periodInterval: 2,
      customPeriod: true,
    );
    // 11 月 20 日落在第二个双周周期 [11-16, 11-30)。
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 10000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 20),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2026, 11, 16));
    expect(envelope.periodEnd, DateTime(2026, 11, 30));
    expect(envelope.actualCents, 10000);
  });

  test('BD-11 自定义每三个月周期覆盖整段窗口', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2027, 2, 10, 12),
    );
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 900000,
      anchorDate: DateTime(2026, 11, 1),
      periodInterval: 3,
      customPeriod: true,
    );
    // 2027-02-10 落在 [2027-02-01, 2027-05-01)。
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 200000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2027, 3, 15),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2027, 2, 1));
    expect(envelope.periodEnd, DateTime(2027, 5, 1));
    expect(envelope.actualCents, 200000);
  });

  test('BD-12 自定义月周期保留锚点日（25 号到 24 号）', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 12, 10, 12),
    );
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 11, 25),
      periodInterval: 1,
      customPeriod: true,
    );
    // 12 月 10 日仍在 [11-25, 12-25) 这个账单周期内。
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 120000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10),
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2026, 11, 25));
    expect(envelope.periodEnd, DateTime(2026, 12, 25));
    expect(envelope.actualCents, 120000);
  });

  test('BD-13 月末锚点钳制到短月最后一天', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2027, 3, 5, 12),
    );
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2027, 1, 31),
      periodInterval: 1,
      customPeriod: true,
    );
    // 2027-03-05 落在 [2027-02-28, 2027-03-31)。

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.periodStart, DateTime(2027, 2, 28));
    expect(envelope.periodEnd, DateTime(2027, 3, 31));
  });
}
