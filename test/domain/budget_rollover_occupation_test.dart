import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  // 建一个 11 月起、月周期、carryBalance 的支出预算，并垫付一笔关联它的欠条。
  Future<(dynamic session, PlanningTestClock clock, String budgetId, String borrowId)>
      seed() async {
    final (session, clock) = await planningSession(
      now: DateTime(2026, 11, 22, 12),
    );
    final budgetId = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 100000,
      anchorDate: DateTime(2026, 11, 1),
      rolloverPolicy: BudgetRolloverPolicy.carryBalance,
    );
    final borrowId = await AdvanceUseCase(session: session).createReceivable(
      externalParty: '公司',
      amountCents: 30000,
      borrowedAt: DateTime(2026, 11, 10),
      reason: '出差',
      budgetId: budgetId,
    );
    return (session, clock, budgetId, borrowId);
  }

  test('结转时垫付占用从剩余额度里扣除，不随结转重复计入', () async {
    final (session, clock, _, _) = await seed();

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    // 100000 − 0(实际) − 30000(垫付占用) = 70000。
    expect(envelope.carriedCents, 70000);
    expect(envelope.effectiveAllocatedCents, 170000);
    // 垫付发生在 11 月，12 月本身不占用额度。
    expect(envelope.advanceOccupiedCents, 0);
    expect(envelope.availableCents, 170000);
  });

  test('垫付当月到账：占用释放，结转不再扣除', () async {
    final (session, clock, _, borrowId) = await seed();
    await AdvanceUseCase(session: session).settle(
      borrowId: borrowId,
      amountCents: 30000,
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.carriedCents, 100000);
    expect(envelope.effectiveAllocatedCents, 200000);
  });

  test('跨期到账：12 月到账前仍扣除占用，到账后释放', () async {
    final (session, clock, _, borrowId) = await seed();

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();
    expect(session.budgetNow.envelopes.single.carriedCents, 70000);

    await AdvanceUseCase(session: session).settle(
      borrowId: borrowId,
      amountCents: 30000,
    );
    await session.reload();
    expect(session.budgetNow.envelopes.single.carriedCents, 100000);
  });

  test('未关联预算的垫付不影响结转', () async {
    final (session, clock, _, _) = await seed();
    // 再垫一笔不关联任何预算的欠条，不应进入结转扣除。
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '朋友',
      amountCents: 50000,
      borrowedAt: DateTime(2026, 11, 12),
    );

    clock.value = DateTime(2026, 12, 2, 12);
    await session.reload();

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.carriedCents, 70000);
  });
}
