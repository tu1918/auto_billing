import 'budget.dart';
import 'planning.dart';

final class BudgetEnvelope {
  const BudgetEnvelope({
    required this.planId,
    required this.period,
    required this.periodStart,
    required this.periodEnd,
    required this.direction,
    required this.scope,
    required this.allocatedCents,
    required this.actualCents,
    required this.committedCents,
    required this.forecastCents,
    required this.rolloverPolicy,
    this.periodInterval = 1,
    this.carriedCents = 0,
    this.categoryId,
  });

  final String planId;
  final BudgetPeriodUnit period;

  /// 每 [periodInterval] 个 [period] 单位一个周期；1 表示预设周期。
  final int periodInterval;
  final DateTime periodStart;
  final DateTime periodEnd;
  final PlanDirection direction;
  final BudgetScope scope;
  final String? categoryId;

  /// 本期基础额度（不含结转）。
  final int allocatedCents;

  /// 从之前周期结转进来的剩余额度；只在 [BudgetRolloverPolicy.carryBalance] 下非 0。
  final int carriedCents;
  final int actualCents;
  final int committedCents;
  final int forecastCents;
  final BudgetRolloverPolicy rolloverPolicy;

  /// 本期实际可用的额度 = 基础额度 + 结转。
  int get effectiveAllocatedCents => allocatedCents + carriedCents;

  int get availableCents => effectiveAllocatedCents - actualCents;

  int get freeAfterCommittedCents =>
      effectiveAllocatedCents - actualCents - committedCents;

  double get progress {
    final allocated = effectiveAllocatedCents;
    if (allocated == 0) return actualCents == 0 ? 0 : 1;
    return actualCents / allocated;
  }
}

final class BudgetView {
  const BudgetView({required this.at, required this.envelopes});

  static const empty = BudgetView(at: null, envelopes: []);

  final DateTime? at;
  final List<BudgetEnvelope> envelopes;
}
