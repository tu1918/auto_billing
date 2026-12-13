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
    this.reservedForPlansCents = 0,
    this.reservedByPlan = const {},
    this.dailyPacingEnabled = true,
    this.incomeLinked = false,
    this.incomeLinkedReferenceCents,
    this.daysRemaining = 1,
    this.categoryId,
  });

  final String planId;
  final BudgetPeriodUnit period;
  final int periodInterval;
  final DateTime periodStart;
  final DateTime periodEnd;
  final PlanDirection direction;
  final BudgetScope scope;
  final String? categoryId;
  final int allocatedCents;
  final int carriedCents;

  /// 本期为专项目标预留的份额合计（按本预算周期折算）。
  final int reservedForPlansCents;

  /// 各专项目标在本期让出的明细：planId → 分。
  final Map<String, int> reservedByPlan;
  final bool dailyPacingEnabled;
  final bool incomeLinked;

  /// 收入联动参考上限（现金口径）：本期已承诺收入 − 固定承诺流出 − 目标让出。
  /// null = 没有已承诺收入，不给出误导性的 0 元上限。
  final int? incomeLinkedReferenceCents;

  /// 本期含今天在内的剩余自然天数，至少为 1。
  final int daysRemaining;
  final int actualCents;
  final int committedCents;
  final int forecastCents;
  final BudgetRolloverPolicy rolloverPolicy;

  int get effectiveAllocatedCents => allocatedCents + carriedCents;

  /// 扣掉为专项目标预留的份额后，本期日常实际可花额度，不为负。
  int get spendableCents => effectiveAllocatedCents > reservedForPlansCents
      ? effectiveAllocatedCents - reservedForPlansCents
      : 0;

  /// 专项目标让出总额超过本期正向可用额度的缺口。
  int get overReservedCents {
    final base = effectiveAllocatedCents > 0 ? effectiveAllocatedCents : 0;
    return reservedForPlansCents > base ? reservedForPlansCents - base : 0;
  }

  /// 本期实际可花额度扣掉已花。
  int get spendableAvailableCents => spendableCents - actualCents;

  /// 今日还能花（动态日均）；收入预算或关掉动态日均时为 null。
  int? get dailyAvailableCents {
    if (!dailyPacingEnabled || direction != PlanDirection.outflow) return null;
    final left = spendableAvailableCents;
    if (left <= 0) return 0;
    final days = daysRemaining > 0 ? daysRemaining : 1;
    return left ~/ days;
  }

  int get availableCents => effectiveAllocatedCents - actualCents;

  int get freeAfterCommittedCents =>
      effectiveAllocatedCents - actualCents - committedCents;

  double get progress {
    final allocated = spendableCents;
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
