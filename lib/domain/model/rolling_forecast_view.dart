/// 规划可行性结论。`baselineShortfall` 是全局结论：已承诺基线本身已见底，
/// 此时不再区分是哪个规划导致的。
enum PlanFeasibility { feasible, shortfall, conflict, baselineShortfall }

/// 单个专项目标在滚动窗口里的可行性结论；只做提醒，不参与任何计算。
final class PlanConclusion {
  const PlanConclusion({
    required this.planId,
    required this.status,
    this.shortfallCents = 0,
    this.shortfallAt,
  });

  final String planId;
  final PlanFeasibility status;

  /// `shortfall` 时缺口金额；其余状态为 0。
  final int shortfallCents;

  /// `shortfall` 时缺口出现的日期。
  final DateTime? shortfallAt;
}

/// 滚动预测：从今天起向前看固定天数，永远以今天为起点重算。
///
/// 现金池口径见设计 5.1：总现金池扣掉有效剩余留存得到自由现金池；
/// 时间线严格遵守三条资金守恒规则（留存槽、日常让出守恒、类目不叠加）。
final class RollingForecastView {
  const RollingForecastView({
    required this.from,
    required this.to,
    required this.accountTrackingEnabled,
    required this.totalPoolCents,
    required this.reservedSavedCents,
    required this.freePoolCents,
    required this.committedMinCents,
    required this.committedMinAt,
    required this.allInMinCents,
    required this.allInMinAt,
    required this.planMonthlySavingCents,
    required this.incomeMissing,
    required this.conclusions,
  });

  final DateTime from;
  final DateTime to;

  /// 账户模块关闭时没有现金池起点：不出绝对缺口结论，
  /// 但规划净额、日常实际可花等仍照常展示。
  final bool accountTrackingEnabled;

  /// 总现金池：计入资产、非负债、非投资、未删除账户的余额合计。
  final int totalPoolCents;

  /// 有效剩余留存合计（进行中提前留存规划的 remainingSavedCents 之和）。
  final int reservedSavedCents;

  /// 当前自由现金池 = 总现金池 − 有效剩余留存合计；可能为负，如实暴露。
  final int freePoolCents;

  /// 只算已承诺档的滚动最低值与日期；没有事件时等于当前自由现金池。
  final int committedMinCents;
  final DateTime? committedMinAt;

  /// 全部计入档的滚动最低值与日期。
  final int allInMinCents;
  final DateTime? allInMinAt;

  /// 进行中专项目标的每月让出合计（未折算周期，直接按月求和）。
  final int planMonthlySavingCents;

  /// 窗口内有已承诺流出但没有任何已承诺流入。
  final bool incomeMissing;

  /// 各专项目标的可行性结论；问题项在前，按优先级从高到低排序。
  final List<PlanConclusion> conclusions;

  PlanConclusion? conclusionOf(String planId) {
    for (final conclusion in conclusions) {
      if (conclusion.planId == planId) return conclusion;
    }
    return null;
  }
}
