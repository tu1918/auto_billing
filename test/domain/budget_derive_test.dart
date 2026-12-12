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
}
