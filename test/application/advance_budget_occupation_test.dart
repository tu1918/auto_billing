import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/domain/model/budget_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';

import '../support/planning_test_support.dart';

Future<String> _createBudget(
  dynamic session, {
  String title = '差旅预算',
  int cents = 100000,
}) => createExpenseBudgetTree(
  session: session,
  title: title,
  period: PlanBudgetPeriod(
    start: DateTime(2026, 12, 1),
    end: DateTime(2026, 12, 31),
  ),
  totalCents: cents,
  ownCents: cents,
  items: const [],
);

BudgetEnvelope _envelope(dynamic session, String budgetId) {
  return (session.budgetNow.envelopes as List<BudgetEnvelope>)
      .singleWhere((envelope) => envelope.planId == budgetId);
}

void main() {
  test('垫付占用分配预算：原预算 − 垫付 = 实际预算，到账后按金额释放', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final budgetId = await _createBudget(session);

    var envelope = _envelope(session, budgetId);
    expect(envelope.effectiveAllocatedCents, 100000);
    expect(envelope.advanceOccupiedCents, 0);
    expect(envelope.actualBudgetCents, 100000);
    expect(envelope.spendableCents, 100000);

    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createReceivable(
      externalParty: '公司',
      amountCents: 30000,
      borrowedAt: DateTime(2026, 12, 10),
      reason: '出差',
      budgetId: budgetId,
    );

    envelope = _envelope(session, budgetId);
    expect(envelope.actualCents, 0, reason: '垫付是资产置换，不算支出');
    expect(envelope.advanceOccupiedCents, 30000);
    expect(envelope.advanceOccupations.single.borrowId, borrowId);
    expect(envelope.advanceOccupations.single.label, '公司');
    expect(envelope.effectiveAllocatedCents, 100000);
    expect(envelope.actualBudgetCents, 70000);
    expect(envelope.spendableCents, 70000);
    expect(envelope.spendableAvailableCents, 70000);

    await advances.settle(borrowId: borrowId, amountCents: 10000);
    envelope = _envelope(session, budgetId);
    expect(envelope.advanceOccupiedCents, 20000);
    expect(envelope.actualBudgetCents, 80000);
    expect(envelope.spendableCents, 80000);

    await advances.settle(borrowId: borrowId, amountCents: 20000);
    envelope = _envelope(session, budgetId);
    expect(envelope.advanceOccupiedCents, 0);
    expect(envelope.advanceOccupations, isEmpty);
    expect(envelope.actualBudgetCents, 100000);
    expect(envelope.spendableCents, 100000);
  });

  test('未关联预算的垫付不影响任何预算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final budgetId = await _createBudget(session);
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '公司',
      amountCents: 30000,
      borrowedAt: DateTime(2026, 12, 10),
    );
    final envelope = _envelope(session, budgetId);
    expect(envelope.advanceOccupiedCents, 0);
    expect(envelope.actualBudgetCents, 100000);
  });

  test('垫付发生日落在预算周期外时不占用本期预算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    final budgetId = await _createBudget(session);
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '公司',
      amountCents: 30000,
      borrowedAt: DateTime(2026, 11, 20),
      budgetId: budgetId,
    );
    final envelope = _envelope(session, budgetId);
    expect(envelope.advanceOccupiedCents, 0);
  });
}