import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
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
    expect(session.view.txns, isEmpty);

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
    expect(session.view.txns, hasLength(2));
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
    final txnCount = session.view.txns.length;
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
    expect(session.view.txns, hasLength(txnCount));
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

  test('已有真实流水可以归属计划，但不会再次记账或改变余额', () async {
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
    final txnId = session.view.txns.single.id;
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
    final txnCount = session.view.txns.length;

    await PlanFundingUseCase(session: session)
        .linkExistingExpense(nodeId: plan.id, txnId: txnId, amountCents: 2000);

    expect(session.view.balancesCents[account.id], balanceBefore);
    expect(session.view.txns, hasLength(txnCount));
    expect(session.planFunding.actualPaidByNode(plan.id), 2000);
    expect(session.planFunding.settlements.single.ledgerTxnId, txnId);
  });
}
