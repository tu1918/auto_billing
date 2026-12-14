import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_view.dart';
import 'package:flowledger/domain/model/planning.dart';

BudgetEnvelope _envelope({
  required int allocatedCents,
  int actualCents = 0,
  int daysRemaining = 30,
  int? dailyPaceCents,
  DateTime? periodStart,
  DateTime? periodEnd,
}) => BudgetEnvelope(
  planId: 'budget:life',
  period: BudgetPeriodUnit.month,
  periodStart: periodStart ?? DateTime(2026, 11, 1),
  periodEnd: periodEnd ?? DateTime(2026, 12, 1),
  direction: PlanDirection.outflow,
  scope: BudgetScope.total,
  allocatedCents: allocatedCents,
  actualCents: actualCents,
  committedCents: 0,
  forecastCents: 0,
  rolloverPolicy: BudgetRolloverPolicy.none,
  daysRemaining: daysRemaining,
  dailyPaceCents: dailyPaceCents,
);

void main() {
  test('BP-01 未设置节奏时退回动态均摊', () {
    final envelope = _envelope(allocatedCents: 200000, daysRemaining: 30);
    expect(envelope.dailyAvailableCents, 200000 ~/ 30);
    expect(envelope.hasPace, isFalse);
    expect(envelope.paceVarianceCents, 0);
  });

  test('BP-02 2000 预算 50 节奏：显示 50 而不是 66', () {
    final envelope = _envelope(
      allocatedCents: 200000,
      daysRemaining: 30,
      dailyPaceCents: 5000,
    );
    expect(envelope.hasPace, isTrue);
    expect(envelope.dailyAvailableCents, 5000);
  });

  test('BP-03 超节奏后动态均摊跌破目标时切换到动态均摊', () {
    // 剩 ¥4 = 400 分、剩 10 天 = 40 分/天 < 500 分目标，此时兜底显示动态均摊。
    final envelope = _envelope(
      allocatedCents: 2000,
      actualCents: 1600,
      daysRemaining: 10,
      dailyPaceCents: 500,
    );
    expect(envelope.dailyAvailableCents, 400 ~/ 10);
  });

  test('BP-04 daysElapsed 含今天，与 daysRemaining 互补', () {
    // 30 天周期剩 20 天（含今天），则已过 11 天。
    final envelope = _envelope(
      allocatedCents: 200000,
      daysRemaining: 20,
      dailyPaceCents: 5000,
    );
    expect(envelope.periodDaysTotal, 30);
    expect(envelope.daysElapsed, 11);
  });

  test('BP-05 应花 = 节奏 × 已过天数，偏离 = 实际 - 应花', () {
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 55000,
      daysRemaining: 20,
      dailyPaceCents: 5000,
    );
    expect(envelope.expectedSpentCents, 5000 * 11);
    expect(envelope.paceVarianceCents, 55000 - 5000 * 11);
  });

  test('BP-06 低于节奏偏离为负', () {
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 40000,
      daysRemaining: 20,
      dailyPaceCents: 5000,
    );
    expect(envelope.paceVarianceCents, isNegative);
  });

  test('BP-07 收入预算不启用节奏', () {
    final envelope = BudgetEnvelope(
      planId: 'budget:income',
      period: BudgetPeriodUnit.month,
      periodStart: DateTime(2026, 11, 1),
      periodEnd: DateTime(2026, 12, 1),
      direction: PlanDirection.inflow,
      scope: BudgetScope.total,
      allocatedCents: 500000,
      actualCents: 0,
      committedCents: 0,
      forecastCents: 0,
      rolloverPolicy: BudgetRolloverPolicy.none,
      daysRemaining: 30,
      dailyPaceCents: 5000,
    );
    expect(envelope.hasPace, isFalse);
    expect(envelope.expectedSpentCents, 0);
    expect(envelope.paceVarianceCents, 0);
  });
}
