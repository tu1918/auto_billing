import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/budget_transfer.dart';
import 'package:flowledger/domain/derive_budget.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_transfer.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('BT-01 extractBudgetTransfers 空 evidence 返回空视图', () {
    final view = extractBudgetTransfers(Evidence.empty());
    expect(view.transfers, isEmpty);
    expect(view.openBorrows, isEmpty);
  });

  test('BT-02 调拨调整目标与源池的本期额度', () async {
    final (session, clock) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final foodPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    final transportPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 30000,
      categoryId: 'cat:expense.transport',
      anchorDate: DateTime(2026, 11, 1),
    );

    final transferCase = BudgetTransferUseCase(session: session);
    await transferCase.add(
      fromBudgetId: transportPlanId,
      toBudgetId: foodPlanId,
      amountCents: 10000,
      occurredAt: DateTime(2026, 11, 15),
      semantics: BudgetTransferSemantics.transfer,
    );

    final envelopes = session.budgetNow.envelopes;
    final food = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.food');
    final fun = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.transport');
    expect(food.effectiveAllocatedCents, 90000);
    expect(fun.effectiveAllocatedCents, 20000);
    expect(clock.value.month, 11);
  });

  test('BT-03 borrow 结清后额度回到原状并留下 settled 记录', () async {
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final foodPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    final transportPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 30000,
      categoryId: 'cat:expense.transport',
      anchorDate: DateTime(2026, 11, 1),
    );

    final transferCase = BudgetTransferUseCase(session: session);
    final borrowId = await transferCase.add(
      fromBudgetId: transportPlanId,
      toBudgetId: foodPlanId,
      amountCents: 10000,
      occurredAt: DateTime(2026, 11, 15),
      semantics: BudgetTransferSemantics.borrow,
    );

    var view = session.budgetTransfers;
    expect(view.openBorrows.single.id, borrowId);

    var envelopes = session.budgetNow.envelopes;
    var food = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.food');
    var fun = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.transport');
    expect(food.effectiveAllocatedCents, 90000);
    expect(fun.effectiveAllocatedCents, 20000);

    await transferCase.settle(
      transferId: borrowId,
      occurredAt: DateTime(2026, 11, 25),
    );

    view = session.budgetTransfers;
    expect(view.openBorrows, isEmpty);
    final original = view.byId(borrowId);
    expect(original?.status, BudgetTransferStatus.settled);
    expect(original?.settledByTransferId, isNotNull);

    // 反向转移也影响额度，两边回到原状。
    envelopes = session.budgetNow.envelopes;
    food = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.food');
    fun = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.transport');
    expect(food.effectiveAllocatedCents, 80000);
    expect(fun.effectiveAllocatedCents, 30000);
  });

  test('BT-04 borrow 豁免后不再记 open，额度仍保留在目标池', () async {
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final foodPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 30000,
      categoryId: 'cat:expense.transport',
      anchorDate: DateTime(2026, 11, 1),
    );

    final transferCase = BudgetTransferUseCase(session: session);
    final borrowId = await transferCase.add(
      fromBudgetId: 'some-source-plan',
      toBudgetId: foodPlanId,
      amountCents: 10000,
      occurredAt: DateTime(2026, 11, 15),
      semantics: BudgetTransferSemantics.borrow,
    );

    await transferCase.forgive(borrowId);

    final view = session.budgetTransfers;
    expect(view.openBorrows, isEmpty);
    expect(view.byId(borrowId)?.status, BudgetTransferStatus.forgiven);

    final envelopes = session.budgetNow.envelopes;
    final food = envelopes.firstWhere((e) => e.categoryId == 'cat:expense.food');
    expect(food.effectiveAllocatedCents, 90000);
  });

  test('BT-05 结清 open 之外的状态或 transfer 会报错', () async {
    final (session, _) = await planningSession();
    final transferCase = BudgetTransferUseCase(session: session);
    final transferId = await transferCase.add(
      fromBudgetId: 'a',
      toBudgetId: 'b',
      amountCents: 1000,
      occurredAt: DateTime(2026, 11, 15),
      semantics: BudgetTransferSemantics.transfer,
    );
    expect(
      () => transferCase.settle(
        transferId: transferId,
        occurredAt: DateTime(2026, 11, 20),
      ),
      throwsArgumentError,
    );
    expect(
      () => transferCase.forgive(transferId),
      throwsArgumentError,
    );
  });

  test('BT-06 调拨只影响所在周期', () async {
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final foodPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );

    final transferCase = BudgetTransferUseCase(session: session);
    await transferCase.add(
      fromBudgetId: 'some-source-plan',
      toBudgetId: foodPlanId,
      amountCents: 10000,
      occurredAt: DateTime(2026, 11, 15),
      semantics: BudgetTransferSemantics.transfer,
    );

    // 下月周期不受本次调拨影响。
    final view = session.budgetForRange(
      DateTime(2026, 12, 1),
      DateTime(2027, 1, 1),
    );
    final nextMonth = view.envelopes
        .where((envelope) => envelope.categoryId == 'cat:expense.food')
        .toList();
    for (final envelope in nextMonth) {
      expect(envelope.periodStart.month, 12);
      expect(envelope.effectiveAllocatedCents, 80000);
    }
  });

  test('BT-07 BudgetTransferOp JSON 往返', () {
    final added = BudgetTransferAdded(
      id: 'op-1',
      deviceId: 'dev',
      recordedAt: DateTime(2026, 11, 15, 10),
      transferId: 'bt-1',
      fromBudgetId: 'cat:expense.transport',
      toBudgetId: 'cat:expense.food',
      amountCents: 10000,
      occurredAt: DateTime(2026, 11, 15, 9),
      semantics: BudgetTransferSemantics.borrow,
      note: '临时挪用',
    );
    final encoded = added.toJson();
    final decoded = Op.fromJson(encoded) as BudgetTransferAdded;
    expect(decoded.transferId, 'bt-1');
    expect(decoded.semantics, BudgetTransferSemantics.borrow);
    expect(decoded.note, '临时挪用');

    final settled = BudgetTransferSettled(
      id: 'op-2',
      deviceId: 'dev',
      recordedAt: DateTime(2026, 11, 25, 10),
      transferId: 'bt-1',
      viaTransferId: 'bt-2',
    );
    final settledDecoded = Op.fromJson(settled.toJson()) as BudgetTransferSettled;
    expect(settledDecoded.viaTransferId, 'bt-2');

    final forgiven = BudgetTransferForgiven(
      id: 'op-3',
      deviceId: 'dev',
      recordedAt: DateTime(2026, 11, 25, 11),
      transferId: 'bt-1',
    );
    final forgivenDecoded =
        Op.fromJson(forgiven.toJson()) as BudgetTransferForgiven;
    expect(forgivenDecoded.transferId, 'bt-1');
  });

  test('BT-08 AddTxnUseCase + 调拨共同影响实际可用', () async {
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final foodPlanId = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 80000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 20000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
      categoryId: 'cat:expense.food.lunch',
      description: '午餐',
    );

    await BudgetTransferUseCase(session: session).add(
      fromBudgetId: 'some-source-plan',
      toBudgetId: foodPlanId,
      amountCents: 10000,
      occurredAt: DateTime(2026, 11, 12),
      semantics: BudgetTransferSemantics.transfer,
    );

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.actualCents, 20000);
    expect(envelope.effectiveAllocatedCents, 90000);
    expect(envelope.availableCents, 70000);
  });
}
