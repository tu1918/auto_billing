import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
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

  test('BD-02c 当前周期的区间预算采用今天保存的版本', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final usecase = BudgetUseCase(session: session);
    final planId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 12, 1),
    );
    await usecase.revise(
      planId: planId,
      effectiveFrom: DateTime(2026, 12, 15, 12),
      allocatedCents: 120000,
      dailyPacingEnabled: false,
      dailyPaceCents: 5000,
    );

    final envelope = session
        .budgetForRange(DateTime(2026, 12, 1), DateTime(2027, 1, 1))
        .envelopes
        .single;

    expect(envelope.allocatedCents, 120000);
    expect(envelope.dailyPaceCents, 5000);
    expect(envelope.dailyPacingEnabled, isFalse);
    expect(envelope.dailyAvailableCents, isNull);
  });

  test('BD-02d 区间视图的今日可用按剩余自然日折算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 12, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 10000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 9),
    );

    final envelope = session
        .budgetForRange(DateTime(2026, 12, 1), DateTime(2027, 1, 1))
        .envelopes
        .single;

    expect(envelope.daysRemaining, 17);
    expect(envelope.todayActualCents, 10000);
    expect(envelope.dailyAvailableCents, 90000 ~/ 17);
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

  test('BD-11 专项目标建议留存不扣减日常预算可花额度与动态日均', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 11, 1, 10));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 800000,
      anchorDate: DateTime(2026, 11, 1),
    );
    // 明年项目：目标 5 万、10 个月后截止，外部留存 1 万 + 预期专款 1 万 → 日常月留 3000。
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanCreated(
          id: 'p1',
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: 'p1',
          spec: PlanSpec(
            title: '明年项目',
            endAt: DateTime(2027, 9, 1),
            targetCents: 5000000,
            targetDirection: PlanTargetDirection.inflow,
          ),
        ),
      );
      tx.append(
        (id, now) => PlanSavedAdjusted(
          id: 's1',
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: 'p1',
          deltaCents: 1000000,
        ),
      );
    });
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.income,
      title: '年终奖',
      amountCents: 1000000,
      expectedAt: DateTime(2027, 1, 25),
    );
    final bonusId = session.planning.flows.single.spec.id;
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanMemberMoved(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          memberKind: PlanMemberKind.flow,
          memberId: bonusId,
          planId: 'p1',
        ),
      );
    });

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.effectiveAllocatedCents, 800000);
    expect(envelope.reservedForPlansCents, 0);
    expect(envelope.reservedByPlan, isEmpty);
    expect(envelope.spendableCents, 800000);
    // 11 月共 30 天，11-01 含今天剩 30 天：800000 ~/ 30 = 26666。
    expect(envelope.daysRemaining, 30);
    expect(envelope.dailyAvailableCents, 26666);
  });

  test('BD-12 S3b 双向结转把上期超支扣进本期，动态日均按剩余天数收紧', () async {
    final (session, clock) = await planningSession(now: DateTime(2026, 11, 1));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 11, 1),
      rolloverPolicy: BudgetRolloverPolicy.carryBoth,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 320000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 15),
    );

    // 12 月 2 日：上月超支 200 → 本月有效额度 2800；12-01 花 200 → 剩 2600 / 30 天 = 86.66。
    clock.value = DateTime(2026, 12, 2, 10);
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 20000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 1, 12),
    );
    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.carriedCents, -20000);
    expect(envelope.effectiveAllocatedCents, 280000);
    expect(envelope.spendableAvailableCents, 260000);
    expect(envelope.daysRemaining, 30);
    expect(envelope.dailyAvailableCents, 260000 ~/ 30);
  });

  test('BD-13 目标建议不改变负有效额度', () async {
    final (session, clock) = await planningSession(now: DateTime(2026, 11, 1));
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11, 1),
      rolloverPolicy: BudgetRolloverPolicy.carryBoth,
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanCreated(
          id: 'future-plan',
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: 'future-plan',
          spec: PlanSpec(
            title: '下月开攒',
            startAt: DateTime(2026, 12, 1),
            endAt: DateTime(2027, 1, 1),
            targetCents: 300000,
            targetDirection: PlanTargetDirection.inflow,
          ),
        ),
      );
    });
    // 11 月还没到 12-01，不挤占。
    expect(session.budgetNow.envelopes.single.reservedForPlansCents, 0);
    expect(session.planning.fundings.single.monthlyContributionCents, 300000);

    // 11 月花掉 2500，12 月有效额度变为 1000 - 1500 = -500；目标仅给建议，不再形成安排。
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 250000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 20),
    );
    clock.value = DateTime(2026, 12, 5);
    await session.reload();
    final dec = session.budgetNow.envelopes.single;
    expect(dec.effectiveAllocatedCents, -50000);
    expect(dec.reservedForPlansCents, 0);
    expect(dec.spendableCents, 0);
    expect(dec.overReservedCents, 0);
    expect(dec.dailyAvailableCents, 0);
  });

  test('BD-14 S11 应付期次的预算统计只占利息，不占归还本金', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 800000,
      anchorDate: DateTime(2026, 11, 1),
    );
    final borrowId = await AdvanceUseCase(session: session).createPayable(
      externalParty: '银行',
      amountCents: 62000000,
      borrowedAt: DateTime(2026, 1, 1),
      reason: '房贷',
    );
    await PlanningUseCase(session: session).createRecurring(
      kind: PlanKind.payable,
      title: '房贷月供',
      amountCents: 680000,
      firstDueAt: DateTime(2026, 11, 25),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      advanceId: borrowId,
      principalCents: 600000,
    );
    final envelope = session.budgetNow.envelopes.single;
    // 6800 月供里只有 800 利息进支出统计；本金 6000 不占预算。
    expect(envelope.committedCents, 80000);
    expect(envelope.committedCents, isNot(680000));
  });

  test('BD-15 S3b 收入联动参考上限 = 已承诺收入 − 承诺流出现金 − 目标让出', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 11, 1),
      incomeLinked: true,
    );
    await PlanUseCase(session: session).create(
      PlanSpec(
        title: '明年项目',
        endAt: DateTime(2027, 9, 22),
        targetCents: 3000000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    final borrowId = await AdvanceUseCase(session: session).createPayable(
      externalParty: '银行',
      amountCents: 4000000,
      borrowedAt: DateTime(2026, 11, 1),
      reason: '房贷',
    );
    final planning = PlanningUseCase(session: session);
    await planning.createRecurring(
      kind: PlanKind.payable,
      title: '房贷',
      amountCents: 400000,
      firstDueAt: DateTime(2026, 11, 15),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      advanceId: borrowId,
      principalCents: 400000,
    );
    await planning.addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1200000,
      expectedAt: DateTime(2026, 11, 25),
      commitment: CommitmentKind.committed,
    );
    final envelope = session.budgetNow.envelopes.single;
    // 本金不进统计：已承诺统计 0；建议留存不自动进入现金基数。
    expect(envelope.committedCents, 0);
    expect(envelope.reservedForPlansCents, 0);
    expect(envelope.incomeLinkedReferenceCents, 800000);
  });

  test('BD-16 收入联动没有已承诺收入时不出 0 元上限', () async {
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 11, 1),
      incomeLinked: true,
    );
    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.incomeLinked, isTrue);
    expect(envelope.incomeLinkedReferenceCents, isNull);
  });
}
