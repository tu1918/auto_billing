import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/planning.dart';

void main() {
  budgetPaceModelTests();
  test('BM-01 月预算跨年按本地日历推进', () {
    // 存量预设月预算的锚点在创建时已归一化为 1 号。
    final period = budgetPeriodContaining(
      DateTime(2026, 12, 1),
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

  test('BM-02b 季度预算按日历季度左闭右开', () {
    final period = budgetPeriodContaining(
      DateTime(2026, 1, 1),
      BudgetPeriodUnit.quarter,
      DateTime(2026, 5, 8),
    );

    expect(period.start, DateTime(2026, 4, 1));
    expect(period.end, DateTime(2026, 7, 1));
    expect(period.contains(DateTime(2026, 6, 30, 23, 59)), isTrue);
    expect(period.contains(DateTime(2026, 7, 1)), isFalse);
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

  test('BM-XX periodInterval 旧数据缺省为 1 且序列化往返一致', () {
    final anchor = DateTime(2026, 11, 2);
    final period = budgetPeriodContaining(
      anchor,
      BudgetPeriodUnit.week,
      DateTime(2026, 11, 18),
      interval: 2,
    );
    expect(period.start, DateTime(2026, 11, 16));
    expect(period.end, DateTime(2026, 11, 30));

    final plan = BudgetPlan(
      id: 'p1',
      period: BudgetPeriodUnit.week,
      anchorDate: anchor,
      periodInterval: 2,
      versions: [
        BudgetPlanVersion(
          effectiveFrom: anchor,
          direction: PlanDirection.outflow,
          scope: BudgetScope.total,
          allocatedCents: 50000,
        ),
      ],
    );
    final restored = BudgetPlan.fromJson(plan.toJson());
    expect(restored.periodInterval, 2);
    expect(restored.periodInterval, plan.periodInterval);

    final legacy = {
      'id': 'p2',
      'period': 'month',
      'anchorDate': '2026-11-01T00:00:00.000',
      'versions': [
        {
          'effectiveFrom': '2026-11-01T00:00:00.000',
          'direction': 'outflow',
          'scope': 'total',
          'allocatedCents': 100000,
          'rolloverPolicy': 'none',
        },
      ],
    };
    expect(BudgetPlan.fromJson(legacy).periodInterval, 1);
  });

  test('BM-09 预算版本带双向结转与动态日均，旧 JSON 按默认值恢复', () {
    final version = BudgetPlanVersion(
      effectiveFrom: DateTime(2026, 11, 1),
      direction: PlanDirection.outflow,
      scope: BudgetScope.total,
      allocatedCents: 800000,
      rolloverPolicy: BudgetRolloverPolicy.carryBoth,
      dailyPacingEnabled: false,
    );
    final restored = BudgetPlanVersion.fromJson(version.toJson());
    expect(restored.rolloverPolicy, BudgetRolloverPolicy.carryBoth);
    expect(restored.dailyPacingEnabled, isFalse);

    final legacy = BudgetPlanVersion.fromJson(const {
      'effectiveFrom': '2026-11-01T00:00:00.000',
      'direction': 'outflow',
      'scope': 'total',
      'allocatedCents': 800000,
    });
    expect(legacy.rolloverPolicy, BudgetRolloverPolicy.none);
    expect(legacy.dailyPacingEnabled, isTrue);
  });

  test('BM-09b 已删除的收入联动字段：旧账本里的开关仍能读出，只是被忽略', () {
    // 账本是追加式事件日志，旧 op 里的 incomeLinked 键会一直在；
    // 读不出整本账本比丢一个提示严重得多。
    final legacy = BudgetPlanVersion.fromJson(const {
      'effectiveFrom': '2026-11-01T00:00:00.000',
      'direction': 'outflow',
      'scope': 'total',
      'allocatedCents': 300000,
      'incomeLinked': true,
    });
    expect(legacy.allocatedCents, 300000);
    expect(legacy.toJson(), isNot(contains('incomeLinked')));
  });
}

void budgetPaceModelTests() {
  test('BM-P01 dailyPaceCents JSON 往返且旧数据缺省为 null', () {
    final withPace = BudgetPlanVersion(
      effectiveFrom: DateTime(2026, 11, 1),
      direction: PlanDirection.outflow,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      dailyPaceCents: 5000,
    );
    final encoded = withPace.toJson();
    expect(encoded['dailyPaceCents'], 5000);
    final decoded = BudgetPlanVersion.fromJson(encoded);
    expect(decoded.dailyPaceCents, 5000);

    final legacyJson = <String, Object?>{
      'effectiveFrom': '2026-11-01T00:00:00.000',
      'direction': 'outflow',
      'scope': 'total',
      'allocatedCents': 200000,
      'rolloverPolicy': 'none',
    };
    expect(
      BudgetPlanVersion.fromJson(legacyJson).dailyPaceCents,
      isNull,
    );
  });

  test('BM-P02 dailyPaceCents 必须大于 0', () {
    expect(
      () => BudgetPlanVersion(
        effectiveFrom: DateTime(2026, 11, 1),
        direction: PlanDirection.outflow,
        scope: BudgetScope.total,
        allocatedCents: 200000,
        dailyPaceCents: 0,
      ),
      throwsArgumentError,
    );
  });
}
