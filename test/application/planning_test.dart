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
    expect(session.view.txns, isEmpty);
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
    final txnId = session.view.txns.single.id;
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

    final forecast = session.forecast(DateTime(2026, 12, 1), DateTime(2027, 1, 1));
    expect(forecast.expectedTransferCents, 200000);
    expect(forecast.expectedExpenseCents, 0);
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
    final occurrence = session.planning.flows
        .firstWhere((flow) => flow.spec.expectedAt == DateTime(2026, 12, 10));
    expect(occurrence.spec.expectedWindow!.from, DateTime(2026, 12, 10));
    expect(occurrence.spec.expectedWindow!.to, DateTime(2026, 12, 14));

    await expectLater(
      usecase.createRecurring(
        kind: PlanKind.income,
        title: '错误',
        amountCents: 100,
        firstDueAt: DateTime(2026, 12, 10),
        recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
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
