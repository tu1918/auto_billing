import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/funding_allocation.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/funding_allocation.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/spending_guidance.dart';

import '../support/planning_test_support.dart';

void main() {
  test('没有预算时消费不限额，已知资金仍然限制今天可花', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:cash',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 50000,
    );

    final guidance = session.spendingGuidance;

    expect(guidance.totalAllowance.state, GuidanceValueState.unlimited);
    expect(guidance.freeFunds.state, GuidanceValueState.value);
    expect(guidance.freeFunds.cents, 50000);
    expect(guidance.usableNow.cents, 50000);
  });

  test('没有账户时按用户级默认账号（基线 + 流水）推算可用资金', () async {
    final (session, _) = await planningSession();
    await claimBudget(session, 50000);
    await session.setAccountTrackingEnabled(false);

    final guidance = session.spendingGuidance;

    expect(guidance.totalAllowance.state, GuidanceValueState.value);
    expect(guidance.freeFunds.state, GuidanceValueState.value);
    expect(guidance.freeFunds.cents, 0);
    expect(guidance.usableNow.cents, 0);
  });

  test('预算和资金都有值时取两者中较小的约束', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:cash',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 50000,
    );
    await claimBudget(session, 30000);

    final guidance = session.spendingGuidance;

    expect(guidance.totalAllowance.cents, 30000);
    expect(guidance.usableNow.cents, 30000);
  });

  test('资金预留只降低自由资金，不改变消费预算', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:cash',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 50000,
    );
    await claimBudget(session, 40000);
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 20000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await FundingAllocationUseCase(session: session).allocate(
      demandId: planId,
      source: const FreeFundsSource(),
      amountCents: 20000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2027),
    );

    expect(session.budgetNow.envelopes.single.spendableCents, 40000);
    expect(session.spendingGuidance.freeFunds.cents, 30000);
    expect(session.spendingGuidance.usableNow.cents, 30000);
  });

  test('计划成员实际付款消耗对应预留，只扣一次', () async {
    final (session, clock) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:现金',
      name: '现金',
      type: AccountType.wechatWallet,
      openingBalanceCents: 100000,
    );
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '旅行',
        targetCents: 30000,
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    await FundingAllocationUseCase(session: session).allocate(
      demandId: planId,
      source: const FreeFundsSource(),
      amountCents: 30000,
      startsOn: DateTime(2026, 11),
      endsOn: DateTime(2027),
    );
    final planning = PlanningUseCase(session: session);
    clock.value = DateTime(2026, 11, 22, 13);
    final flowId = await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 10000,
      expectedAt: DateTime(2026, 11, 20),
      planId: planId,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '现金',
      amountCents: 10000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 22, 13),
    );
    await planning.linkSettlement(
      futureFlowId: flowId,
      txnId: session.view.txnsOf().single.id,
      amountCents: 10000,
    );

    // 余额 900，剩下要保留 200；自由资金为 700，不是把整笔 300 再扣一次。
    expect(session.view.assetsCents, 90000);
    expect(session.spendingGuidance.freeFunds.cents, 70000);
  });
}

Future<void> claimBudget(dynamic session, int cents) async {
  await BudgetUseCase(session: session).create(
    direction: PlanDirection.outflow,
    period: BudgetPeriodUnit.month,
    scope: BudgetScope.total,
    allocatedCents: cents,
    anchorDate: DateTime(2026, 11),
  );
}
