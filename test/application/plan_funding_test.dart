import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

PlanBudgetPeriod _period() => PlanBudgetPeriod(
  start: DateTime(2026, 11, 22),
  end: DateTime(2026, 12, 31),
);

void main() {
  test('余额、预留和条件收入分别覆盖资金需求，付款只消耗一次预留', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final plans = PlanBudgetUseCase(session: session);
    final expense = await plans.create(
      CreatePlanBudget(
        title: '本月支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final income = await plans.create(
      CreatePlanBudget(
        title: '本月收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 50000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final funding = PlanFundingUseCase(session: session);
    final needId = await funding.createNeed(
      CreatePlanFundingNeed(
        nodeId: expense.id,
        amountCents: 30000,
        dueOn: DateTime(2026, 11, 30),
      ),
    );

    final reservationId = await funding.reserve(
      ReserveAccountFunds(
        needId: needId,
        accountId: accountId,
        amountCents: 20000,
        reservedOn: DateTime(2026, 11, 22),
      ),
    );
    final coverageId = await funding.coverWithIncome(
      CoverPlanFundingNeed(
        needId: needId,
        inflowNodeId: income.id,
        amountCents: 10000,
        expectedOn: DateTime(2026, 11, 25),
      ),
    );

    var progress = session.planFunding.progressOf(needId);
    expect(progress.reservedCents, 20000);
    expect(progress.conditionalIncomeCents, 10000);
    expect(progress.confirmedGapCents, 10000);
    expect(progress.unbackedGapCents, 0);
    expect(session.view.balancesCents[accountId], 100000);
    expect(
      session.planFunding.usableBalance(
        accountId,
        session.view.balancesCents[accountId]!,
      ),
      80000,
    );
    expect(session.view.txnsOf(), isEmpty);

    await funding.release(
      ReleaseAccountFunds(
        reservationId: reservationId,
        amountCents: 5000,
        releasedOn: DateTime(2026, 11, 22),
      ),
    );
    expect(session.planFunding.progressOf(needId).reservedCents, 15000);

    final incomeTxn = await funding.confirmIncomeReceived(
      ConfirmPlanIncomeReceived(
        nodeId: income.id,
        accountId: accountId,
        amountCents: 10000,
        occurredOn: clock.value = DateTime(2026, 11, 22, 12, 1),
      ),
    );
    expect(session.planFunding.actualReceivedByNode(income.id), 10000);
    expect(session.view.balancesCents[accountId], 110000);

    final paymentTxn = await funding.confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: expense.id,
        accountId: accountId,
        amountCents: 15000,
        occurredOn: clock.value,
        reservationId: reservationId,
      ),
    );
    progress = session.planFunding.progressOf(needId);
    expect(progress.paidCents, 15000);
    expect(progress.reservedCents, 0);
    expect(session.planFunding.remainingReservation(reservationId), 0);
    expect(session.view.balancesCents[accountId], 95000);
    expect(session.planFunding.usableBalance(accountId, 95000), 95000);
    expect(session.planFunding.actualPaidByNode(expense.id), 15000);
    expect(session.planFunding.settlements.map((value) => value.ledgerTxnId), [
      incomeTxn,
      paymentTxn,
    ]);
    expect(session.view.txnsOf(), hasLength(2));
    expect(coverageId, isNotEmpty);
    final reservationEvent = session.evidence.decisions
        .whereType<AccountFundsReserved>()
        .single;
    final settlementEvent = session.evidence.decisions
        .whereType<PlanFundingSettlementConfirmed>()
        .last;
    expect(
      Op.fromJson(reservationEvent.toJson()).toJson(),
      reservationEvent.toJson(),
    );
    expect(
      Op.fromJson(settlementEvent.toJson()).toJson(),
      settlementEvent.toJson(),
    );
  });

  test('超额预留、晚到收入、重复消费预留都原子拒绝', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 10000,
    );
    final accountId = session.view.accounts.single.id;
    final plans = PlanBudgetUseCase(session: session);
    final expense = await plans.create(
      CreatePlanBudget(
        title: '支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final income = await plans.create(
      CreatePlanBudget(
        title: '收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 10000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final funding = PlanFundingUseCase(session: session);
    final needId = await funding.createNeed(
      CreatePlanFundingNeed(
        nodeId: expense.id,
        amountCents: 5000,
        dueOn: DateTime(2026, 11, 30),
      ),
    );
    final reservationId = await funding.reserve(
      ReserveAccountFunds(
        needId: needId,
        accountId: accountId,
        amountCents: 5000,
        reservedOn: DateTime(2026, 11, 22),
      ),
    );

    await expectLater(
      funding.coverWithIncome(
        CoverPlanFundingNeed(
          needId: needId,
          inflowNodeId: income.id,
          amountCents: 1,
          expectedOn: DateTime(2026, 12, 1),
        ),
      ),
      throwsArgumentError,
    );
    await funding.confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: expense.id,
        accountId: accountId,
        amountCents: 5000,
        occurredOn: DateTime(2026, 11, 22),
        reservationId: reservationId,
      ),
    );
    final txnCount = session.view.txnsOf().length;
    await expectLater(
      funding.confirmExpensePaid(
        ConfirmPlanExpensePaid(
          nodeId: expense.id,
          accountId: accountId,
          amountCents: 1,
          occurredOn: DateTime(2026, 11, 22),
          reservationId: reservationId,
        ),
      ),
      throwsArgumentError,
    );
    expect(session.view.txnsOf(), hasLength(txnCount));
    expect(
      session.evidence.decisions.whereType<IncomeCoverageAdded>(),
      isEmpty,
    );
  });

  test('账户间划转只改变位置，不改变预算额度或语义', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '账户甲',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    await ClaimAccountUseCase(session: session)(
      name: '账户乙',
      type: AccountType.cash,
      openingBalanceCents: 10000,
    );
    final from = session.view.accounts
        .firstWhere((account) => account.displayName == '账户甲')
        .id;
    final to = session.view.accounts
        .firstWhere((account) => account.displayName == '账户乙')
        .id;
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 30000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final before = session.planBudgetView.byId(plan.id)!;
    clock.value = DateTime(2026, 11, 22, 12, 1);

    await PlanFundingUseCase(session: session).transferBetweenOwnAccounts(
      fromAccountId: from,
      toAccountId: to,
      amountCents: 20000,
      occurredOn: clock.value,
    );

    expect(session.view.balancesCents[from], 80000);
    expect(session.view.balancesCents[to], 30000);
    expect(
      session.planBudgetView.byId(plan.id)?.amountCents,
      before.amountCents,
    );
    expect(session.planFunding.needs, isEmpty);
  });

  test('已有真实流水可以归属、更换或取消计划，但不会再次记账或改变余额', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final account = session.view.accounts.single;
    clock.value = DateTime(2026, 11, 22, 12, 1);
    final addedOpId = await AddTxnUseCase(session: session)(
      accountHint: account.displayName,
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '已有支出',
    );
    final txnId = session.view.txnsOf().single.id;
    expect(txnId, 'manual:$addedOpId');
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final balanceBefore = session.view.balancesCents[account.id];
    final txnCount = session.view.txnsOf().length;

    await PlanFundingUseCase(session: session)
        .linkExistingExpense(nodeId: plan.id, txnId: txnId, amountCents: 2000);

    expect(session.view.balancesCents[account.id], balanceBefore);
    expect(session.view.txnsOf(), hasLength(txnCount));
    expect(session.planFunding.actualPaidByNode(plan.id), 2000);
    expect(session.planFunding.settlements.single.ledgerTxnId, txnId);

    final replacement = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '出行',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final funding = PlanFundingUseCase(session: session);
    await funding.setExistingTxnPlan(
      txnId: txnId,
      nodeId: replacement.id,
      amountCents: 2000,
    );

    expect(session.planFunding.settlements.single.nodeId, replacement.id);
    expect(session.planFunding.settlements.single.amountCents, 2000);
    expect(session.planFunding.actualPaidByNode(plan.id), 0);
    expect(session.planFunding.actualPaidByNode(replacement.id), 2000);
    expect(
      session.evidence.decisions.whereType<PlanFundingSettlementRevoked>(),
      hasLength(1),
    );
    expect(session.view.txnsOf(), hasLength(txnCount));
    expect(session.view.balancesCents[account.id], balanceBefore);

    await funding.setExistingTxnPlan(
      txnId: txnId,
      nodeId: null,
      amountCents: 0,
    );
    expect(session.planFunding.settlements, isEmpty);
    expect(session.planFunding.actualPaidByNode(replacement.id), 0);
    expect(
      session.evidence.decisions.whereType<PlanFundingSettlementRevoked>(),
      hasLength(2),
    );
  });

  test('删除已关联支出的流水后释放计划占用，恢复后重新占用', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final account = session.view.accounts.single;
    clock.value = DateTime(2026, 11, 22, 12, 1);
    await AddTxnUseCase(session: session)(
      accountHint: account.displayName,
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '已有支出',
    );
    final txn = session.view.txnsOf().single;
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanFundingUseCase(session: session).linkExistingExpense(
      nodeId: plan.id,
      txnId: txn.id,
      amountCents: 2000,
    );
    expect(session.planFunding.actualPaidByNode(plan.id), 2000);

    await DeleteTxnUseCase(session: session)(txn.id);
    expect(session.view.txnsOf(), isEmpty);
    expect(session.planFunding.settlements, isEmpty);
    expect(session.planFunding.actualPaidByNode(plan.id), 0);

    await DeleteTxnUseCase(session: session).restore(txn.id);
    expect(session.planFunding.settlements.single.ledgerTxnId, txn.id);
    expect(session.planFunding.actualPaidByNode(plan.id), 2000);
  });

  test('批量关联同一计划时只占用每笔流水尚未归属的金额', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final addTxn = AddTxnUseCase(session: session);
    await addTxn(
      accountHint: '日常账户',
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22, 12),
      description: '午饭',
    );
    await addTxn(
      accountHint: '日常账户',
      amountCents: 3000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 23, 12),
      description: '晚饭',
    );
    final txns = session.view.txnsOf().toList();
    final plans = PlanBudgetUseCase(session: session);
    final previousPlan = await plans.create(
      CreatePlanBudget(
        title: '上期预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final targetPlan = await plans.create(
      CreatePlanBudget(
        title: '下月餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        period: PlanBudgetPeriod(
          start: DateTime(2027, 1, 1),
          end: DateTime(2027, 1, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final funding = PlanFundingUseCase(session: session);
    await funding.linkExistingExpense(
      nodeId: previousPlan.id,
      txnId: txns.first.id,
      amountCents: 500,
    );
    final balanceBefore = session.view.balancesCents[accountId];

    final linked = await funding.linkExistingTransactions(
      nodeId: targetPlan.id,
      txnIds: txns.map((txn) => txn.id),
    );

    expect(linked, 2);
    expect(session.planFunding.actualPaidByNode(targetPlan.id), 4500);
    expect(
      session.planFunding.settlements
          .where((item) => item.nodeId == targetPlan.id)
          .map((item) => item.amountCents),
      unorderedEquals([1500, 3000]),
    );
    expect(session.view.txnsOf(), hasLength(2));
    expect(session.view.balancesCents[accountId], balanceBefore);
  });

  test('批量关联收入计划按收入流水方向写入已收到', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 8000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 22, 12),
      description: '工资',
    );
    final txn = session.view.txnsOf().single;
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '本月收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 10000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    final linked = await PlanFundingUseCase(session: session)
        .linkExistingTransactions(nodeId: plan.id, txnIds: [txn.id]);

    expect(linked, 1);
    expect(session.planFunding.actualReceivedByNode(plan.id), 8000);
    expect(
      session.planFunding.settlements.single.kind,
      PlanSettlementKind.incomeReceived,
    );
  });

  test('同一批混选收入与支出时按各自方向写入，并扩充支出计划额度', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final addTxn = AddTxnUseCase(session: session);
    await addTxn(
      accountHint: '零钱',
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22, 12),
      description: '支出',
    );
    await addTxn(
      accountHint: '零钱',
      amountCents: 3000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 23, 12),
      description: '收入',
    );
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '本月预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    final linked = await PlanFundingUseCase(session: session)
        .linkExistingTransactions(
          nodeId: plan.id,
          txnIds: session.view.txnsOf().map((txn) => txn.id),
        );

    expect(linked, 2);
    expect(session.planFunding.actualPaidByNode(plan.id), 2000);
    expect(session.planFunding.actualReceivedByNode(plan.id), 3000);
    expect(session.planFunding.netSettledByNode(plan.id), 1000);
    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.allocatedCents, 13000);
    expect(envelope.actualCents, 2000);
  });

  test('批量关联整批校验，任一笔不适用时不写入部分结果', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22, 12),
      description: '支出',
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 3000,
      flow: FlowKind.excluded,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22, 12),
      description: '不计收支',
    );
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    await expectLater(
      PlanFundingUseCase(session: session).linkExistingTransactions(
        nodeId: plan.id,
        txnIds: session.view.txnsOf().map((txn) => txn.id),
      ),
      throwsArgumentError,
    );

    expect(session.planFunding.settlements, isEmpty);
    expect(session.planFunding.actualPaidByNode(plan.id), 0);
  });

  test('结算写入路径快照，父节点与子节点看到同一笔已发生', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final plans = PlanBudgetUseCase(session: session);
    final parent = await plans.create(
      CreatePlanBudget(
        title: '本月支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await plans.create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 20000,
        parentId: parent.id,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    await PlanFundingUseCase(session: session).confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: child.id,
        accountId: accountId,
        amountCents: 8000,
        occurredOn: clock.value,
      ),
    );

    final settlement = session.planFunding.settlements.single;
    expect(settlement.path, containsAll(<String>[parent.id, child.id]));
    expect(session.planFunding.actualPaidByNode(child.id), 8000);
    expect(session.planFunding.actualPaidByNode(parent.id), 8000);
  });

  test('结算之后移动节点，已经发生的结算不跟着搬家', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final plans = PlanBudgetUseCase(session: session);
    final from = await plans.create(
      CreatePlanBudget(
        title: '餐饮预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final to = await plans.create(
      CreatePlanBudget(
        title: '出行预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await plans.create(
      CreatePlanBudget(
        title: '工作餐',
        direction: PlanBudgetDirection.outflow,
        amountCents: 20000,
        parentId: from.id,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanFundingUseCase(session: session).confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: child.id,
        accountId: accountId,
        amountCents: 8000,
        occurredOn: clock.value,
      ),
    );

    await plans.move(
      MovePlanBudget(
        nodeId: child.id,
        newParentId: to.id,
        effectiveOn: clock.value,
      ),
    );

    expect(session.planBudgetView.byId(child.id)?.parentId, to.id);
    expect(session.planFunding.actualPaidByNode(child.id), 8000);
    expect(session.planFunding.actualPaidByNode(from.id), 8000);
    expect(session.planFunding.actualPaidByNode(to.id), 0);
  });

  test('没有归属账户的流水也能关联，结算落在总账户', () async {
    final clock = PlanningTestClock(DateTime(2026, 11, 22, 12));
    final session = LedgerSession(
      store: MemoryStore(),
      clock: clock,
      idGen: PlanningTestIdGen(),
      deviceId: 'test',
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    await session.load();
    await AddTxnUseCase(session: session)(
      accountHint: null,
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '没有账户的支出',
    );
    final txn = session.view.txnsOf().single;
    expect(txn.accountId, isNull);
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );

    await PlanFundingUseCase(session: session)
        .linkExistingExpense(nodeId: plan.id, txnId: txn.id, amountCents: 2000);

    expect(session.planFunding.actualPaidByNode(plan.id), 2000);
    expect(
      session.planFunding.settlements.single.accountId,
      unassignedAccountId,
    );
  });

  test('没有路径快照的旧结算按当前树补出祖先', () async {
    final (session, clock) = await planningSession();
    final plans = PlanBudgetUseCase(session: session);
    final parent = await plans.create(
      CreatePlanBudget(
        title: '本月支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        ownAmountCents: 0,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await plans.create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 20000,
        parentId: parent.id,
        period: _period(),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await session.run((tx) async {
      tx.append(
        (opId, now) => PlanFundingSettlementConfirmed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          settlement: PlanSettlementConfirmed(
            id: opId,
            kind: PlanSettlementKind.expensePaid,
            nodeId: child.id,
            accountId: unassignedAccountId,
            amountCents: 3000,
            occurredOn: DateTime(2026, 11, 23),
            ledgerTxnId: 'manual:legacy',
          ),
        ),
      );
    });

    expect(session.planFunding.settlements.single.path, isEmpty);
    expect(session.planFunding.actualPaidByNode(parent.id), 3000);

    // 旧记录没有冻结路径，移动之后跟着当前树走。
    await plans.move(
      MovePlanBudget(
        nodeId: child.id,
        newParentId: null,
        effectiveOn: clock.value,
      ),
    );
    expect(session.planFunding.actualPaidByNode(parent.id), 0);
    expect(session.planFunding.actualPaidByNode(child.id), 3000);
  });
}
