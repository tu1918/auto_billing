import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/write_off.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/repayment_method.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final _t0 = DateTime(2026, 12, 14, 10, 30);

final class _Clock implements Clock {
  _Clock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class _IdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'wo-${_next++}';
}

Future<(LedgerSession, _Clock)> _session() async {
  final clock = _Clock(_t0);
  final session = LedgerSession(
    store: MemoryStore(),
    clock: clock,
    idGen: _IdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:零钱',
    name: '零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 100000,
  );
  return (session, clock);
}

Future<String> _addTxn(
  LedgerSession session, {
  required int amountCents,
  bool income = false,
  String accountHint = '零钱',
  DateTime? occurredAt,
}) async {
  final id = await AddTxnUseCase(session: session).call(
    accountHint: accountHint,
    amountCents: amountCents,
    flow: income ? FlowKind.income : FlowKind.expense,
    direction: income ? Direction.inflow : Direction.outflow,
    occurredAt: occurredAt ?? _t0.add(const Duration(minutes: 1)),
    counterparty: income ? '付款方' : '商户',
    description: income ? '收款' : '消费',
  );
  return 'manual:$id';
}

void main() {
  test('待收只列对外待收，待还列未结的信贷产品与对外借入', () async {
    final (session, _) = await _session();
    final advances = AdvanceUseCase(session: session);
    await advances.createReceivable(externalParty: '小王', amountCents: 30000);
    await advances.createPayable(externalParty: '小李', amountCents: 50000);

    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final charge = await _addTxn(session, amountCents: 12000);
    await plans.assignExpense(txnId: charge, profileId: huabeiRepaymentPlanId);

    final receivables = writeOffTargets(
      session,
      direction: WriteOffDirection.receivable,
    );
    expect(receivables.map((target) => target.title), ['小王']);
    expect(receivables.single.outstandingCents, 30000);
    expect(receivables.single.methods, [RepaymentMethod.partial]);

    final payables = writeOffTargets(
      session,
      direction: WriteOffDirection.payable,
    );
    expect(payables.map((target) => target.title), ['花呗', '小李']);
    final product = payables.first as WriteOffCreditProductTarget;
    expect(product.outstandingCents, 12000);
    expect(product.openOccurrences, 1);
    expect(product.methods, [RepaymentMethod.partial]);
    final borrow = payables.last;
    expect(borrow.outstandingCents, 50000);
    expect(borrow.methods, [
      RepaymentMethod.partial,
      RepaymentMethod.installment,
    ]);
  });

  test('收入核销待收按未收余额封顶，超出部分仍算收入', () async {
    final (session, _) = await _session();
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 1200,
    );
    final incomeId = await _addTxn(session, amountCents: 2000, income: true);
    final target = writeOffTargets(
      session,
      direction: WriteOffDirection.receivable,
    ).single;

    await applyTxnWriteOff(
      session: session,
      txnId: incomeId,
      target: target,
      amountCents: 2000,
    );

    final borrow = session.view.borrows.single;
    expect(borrow.id, borrowId);
    expect(borrow.isSettled, isTrue);
    expect(borrow.repaidCents, 1200);
    final txn = session.view.txnsOf().singleWhere(
      (item) => item.id == incomeId,
    );
    expect(txn.advanceRole, AdvanceRole.settlement);
    expect(txn.advanceId, borrowId);
    expect(session.view.incomeCents(DateTime(2026, 12)), 800);
  });

  test('支出核销待还记部分还款，超出未结金额直接拒绝', () async {
    final (session, _) = await _session();
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createPayable(
      externalParty: '小李',
      amountCents: 5000,
    );
    final txnId = await _addTxn(session, amountCents: 2000);
    final target = writeOffTargets(
      session,
      direction: WriteOffDirection.payable,
    ).single;

    await applyTxnWriteOff(
      session: session,
      txnId: txnId,
      target: target,
      amountCents: 2000,
    );

    expect(session.view.borrows.single.id, borrowId);
    expect(session.view.borrows.single.outstandingCents, 3000);
    final txn = session.view.txnsOf().singleWhere((item) => item.id == txnId);
    expect(txn.advanceRole, AdvanceRole.settlement);
    expect(session.view.expenseCents(DateTime(2026, 12)), 0);

    final secondId = await _addTxn(
      session,
      amountCents: 4000,
      occurredAt: _t0.add(const Duration(minutes: 2)),
    );
    await expectLater(
      applyTxnWriteOff(
        session: session,
        txnId: secondId,
        target: target,
        amountCents: 4000,
      ),
      throwsArgumentError,
    );
    expect(session.view.borrows.single.outstandingCents, 3000);
  });

  test('支出核销信贷产品：流水改成资金转移并冲减计划期次', () async {
    final (session, _) = await _session();
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final charge = await _addTxn(session, amountCents: 12000);
    await plans.assignExpense(txnId: charge, profileId: huabeiRepaymentPlanId);

    final repayment = await _addTxn(
      session,
      amountCents: 5000,
      occurredAt: _t0.add(const Duration(minutes: 5)),
    );
    final target = writeOffTargets(
      session,
      direction: WriteOffDirection.payable,
    ).first;
    expect(target, isA<WriteOffCreditProductTarget>());
    expect(target.outstandingCents, 12000);

    await applyTxnWriteOff(
      session: session,
      txnId: repayment,
      target: target,
      amountCents: 5000,
    );

    final txn = session.view.txnsOf().singleWhere(
      (item) => item.id == repayment,
    );
    expect(txn.flow, FlowKind.transfer);
    expect(txn.advanceId, isNull);
    final occurrence = session.smartRepaymentPlans.occurrences.single;
    expect(occurrence.totalCents, 12000);
    expect(occurrence.paidCents, 5000);
    expect(occurrence.remainingCents, 7000);
    expect(session.view.balancesCents[huabeiPlanAccountId], -7000);
    // 还款本金不计入个人支出：还款前后支出都只保留最初那笔 12000 消费。
    expect(session.view.expenseCents(DateTime(2026, 12)), 12000);
  });
  test('计划期次可以作为核销对象：收入核销写计划结算并封顶到未结金额', () async {
    final (session, _) = await _session();
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '工资',
        direction: PlanBudgetDirection.inflow,
        amountCents: 1000000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 2, 1),
      ),
    );
    final incomeId = await _addTxn(
      session,
      amountCents: 1200000,
      income: true,
      occurredAt: _t0.add(const Duration(minutes: 3)),
    );

    final targets = writeOffTargets(
      session,
      direction: WriteOffDirection.receivable,
    );
    // 12 月这一期进行中、1 月那期是最近的未开始期次；更远的未开始期次不列。
    expect(targets, hasLength(2));
    final first = targets.first as WriteOffPlanTarget;
    expect(first.title, '工资');
    expect(first.outstandingCents, 1000000);
    expect(first.node.period.start, DateTime(2026, 12, 1));
    expect(first.isRecurring, isTrue);
    expect(first.methods, [RepaymentMethod.partial]);
    final next = targets.last as WriteOffPlanTarget;
    expect(next.node.period.start, DateTime(2027, 1, 1));

    await applyTxnWriteOff(
      session: session,
      txnId: incomeId,
      target: first,
      amountCents: 1200000,
    );
    // 待收按未结金额封顶，多出来的钱仍留在收入流水里，不改收支与余额。
    expect(
      session.projectionQueries.effectiveReceivedCentsOf(first.node.id),
      1000000,
    );
    final txn = session.view.txnsOf().singleWhere(
      (item) => item.id == incomeId,
    );
    expect(txn.flow, FlowKind.income);
    expect(txn.amountCents, 1200000);
    expect(session.view.incomeCents(DateTime(2026, 12)), 1200000);
    // 已结清的期次不再作为核销对象列出来。
    final remaining = writeOffTargets(
      session,
      direction: WriteOffDirection.receivable,
    );
    expect(remaining, hasLength(1));
    expect(
      (remaining.single as WriteOffPlanTarget).node.period.start,
      DateTime(2027, 1, 1),
    );
  });

  test('支出核销到周期期次：写计划结算，超出未结金额直接拒绝', () async {
    final (session, _) = await _session();
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2026, 12, 31),
      ),
    );
    final expenseId = await _addTxn(
      session,
      amountCents: 100000,
      occurredAt: _t0.add(const Duration(minutes: 4)),
    );
    final target =
        writeOffTargets(session, direction: WriteOffDirection.payable).single
            as WriteOffPlanTarget;
    expect(target.title, '房租');
    expect(target.outstandingCents, 300000);

    await applyTxnWriteOff(
      session: session,
      txnId: expenseId,
      target: target,
      amountCents: 100000,
    );
    expect(
      session.projectionQueries.effectivePaidCentsOf(target.node.id),
      100000,
    );
    final left = writeOffTargets(
      session,
      direction: WriteOffDirection.payable,
    ).single;
    expect(left.outstandingCents, 200000);

    final over = await _addTxn(
      session,
      amountCents: 250000,
      occurredAt: _t0.add(const Duration(minutes: 5)),
    );
    await expectLater(
      applyTxnWriteOff(
        session: session,
        txnId: over,
        target: left,
        amountCents: 250000,
      ),
      throwsArgumentError,
    );
    expect(
      session.projectionQueries.effectivePaidCentsOf(target.node.id),
      100000,
    );
  });
}
