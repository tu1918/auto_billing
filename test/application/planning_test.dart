import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('PU-01 创建个人计划不改实际账本，类别方向必须一致', () async {
    final (session, _) = await planningSession();
    final usecase = PlanningUseCase(session: session);
    await usecase.addFutureFlow(
      kind: PlanKind.expense,
      title: '保险',
      amountCents: 120000,
      expectedAt: DateTime(2026, 12, 20),
      categoryId: 'cat:expense.other',
    );
    expect(session.planning.flows.single.spec.title, '保险');
    expect(session.view.txnsOf(), isEmpty);
    expect(session.view.balancesCents, isEmpty);

    await expectLater(
      usecase.addFutureFlow(
        kind: PlanKind.expense,
        title: '错误',
        amountCents: 100,
        expectedAt: DateTime(2026, 12, 21),
        categoryId: 'cat:income.salary',
      ),
      throwsArgumentError,
    );
  });

  test('PU-01b 撤销跳过会把当前期次恢复到日期状态', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final usecase = PlanningUseCase(session: session);
    final ruleId = await usecase.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      firstDueAt: DateTime(2026, 12, 10),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
    );
    final salary = session.planning.flows.singleWhere(
      (flow) =>
          flow.spec.sourceRuleId == ruleId &&
          flow.spec.expectedAt == DateTime(2026, 12, 10),
    );

    await expectLater(
      usecase.undoSkipFutureFlow(salary.spec.id),
      throwsArgumentError,
    );
    await usecase.skipFutureFlow(salary.spec.id);
    expect(
      session.planning.flows
          .singleWhere((flow) => flow.spec.id == salary.spec.id)
          .state,
      FutureFlowState.skipped,
    );

    await usecase.undoSkipFutureFlow(salary.spec.id);

    expect(
      session.planning.flows
          .singleWhere((flow) => flow.spec.id == salary.spec.id)
          .state,
      FutureFlowState.overdue,
    );
    expect(session.view.txnsOf(), isEmpty);
  });

  test('PU-02 周期创建、修订和停止', () async {
    final (session, clock) = await planningSession();
    final usecase = PlanningUseCase(session: session);
    final id = await usecase.createRecurring(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 500000,
      firstDueAt: DateTime(2026, 12, 5),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
    );
    expect(session.planning.ruleById(id), isNotNull);
    clock.value = DateTime(2026, 12, 10);
    await usecase.reviseRecurring(
      ruleId: id,
      effectiveFrom: DateTime(2027, 1, 1),
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 550000,
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
    );
    final january = session.planning.flows.singleWhere(
      (flow) => flow.spec.expectedAt == DateTime(2027, 1, 5),
    );
    expect(january.spec.amount.expectedCents, 550000);

    await usecase.stopRecurring(id, effectiveFrom: DateTime(2027, 2, 1));
    expect(
      session.planning.flows.any(
        (flow) => flow.spec.expectedAt == DateTime(2027, 2, 5),
      ),
      isFalse,
    );
  });

  test('PU-03 结算金额不能超过真实流水', () async {
    final (session, _) = await planningSessionWithExpense(520000);
    final usecase = PlanningUseCase(session: session);
    final flowId = session.planning.flows.single.spec.id;
    final txnId = session.view.txnsOf().single.id;
    await expectLater(
      usecase.linkSettlement(
        futureFlowId: flowId,
        txnId: txnId,
        amountCents: 520001,
      ),
      throwsArgumentError,
    );
    await usecase.linkSettlement(
      futureFlowId: flowId,
      txnId: txnId,
      amountCents: 520000,
    );
    expect(session.planning.flows.single.state, FutureFlowState.settled);
    expect(session.planning.flows.single.settledCents, 520000);
  });

  test('PU-04 周期转移计划可建，预测两腿落账户、不进支出', () async {
    final (session, _) = await planningSession();
    final add = AddTxnUseCase(session: session);
    await add.call(
      accountHint: '零钱',
      amountCents: 1000000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 1),
      counterparty: '',
      description: 'seed',
    );
    await add.call(
      accountHint: '基金',
      amountCents: 1000000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 1),
      counterparty: '',
      description: 'seed',
    );
    final usecase = PlanningUseCase(session: session);
    final ruleId = await usecase.createRecurring(
      kind: PlanKind.transfer,
      title: '定投',
      amountCents: 200000,
      firstDueAt: DateTime(2026, 12, 12),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      fromAccountId: 'acct:零钱',
      toAccountId: 'acct:基金',
    );
    final spec = session.planning.flows
        .firstWhere((flow) => flow.spec.sourceRuleId == ruleId)
        .spec;
    expect(spec.kind, PlanKind.transfer);
    expect(spec.fromAccountId, 'acct:零钱');
    expect(spec.toAccountId, 'acct:基金');

    // 同一账户不能既转出又转入。
    await expectLater(
      usecase.addFutureFlow(
        kind: PlanKind.transfer,
        title: '错误',
        amountCents: 100,
        fromAccountId: 'acct:零钱',
        toAccountId: 'acct:零钱',
      ),
      throwsArgumentError,
    );

    final forecast = session.forecast(
      DateTime(2026, 12, 1),
      DateTime(2027, 1, 1),
    );
    expect(forecast.expectedTransferCents, 200000);
    expect(forecast.expectedExpenseCents, 0);
  });

  test('PU-07 房贷月供：关联扣款写还款 op，流水只计利息', () async {
    final (session, _) = await planningSession();
    // 应付欠条：房贷 62 万。
    await session.run((tx) async {
      tx.append(
        (id, now) => Borrowed(
          id: 'borrow:mortgage',
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: null,
          toAccountId: null,
          amountCents: 62000000,
          dueAt: DateTime(2051, 12, 15),
          reason: '房贷',
          advanceKind: AdvanceKind.debt,
          externalParty: '银行',
        ),
      );
    });
    final add = AddTxnUseCase(session: session);
    await add.call(
      accountHint: '零钱',
      amountCents: 10000000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 1),
      counterparty: '',
      description: 'seed',
    );
    // 真实扣款：12 月 15 日扣 6800。
    await add.call(
      accountHint: '零钱',
      amountCents: 680000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15),
      counterparty: '银行',
      description: '房贷扣款',
    );
    final txnId = session.view.txnsOf()
        .lastWhere((item) => item.direction == Direction.outflow)
        .id;
    final usecase = PlanningUseCase(session: session);
    final flowId = await usecase.addFutureFlow(
      kind: PlanKind.payable,
      title: '房贷月供',
      amountCents: 680000,
      expectedAt: DateTime(2026, 12, 15),
      accountId: 'acct:零钱',
      advanceId: 'borrow:mortgage',
      principalCents: 380000,
    );

    // 必须整期关联，部分归还走往来页的记还款。
    await expectLater(
      usecase.linkSettlement(
        futureFlowId: flowId,
        txnId: txnId,
        amountCents: 100000,
      ),
      throwsArgumentError,
    );

    // 整期关联：同一个事务写期次关联和 BorrowRepaid。
    await usecase.linkSettlement(
      futureFlowId: flowId,
      txnId: txnId,
      amountCents: 680000,
    );
    final repayment = session.evidence.decisions
        .whereType<BorrowRepaid>()
        .single;
    expect(repayment.borrowId, 'borrow:mortgage');
    // 还款金额取每期本金。
    expect(repayment.amountCents, 380000);
    expect(repayment.txnId, txnId);

    // 欠条未结金额减少本金部分。
    final borrow = session.view.borrows.single;
    expect(borrow.outstandingCents, 62000000 - 380000);
    // 本金 3800 是债务结算，利息 3000 才是当期支出。
    final debit = session.view.txnsOf().firstWhere((item) => item.id == txnId);
    expect(debit.advanceRole, AdvanceRole.settlement);
    expect(debit.effects.economicExpenseCents, 300000);
    expect(debit.effects.cashExpenseCents, 300000);
    expect(debit.effects.debtSettlementOutCents, 380000);

    // 往来归还的关联不能解除。
    await expectLater(
      usecase.unlinkSettlement(futureFlowId: flowId, txnId: txnId),
      throwsArgumentError,
    );
  });

  test('PU-08 挪了小荷包之后分期补回，补完结清', () async {
    final (session, _) = await planningSession();
    final add = AddTxnUseCase(session: session);
    await add.call(
      accountHint: '应急金',
      amountCents: 2000000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 1),
      counterparty: '',
      description: 'seed',
    );
    await add.call(
      accountHint: '小荷包',
      amountCents: 2000000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 1),
      counterparty: '',
      description: 'seed',
    );
    // 内部欠条：应急金挪去小荷包 1 万，待补回。
    await session.run((tx) async {
      tx.append(
        (id, now) => Borrowed(
          id: 'borrow:pouch',
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: 'acct:应急金',
          toAccountId: 'acct:小荷包',
          amountCents: 1000000,
          reason: '挪到小荷包',
          advanceKind: AdvanceKind.internalTransfer,
        ),
      );
    });
    // 一笔真实的补回转移：小荷包 → 应急金 2000。
    await add.call(
      accountHint: '应急金',
      amountCents: 200000,
      flow: FlowKind.transfer,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 1),
      counterparty: '',
      description: '补回',
      transferFromAccountHint: '小荷包',
      transferToAccountHint: '应急金',
      transferAmountCents: 200000,
    );
    final leg = session.view.txnsOf().firstWhere(
      (item) =>
          item.direction == Direction.inflow && item.flow == FlowKind.transfer,
    );
    final usecase = PlanningUseCase(session: session);
    // 分期补回是一条挂了内部欠条的转移规则。
    await usecase.createRecurring(
      kind: PlanKind.transfer,
      title: '补回小荷包',
      amountCents: 200000,
      firstDueAt: DateTime(2026, 12, 1),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      fromAccountId: 'acct:小荷包',
      toAccountId: 'acct:应急金',
      advanceId: 'borrow:pouch',
    );
    final occurrence = session.planning.flows.firstWhere(
      (flow) => flow.spec.expectedAt == DateTime(2026, 12, 1),
    );

    await usecase.linkSettlement(
      futureFlowId: occurrence.spec.id,
      txnId: leg.id,
      amountCents: 200000,
    );

    // 关联时同样写 BorrowRepaid，欠条减少补回金额。
    final repayment = session.evidence.decisions
        .whereType<BorrowRepaid>()
        .single;
    expect(repayment.borrowId, 'borrow:pouch');
    expect(repayment.amountCents, 200000);
    expect(session.view.borrows.single.outstandingCents, 800000);
    // 补回腿挂上欠条，收支口径不变：转移不进收支。
    final legAfter = session.view.txnsOf().firstWhere((item) => item.id == leg.id);
    expect(legAfter.advanceId, 'borrow:pouch');
    expect(legAfter.effects.economicExpenseCents, 0);
    expect(legAfter.effects.economicIncomeCents, 0);
  });

  test('PU-09 家人垫付：支出进报表，还钱不计支出', () async {
    final (session, _) = await planningSession();
    await session.run((tx) async {
      tx.append(
        (id, now) => AccountClaimed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: 'acct:家人垫付',
          name: '家人垫付',
          type: AccountType.othersAdvance,
          openingBalanceCents: 0,
        ),
      );
    });
    final add = AddTxnUseCase(session: session);
    await add.call(
      accountHint: '零钱',
      amountCents: 300000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 1),
      counterparty: '',
      description: 'seed',
    );
    // 学费 3000 记在他人垫付账户：支出进报表，账户欠款增加。
    final tuition = await add.call(
      accountHint: '家人垫付',
      amountCents: 300000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 23),
      counterparty: '学校',
      description: '学费',
    );
    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:家人垫付',
    );
    expect(account.isLiability, isTrue);
    expect(session.view.balancesCents['acct:家人垫付'], -300000);
    // 还钱是一笔资金转移：不计支出，欠款清零。
    await add.call(
      accountHint: '零钱',
      amountCents: 300000,
      flow: FlowKind.transfer,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 25),
      counterparty: '',
      description: '还垫付',
      transferFromAccountHint: '零钱',
      transferToAccountHint: '家人垫付',
      transferAmountCents: 300000,
    );
    expect(session.view.balancesCents['acct:家人垫付'], 0);
    final repayLeg = session.view.txnsOf().firstWhere(
      (item) =>
          item.direction == Direction.inflow && item.accountId == 'acct:家人垫付',
    );
    expect(repayLeg.effects.economicExpenseCents, 0);
    expect(repayLeg.effects.economicIncomeCents, 0);
    expect(tuition, isNotNull);
  });

  test('PU-06 周期规则带浮动天数，期次带范围', () async {
    final (session, _) = await planningSession();
    final usecase = PlanningUseCase(session: session);
    final ruleId = await usecase.createRecurring(
      kind: PlanKind.income,
      title: '工资',
      amountCents: 1000000,
      firstDueAt: DateTime(2026, 12, 10),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      windowDays: 3,
    );
    expect(session.planning.ruleById(ruleId), isNotNull);
    final occurrence = session.planning.flows.firstWhere(
      (flow) => flow.spec.expectedAt == DateTime(2026, 12, 10),
    );
    expect(occurrence.spec.expectedWindow!.from, DateTime(2026, 12, 10));
    expect(occurrence.spec.expectedWindow!.to, DateTime(2026, 12, 14));

    await expectLater(
      usecase.createRecurring(
        kind: PlanKind.income,
        title: '错误',
        amountCents: 100,
        firstDueAt: DateTime(2026, 12, 10),
        recurrence: const RecurrenceSpec(
          interval: 1,
          unit: RecurrenceUnit.month,
        ),
        windowDays: -1,
      ),
      throwsArgumentError,
    );
  });

  test('PU-05 归还计划必须挂有效且方向匹配的欠条', () async {
    final (session, _) = await planningSession();
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 1000000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 1),
      counterparty: '',
      description: 'seed',
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => Borrowed(
          id: 'borrow:debt',
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: null,
          toAccountId: null,
          amountCents: 500000,
          dueAt: DateTime(2027, 1, 1),
          reason: '借款',
          advanceKind: AdvanceKind.debt,
          externalParty: '朋友',
        ),
      );
    });
    final usecase = PlanningUseCase(session: session);

    await usecase.addFutureFlow(
      kind: PlanKind.payable,
      title: '还朋友',
      amountCents: 100000,
      expectedAt: DateTime(2026, 12, 20),
      accountId: 'acct:零钱',
      advanceId: 'borrow:debt',
    );
    final flow = session.planning.flows.single;
    expect(flow.spec.kind, PlanKind.payable);
    expect(flow.spec.advanceId, 'borrow:debt');

    // 应收不能挂应付欠条。
    await expectLater(
      usecase.addFutureFlow(
        kind: PlanKind.receivable,
        title: '错误',
        amountCents: 100000,
        expectedAt: DateTime(2026, 12, 21),
        advanceId: 'borrow:debt',
      ),
      throwsArgumentError,
    );
    // 没挂欠条。
    await expectLater(
      usecase.addFutureFlow(
        kind: PlanKind.payable,
        title: '错误',
        amountCents: 100000,
        expectedAt: DateTime(2026, 12, 22),
        advanceId: null,
      ),
      throwsArgumentError,
    );
    // 欠条不存在。
    await expectLater(
      usecase.addFutureFlow(
        kind: PlanKind.payable,
        title: '错误',
        amountCents: 100000,
        expectedAt: DateTime(2026, 12, 23),
        advanceId: 'borrow:none',
      ),
      throwsArgumentError,
    );
    // 每期本金不能超过期次金额。
    await expectLater(
      usecase.addFutureFlow(
        kind: PlanKind.payable,
        title: '错误',
        amountCents: 100000,
        expectedAt: DateTime(2026, 12, 24),
        advanceId: 'borrow:debt',
        principalCents: 100001,
      ),
      throwsArgumentError,
    );
  });
}
