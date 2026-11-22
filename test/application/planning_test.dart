import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('PU-01 创建个人计划不改实际账本，类别方向必须一致', () async {
    final (session, _) = await planningSession();
    final usecase = PlanningUseCase(session: session);
    await usecase.addFutureFlow(
      direction: PlanDirection.outflow,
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
        direction: PlanDirection.outflow,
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
      direction: PlanDirection.outflow,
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
      direction: PlanDirection.outflow,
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
}
