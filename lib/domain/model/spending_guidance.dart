import 'budget.dart';

enum GuidanceValueState { value, unlimited, unknown }

/// 一个约束值。没有上限与尚不知道上限是两种不同结果。
final class GuidanceValue {
  const GuidanceValue.value(int this.cents)
    : assert(cents >= 0),
      state = GuidanceValueState.value;

  const GuidanceValue.unlimited()
    : cents = null,
      state = GuidanceValueState.unlimited;

  const GuidanceValue.unknown()
    : cents = null,
      state = GuidanceValueState.unknown;

  final int? cents;
  final GuidanceValueState state;
}

/// 消费指导同时保留预算与资金两个条件，不用一个数掩盖来源。
final class SpendingGuidance {
  const SpendingGuidance({
    this.period,
    required this.totalAllowance,
    required this.categories,
    required this.freeFunds,
    required this.usableNow,
  });

  final BudgetPeriod? period;
  final GuidanceValue totalAllowance;
  final Map<String, GuidanceValue> categories;
  final GuidanceValue freeFunds;
  final GuidanceValue usableNow;
}
