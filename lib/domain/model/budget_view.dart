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
    this.dailyPaceCents,
    this.incomeLinked = false,
    this.incomeLinkedReferenceCents,
    this.daysRemaining = 1,
    this.categoryId,
    this.todayActualCents = 0,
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

  /// 目标日均节奏；null = 不启用节奏模式。
  final int? dailyPaceCents;

  final bool incomeLinked;

  /// 收入联动参考上限（现金口径）：本期已承诺收入 − 固定承诺流出 − 目标让出。
  /// null = 没有已承诺收入，不给出误导性的 0 元上限。
  final int? incomeLinkedReferenceCents;

  /// 本期含今天在内的剩余自然天数，至少为 1。
  final int daysRemaining;
  final int actualCents;

  /// 今天已经发生的实际支出；用于把今日预算拆成「今天已花 + 今日可用」。
  /// 历史区间视图不计算今日口径，保持为 0。
  final int todayActualCents;
  final int committedCents;
  final int forecastCents;
  final BudgetRolloverPolicy rolloverPolicy;

  int get effectiveAllocatedCents => allocatedCents + carriedCents;

  /// 本期明确安排给专项目标的消费额度。
  int get planAllocatedCents => reservedForPlansCents;

  /// 尚未作专项安排的消费额度；允许为负的结转先保留在
  /// [effectiveAllocatedCents] 中，消费空间按非负额度计算。
  int get availableBeforePlansCents => effectiveAllocatedCents;

  /// 扣掉为专项目标预留的份额后，本期日常实际可花额度，不为负。
  int get spendableCents => effectiveAllocatedCents > reservedForPlansCents
      ? effectiveAllocatedCents - reservedForPlansCents
      : 0;

  /// 专项目标让出总额超过本期正向可用额度的缺口。
  int get overReservedCents {
    final base = effectiveAllocatedCents > 0 ? effectiveAllocatedCents : 0;
    return reservedForPlansCents > base ? reservedForPlansCents - base : 0;
  }

  /// 安排额超过本周期实际基础额度的部分。它是一项缺口，不截掉安排本身。
  int get overAllocatedCents => overReservedCents;

  /// 本期实际可花额度扣掉已花。
  int get spendableAvailableCents => spendableCents - actualCents;

  /// 今日还能花。
  /// 设置了目标节奏时：`min(节奏, 动态均摊)` —— 正常节奏走时显示节奏，
  /// 消耗超节奏导致动态均摊吃紧时切换到动态均摊作为兜底。
  /// 未设置节奏时退回纯动态均摊。收入预算或关掉动态日均时为 null。
  int? get dailyAvailableCents {
    if (!dailyPacingEnabled || direction != PlanDirection.outflow) return null;
    final left = spendableAvailableCents;
    if (left <= 0) return 0;
    final days = daysRemaining > 0 ? daysRemaining : 1;
    final dynamicAverage = left ~/ days;
    final pace = dailyPaceCents;
    if (pace == null || pace <= 0) return dynamicAverage;
    return pace < dynamicAverage ? pace : dynamicAverage;
  }

  /// 今天这条进度应使用的总额度。已经花掉的部分也包含在内，
  /// 这样当天消费会消耗进度，而不会把进度条重新撑满。
  int? get todayBudgetCents => dailyAvailableCents == null
      ? null
      : todayActualCents + dailyAvailableCents!;

  /// 本期总自然天数（start 含 end 不含）。
  int get periodDaysTotal {
    final total = periodEnd.difference(periodStart).inDays;
    return total > 0 ? total : 1;
  }

  /// 已过天数（含今天）。
  int get daysElapsed {
    final elapsed = periodDaysTotal - daysRemaining + 1;
    return elapsed > 0 ? elapsed : 1;
  }

  /// 固定部分总额 = 目标节奏 × 本期总天数；未启用节奏时为 0。
  /// 缓冲部分 = spendableCents − 固定部分（隐含推导，不单独存储）。
  int get fixedBudgetCents => hasPace ? (dailyPaceCents! * periodDaysTotal) : 0;

  /// 是否启用了目标节奏模式。
  bool get hasPace =>
      dailyPacingEnabled &&
      direction == PlanDirection.outflow &&
      (dailyPaceCents ?? 0) > 0;

  /// 到今天为止按目标节奏应花的累计；未启用节奏时为 0。
  int get expectedSpentCents => hasPace ? (dailyPaceCents! * daysElapsed) : 0;

  /// 节奏偏离：正 = 超节奏，负 = 低于节奏。未启用节奏时为 0。
  int get paceVarianceCents => hasPace ? actualCents - expectedSpentCents : 0;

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
