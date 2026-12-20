import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';

import '../support/planning_test_support.dart';

void main() {
  test('BU-01 创建类目预算并归一化到周期起点', () async {
    final (session, _) = await planningSession();
    final id = await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.category,
      allocatedCents: 120000,
      categoryId: 'cat:expense.food',
      anchorDate: DateTime(2026, 11, 10),
    );

    final op = session.evidence.decisions.whereType<BudgetPlanCreated>().single;
    expect(op.planId, id);
    expect(op.version.effectiveFrom, DateTime(2026, 11, 1));
    expect(op.version.categoryId, 'cat:expense.food');
    expect(session.view.txnsOf(), isEmpty);
  });

  test('BU-02 类目方向不一致时拒绝创建', () async {
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);

    await expectLater(
      usecase.create(
        direction: PlanDirection.inflow,
        period: BudgetPeriodUnit.month,
        scope: BudgetScope.category,
        allocatedCents: 120000,
        categoryId: 'cat:expense.food',
      ),
      throwsArgumentError,
    );
    expect(session.evidence.decisions, isEmpty);
  });

  test('BU-03 修订追加新版本，关闭追加关闭 op', () async {
    final (session, _) = await planningSession();
    final usecase = BudgetUseCase(session: session);
    final id = await usecase.create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 500000,
      anchorDate: DateTime(2026, 11, 1),
    );

    await usecase.revise(
      planId: id,
      effectiveFrom: DateTime(2026, 12, 1),
      allocatedCents: 550000,
    );
    await usecase.close(id, effectiveFrom: DateTime(2027, 1, 1));

    expect(
      session.evidence.decisions.whereType<BudgetPlanRevised>().single.planId,
      id,
    );
    expect(
      session.evidence.decisions.whereType<BudgetPlanClosed>().single.planId,
      id,
    );
  });
}
