import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/plan.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/application/usecases/total_funds.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/spending_plan_view.dart';

import '../support/planning_test_support.dart';

Future<void> _seedPool(LedgerSession session, int cents) async {
  await ClaimAccountUseCase(session: session)
      .call(name: '零钱', type: AccountType.cash, openingBalanceCents: cents);
}

DateTime get _dec1 => DateTime(2026, 12, 1);

DateTime get _dec31Exclusive => DateTime(2027, 1, 1);

void main() {
  test('SP-00 最多可支出取曲线最低点，节点按天合并并带余额', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 2000000);
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '房贷',
      amountCents: 680000,
      expectedAt: DateTime(2026, 12, 5),
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '车贷',
      amountCents: 320000,
      expectedAt: DateTime(2026, 12, 10),
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1500000,
      expectedAt: DateTime(2026, 12, 25),
      commitment: CommitmentKind.committed,
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    expect(view.anchorKind, SpendingAnchorKind.account);
    expect(view.poolCents, 2000000);
    expect(view.maxSpendableCents, 1000000);
    expect(view.shortfallCents, 0);
    expect(view.shortfallAt, isNull);
    expect(view.inflowCents, 1500000);
    expect(view.hardOutflowCents, 1000000);
    expect(view.nodes.map((n) => n.day).toList(), [
      DateTime(2026, 12, 5),
      DateTime(2026, 12, 10),
      DateTime(2026, 12, 25),
    ]);
    expect(view.nodes[0].balanceAfterCents, 1320000);
    expect(view.nodes[1].balanceAfterCents, 1000000);
    expect(view.nodes[2].balanceAfterCents, 2500000);
    // 计算器：今天花 10000 还可以，花 10001 不行。
    expect(view.maxSpendableOn(DateTime(2026, 12, 1)), 1000000);
    expect(view.maxSpendableOn(DateTime(2026, 12, 26)), 2500000);
  });

  test('SP-01 单数字预算整笔按硬占位扣，且不进关键节点', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 500000);
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 12, 1),
    );
    await BudgetUseCase(session: session).revise(
      planId: budgetId,
      effectiveFrom: DateTime(2026, 12, 2),
      endDate: DateTime(2026, 12, 31),
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    expect(view.maxSpendableCents, 200000);
    expect(view.hardOutflowCents, 300000);
    expect(view.nodes, isEmpty);
  });

  test('SP-02 预算上下限：下限进曲线，上限只报占用其他预算金额', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 150000);
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 500000,
      floorCents: 100000,
      anchorDate: DateTime(2026, 12, 1),
    );
    await BudgetUseCase(session: session).revise(
      planId: budgetId,
      effectiveFrom: DateTime(2026, 12, 2),
      endDate: DateTime(2026, 12, 31),
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    // 硬口径：150000 − 100000 = 50000。
    expect(view.maxSpendableCents, 50000);
    // 软口径：150000 − 500000 = −350000 → 占用其他预算 350000。
    expect(view.budgetOverflowCents, 350000);
  });

  test('SP-03 攒钱目标：每月计划留存进曲线；只填截止日的反推月留只提示', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 1000000);
    final plans = PlanUseCase(session: session);
    await plans.create(
      PlanSpec(
        title: '储备金',
        targetCents: 600000,
        targetDirection: PlanTargetDirection.inflow,
        periodicSaveCents: 100000,
      ),
    );

    final withMonthly =
        session.spendingPlan(rangeStart: _dec1, rangeEnd: _dec31Exclusive);
    expect(withMonthly.hardOutflowCents, 600000);
    expect(withMonthly.maxSpendableCents, 400000);
    expect(withMonthly.savingHints, isEmpty);
    expect(
      withMonthly.nodes.where((node) => node.items.any(
            (item) => item.kind == SpendingNodeItemKind.saving,
          )),
      isNotEmpty,
    );

    final (session2, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session2, 1000000);
    await PlanUseCase(session: session2).create(
      PlanSpec(
        title: '旅行金',
        targetCents: 600000,
        endAt: DateTime(2027, 3, 1),
        targetDirection: PlanTargetDirection.inflow,
      ),
    );
    final hintOnly =
        session2.spendingPlan(rangeStart: _dec1, rangeEnd: _dec31Exclusive);
    expect(hintOnly.hardOutflowCents, 0);
    expect(hintOnly.maxSpendableCents, 1000000);
    expect(hintOnly.savingHints.single.planTitle, '旅行金');
    expect(hintOnly.savingHints.single.monthlyCents, greaterThan(0));
  });

  test('SP-04 没有账户且未选计划：按用户级默认账号（基线 + 流水）给出可支配金额', () async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 12, 1, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    await SetTotalFundsBaselineUseCase(session: session)(amountCents: 300000);
    clock.value = DateTime(2026, 12, 2, 12);
    await AddTxnUseCase(session: session).call(
      accountHint: null,
      amountCents: 20000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 2, 12),
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    expect(view.anchorKind, SpendingAnchorKind.account);
    expect(view.poolCents, 280000);
    expect(view.maxSpendableCents, 280000);
    expect(view.unavailableReason, isNull);
  });

  test('SP-05 选在计划下规划：起点 = 计划额度 − 已花，成员支出从池里扣', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    final planId = await PlanUseCase(session: session).create(
      PlanSpec(
        title: '日本旅行',
        targetCents: 2000000,
        targetDirection: PlanTargetDirection.outflow,
      ),
    );
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '机票',
      amountCents: 600000,
      expectedAt: DateTime(2026, 12, 8),
      commitment: CommitmentKind.committed,
      planId: planId,
    );
    // 非本计划的支出不应进入这个池的规划。
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 300000,
      expectedAt: DateTime(2026, 12, 5),
      commitment: CommitmentKind.committed,
    );

    final view = session.spendingPlan(
      planId: planId,
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    expect(view.anchorKind, SpendingAnchorKind.plan);
    expect(view.anchorTitle, '日本旅行');
    expect(view.poolCents, 2000000);
    expect(view.maxSpendableCents, 1400000);
    expect(view.nodes.single.day, DateTime(2026, 12, 8));
    expect(view.nodes.single.balanceAfterCents, 1400000);
  });

  test('SP-06 缺口：最低点跌破 0 时给最早见红日与金额', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 100000);
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 150000,
      expectedAt: DateTime(2026, 12, 10),
      commitment: CommitmentKind.committed,
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    expect(view.maxSpendableCents, -50000);
    expect(view.shortfallCents, 50000);
    expect(view.shortfallAt, DateTime(2026, 12, 10));
    expect(view.nodes.single.isShortfallDay, isTrue);
    expect(view.maxSpendableOn(DateTime(2026, 12, 1)), 0);
  });

  test('SP-07 想做的支出草稿实时扣减可支配，并出现在计划实例里', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 500000);
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 150000,
      expectedAt: DateTime(2026, 12, 10),
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 15),
      commitment: CommitmentKind.committed,
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
      drafts: [
        SpendingPlanDraft(
          id: 'd1',
          title: '买耳机',
          cents: 50000,
          day: DateTime(2026, 12, 3),
        ),
      ],
    );

    // 起点 5000 − 房租 1500 − 想做的支出 500 = 3000。
    expect(view.maxSpendableCents, 300000);
    expect(view.instances.map((i) => i.id), contains('draft:d1'));
    final draft = view.instances.firstWhere((i) => i.id == 'draft:d1');
    expect(draft.title, '买耳机');
    expect(draft.cents, -50000);
    expect(draft.isDraft, isTrue);
    expect(draft.isOverridden, isFalse);
    // 风险指标：刚性支出 ÷ 收入、结余。
    expect(view.outflowToIncomeRatio, closeTo(0.4, 1e-9));
    expect(view.surplusCents, 300000);
  });

  test('SP-08 临时改金额只影响这次试算，并保留原始金额', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 200000);
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 150000,
      expectedAt: DateTime(2026, 12, 10),
      commitment: CommitmentKind.committed,
    );

    final base = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );
    final id = base.instances.single.id;
    final adjusted = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
      amountOverrides: {id: 50000},
    );
    expect(base.maxSpendableCents, 50000);
    expect(adjusted.maxSpendableCents, 150000);
    expect(adjusted.instances.single.isOverridden, isTrue);
    expect(adjusted.instances.single.baseCents, -150000);
    expect(adjusted.instances.single.cents, -50000);

    // 没有写回任何数据：重新按原口径派生仍是原结果。
    final again = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );
    expect(again.maxSpendableCents, 50000);
    expect(again.instances.single.isOverridden, isFalse);
  });

  test('SP-09 应收单列为待回笼：不算确定性收入，现金额只扣垫付当月现金池', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 500000);
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 100000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 3),
      counterparty: '公司',
      description: '差旅垫付',
    );
    final txn = session.view.txnsOf().last;
    await AdvanceUseCase(session: session).markReimbursable(
      txnId: txn.id,
      externalParty: '公司',
    );
    final borrowId = session.view.borrows.last.id;
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      expectedAt: DateTime(2026, 12, 25),
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      kind: PlanKind.receivable,
      title: '报销回款',
      amountCents: 100000,
      expectedAt: DateTime(2027, 1, 10),
      advanceId: borrowId,
      commitment: CommitmentKind.committed,
    );

    final december = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    // 垫付 1000 已经从现金池扣掉（5000 → 4000），不再重复计成 12 月支出。
    expect(december.poolCents, 400000);
    expect(december.maxSpendableCents, 400000);
    // 确定性收入只有工资；2027-01-10 到账的报销属于待回笼，不进 12 月流入。
    expect(december.expectedIncomeCents, 1000000);
    expect(december.inflowCents, december.expectedIncomeCents + december.receivableCents);
    expect(december.receivableCents, 100000);
    // 12 月展示区间里只出现工资，不出现待回笼。
    expect(
      december.instances.where((i) => i.isReceivable),
      isEmpty,
    );
    expect(
      december.instances.where((i) => i.isExpectedIncome).map((i) => i.title),
      ['工资'],
    );

    // 放宽到 1 月才能看到那笔待回笼，且标成应收。
    final wider = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: DateTime(2027, 2, 1),
    );
    final receivable = wider.instances.firstWhere((i) => i.isReceivable);
    expect(receivable.title, '报销回款');
    expect(receivable.isExpectedIncome, isFalse);
    expect(receivable.cents, 100000);
  });

  test('SP-10 分配合计 = 攒钱留存 + 债务应还 + 预算下限', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 1, 12));
    await _seedPool(session, 2000000);
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 300000,
      anchorDate: DateTime(2026, 12, 1),
    );
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      kind: PlanKind.payable,
      title: '还小李小贷',
      amountCents: 200000,
      expectedAt: DateTime(2026, 12, 15),
      advanceId: await _payableBorrow(session),
      commitment: CommitmentKind.committed,
    );

    final view = session.spendingPlan(
      rangeStart: _dec1,
      rangeEnd: _dec31Exclusive,
    );

    // 预算按月滚进整个约束窗口，所以是月额度 × 期数，不止本期一份。
    expect(view.budgetCents, greaterThanOrEqualTo(300000));
    expect(view.budgetCents % 300000, 0);
    expect(view.debtRepaymentCents, 200000);
    expect(
      view.allocationCents,
      view.savingCents + view.debtRepaymentCents + view.budgetCents,
    );
  });
}

/// 建一张对外应付欠条，返回它的 id（给 SP-10 的待还期次挂上）。
///
/// 待还必须挂在一笔已到账的收入上：这笔钱算借入，账户余额保留。
Future<String> _payableBorrow(LedgerSession session) async {
  await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: 200000,
    flow: FlowKind.income,
    direction: Direction.inflow,
    occurredAt: DateTime(2026, 12, 2),
    counterparty: '小李',
    description: '小李先垫的货款已结给我',
  );
  await AdvanceUseCase(session: session).markPayable(
    txnId: session.view.txnsOf().last.id,
    externalParty: '小李',
  );
  return session.view.borrows.last.id;
}
