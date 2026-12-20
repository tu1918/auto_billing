import 'package:flowledger/application/usecases/budget_transfer.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_transfer.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('统一预算按生成规则逐期结转上期剩余额度', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );
    final accountId = session.view.accounts.single.id;
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '餐饮预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 11, 1),
        defaults: const PlanRecurrenceDefaults(
          rolloverPolicy: BudgetRolloverPolicy.carryBalance,
        ),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 31),
      ),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    expect(occurrences, hasLength(2));
    final november = occurrences.first.nodeId;
    final december = occurrences.last.nodeId;

    await PlanFundingUseCase(session: session).confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: november,
        accountId: accountId,
        amountCents: 60000,
        occurredOn: DateTime(2026, 11, 15),
      ),
    );

    final envelope = session.budgetNow.envelopes.firstWhere(
      (value) => value.planId == december,
    );
    expect(envelope.allocatedCents, 100000);
    expect(envelope.carriedCents, 40000);
    expect(envelope.effectiveAllocatedCents, 140000);
  });

  test('不结转的预算不会带上期剩余额度', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );
    final accountId = session.view.accounts.single.id;
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '餐饮预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 11, 1),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 31),
      ),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    await PlanFundingUseCase(session: session).confirmExpensePaid(
      ConfirmPlanExpensePaid(
        nodeId: occurrences.first.nodeId,
        accountId: accountId,
        amountCents: 60000,
        occurredOn: DateTime(2026, 11, 15),
      ),
    );

    final envelope = session.budgetNow.envelopes.firstWhere(
      (value) => value.planId == occurrences.last.nodeId,
    );
    expect(envelope.carriedCents, 0);
    expect(envelope.effectiveAllocatedCents, 100000);
  });

  test('支出关联收入计划会占用收入预算，结转后要求多补同等金额', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 12, 16, 12),
    );
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '每月收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 11, 1),
        defaults: const PlanRecurrenceDefaults(
          rolloverPolicy: BudgetRolloverPolicy.carryBalance,
        ),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 31),
      ),
    );
    final occurrences = session.planRecurrences.occurrencesOf(ruleId);
    final november = occurrences.first.nodeId;
    final december = occurrences.last.nodeId;
    clock.value = DateTime(2026, 11, 15, 12);
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 20000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '占用收入预算',
    );
    final txn = session.view.txnsOf().single;

    await PlanFundingUseCase(
      session: session,
    ).linkExistingExpense(nodeId: november, txnId: txn.id, amountCents: 20000);
    clock.value = DateTime(2026, 12, 16, 12);

    expect(
      session.budgetNow.envelopes.map((value) => value.planId),
      contains(december),
    );
    final envelope = session.budgetNow.envelopes.firstWhere(
      (value) => value.planId == december,
    );
    expect(envelope.allocatedCents, 100000);
    expect(envelope.carriedCents, 120000);
    expect(envelope.effectiveAllocatedCents, 220000);
  });

  test('统一预算之间的调拨与借调会改变本期额度，结清后回到原样', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    final plans = PlanBudgetUseCase(session: session);
    final period = PlanBudgetPeriod(
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    final dining = await plans.create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: period,
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final travel = await plans.create(
      CreatePlanBudget(
        title: '出行',
        direction: PlanBudgetDirection.outflow,
        amountCents: 100000,
        period: period,
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final transfers = BudgetTransferUseCase(session: session);
    final borrowId = await transfers.add(
      fromBudgetId: dining.id,
      toBudgetId: travel.id,
      amountCents: 20000,
      occurredAt: DateTime(2026, 12, 10),
      semantics: BudgetTransferSemantics.borrow,
    );

    Map<String, int> allocated() => {
      for (final envelope in session.budgetNow.envelopes)
        envelope.planId: envelope.allocatedCents,
    };

    expect(allocated()[dining.id], 80000);
    expect(allocated()[travel.id], 120000);
    expect(session.budgetTransfers.openBorrows, hasLength(1));

    await transfers.settle(
      transferId: borrowId,
      occurredAt: DateTime(2026, 12, 16),
    );

    expect(allocated()[dining.id], 100000);
    expect(allocated()[travel.id], 100000);
    expect(session.budgetTransfers.openBorrows, isEmpty);
  });
}
