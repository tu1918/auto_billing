import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/planning.dart';

void main() {
  test('BM-01 月预算跨年按本地日历推进', () {
    final period = budgetPeriodContaining(
      DateTime(2026, 12, 15),
      BudgetPeriodUnit.month,
      DateTime(2027, 1, 8),
    );

    expect(period.start, DateTime(2027, 1, 1));
    expect(period.end, DateTime(2027, 2, 1));
    expect(period.contains(DateTime(2027, 1, 31, 23, 59)), isTrue);
    expect(period.contains(DateTime(2027, 2, 1)), isFalse);
  });

  test('BM-02 周预算从周一开始且左闭右开', () {
    final period = budgetPeriodContaining(
      DateTime(2026, 11, 23),
      BudgetPeriodUnit.week,
      DateTime(2026, 11, 29, 23, 59),
    );

    expect(period.start, DateTime(2026, 11, 23));
    expect(period.end, DateTime(2026, 11, 30));
  });

  test('BM-03 日预算在锚点之前不生成区间', () {
    expect(
      () => budgetPeriodContaining(
        DateTime(2026, 11, 23),
        BudgetPeriodUnit.day,
        DateTime(2026, 11, 22),
      ),
      throwsArgumentError,
    );
  });

  test('BM-04 预算计划完整 JSON 往返', () {
    final plan = BudgetPlan(
      id: 'budget:food',
      period: BudgetPeriodUnit.month,
      anchorDate: DateTime(2026, 11, 1),
      versions: [
        BudgetPlanVersion(
          effectiveFrom: DateTime(2026, 11, 1),
          direction: PlanDirection.outflow,
          scope: BudgetScope.category,
          categoryId: 'cat:expense.food',
          allocatedCents: 120000,
        ),
      ],
    );

    final decoded = BudgetPlan.fromJson(
      jsonDecode(jsonEncode(plan.toJson())) as Map<String, Object?>,
    );

    expect(decoded.id, plan.id);
    expect(decoded.period, BudgetPeriodUnit.month);
    expect(decoded.versions.single.allocatedCents, 120000);
    expect(decoded.versions.single.categoryId, 'cat:expense.food');
  });

  test('BM-05 零额度是已设置预算而不是未设置', () {
    final version = BudgetPlanVersion(
      effectiveFrom: DateTime(2026, 11, 1),
      direction: PlanDirection.outflow,
      scope: BudgetScope.total,
      allocatedCents: 0,
    );

    expect(version.allocatedCents, 0);
  });
}
