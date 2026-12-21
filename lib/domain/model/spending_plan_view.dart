/// 支出规划（可支配 / 最多可支出）的派生结果。
///
/// 与旧的 [RollingForecastView] 不同：这里只有一条硬口径曲线——
/// 已承诺流出（预计支出、应付、还款）、预算下限占位、攒钱月留下限，
/// 加上预计流入。曲线的最低点就是「不借款前提下最多还能自由支出多少」。
library;

/// 规划对象的类型。
enum SpendingAnchorKind {
  /// 全部资金：起点 = 账户现金池 − 已留存。
  account,

  /// 某个计划：起点 = 计划额度 − 已花。
  plan,

  /// 没有可用起点（未启用账户且没选计划，或计划没有额度）。
  unavailable,
}

enum SpendingNodeItemKind { income, expense, saving, transfer }

/// 关键时间节点里的一条事项。
final class SpendingNodeItem {
  const SpendingNodeItem({
    required this.title,
    required this.cents,
    required this.kind,
  });

  final String title;

  /// 带符号：流入为正，流出为负。
  final int cents;
  final SpendingNodeItemKind kind;
}

/// 关键时间节点：同一天的事项合并成一行。
final class SpendingPlanNode {
  const SpendingPlanNode({
    required this.day,
    required this.items,
    required this.deltaCents,
    this.balanceAfterCents,
    this.isShortfallDay = false,
  });

  final DateTime day;
  final List<SpendingNodeItem> items;
  final int deltaCents;

  /// 这一天的钱走完之后手上还剩多少；没有可用起点时为空。
  final int? balanceAfterCents;

  /// 这一天是余额第一次跌破 0 的日子。
  final bool isShortfallDay;
}

/// 现金流曲线上的一个点（某天走完后的余额）。
final class SpendingCurvePoint {
  const SpendingCurvePoint({required this.day, required this.balanceCents});

  final DateTime day;
  final int balanceCents;
}

/// 只提示、不进入可支配曲线的攒钱月留（按截止日反推的那种）。
final class SpendingSavingHint {
  const SpendingSavingHint({
    required this.planTitle,
    required this.monthlyCents,
  });

  final String planTitle;
  final int monthlyCents;
}

final class SpendingPlanView {
  const SpendingPlanView({
    required this.anchorKind,
    required this.anchorTitle,
    required this.anchorPlanId,
    required this.unavailableReason,
    required this.poolCents,
    required this.maxSpendableCents,
    required this.shortfallAt,
    required this.shortfallCents,
    required this.budgetOverflowCents,
    required this.hardOutflowCents,
    required this.inflowCents,
    required this.incomeMissing,
    required this.savingHints,
    required this.nodes,
    required this.curve,
    required this.rangeStart,
    required this.rangeEnd,
    required this.horizonEnd,
  });

  final SpendingAnchorKind anchorKind;

  /// 「全部资金」或计划标题。
  final String anchorTitle;
  final String? anchorPlanId;

  /// 为什么算不出可支配金额；有起点时为空。
  final String? unavailableReason;

  /// 起点：自由现金池或计划剩余额度。
  final int? poolCents;

  /// 不借款前提下最多还能自由支出多少；可能为负（此时是缺口）。
  final int? maxSpendableCents;

  /// 余额第一次跌破 0 的日子。
  final DateTime? shortfallAt;

  /// 缺口金额，非负。
  final int shortfallCents;

  /// 预算按上限花会占用其他预算的金额，非负；0 表示没有这种警告。
  final int budgetOverflowCents;

  /// 约束窗口内硬性流出合计（含量入曲线的预算下限与攒钱月留）。
  final int hardOutflowCents;

  /// 约束窗口内预计流入合计。
  final int inflowCents;

  /// 有已承诺流出、但窗口内没有任何流入计划。
  final bool incomeMissing;

  /// 只提示、不计入可支配的攒钱月留。
  final List<SpendingSavingHint> savingHints;

  /// 展示区间内的关键时间节点。
  final List<SpendingPlanNode> nodes;

  /// 约束窗口内的余额曲线，供计算器求「某天起最多还能花多少」。
  final List<SpendingCurvePoint> curve;

  final DateTime rangeStart;
  final DateTime rangeEnd;
  final DateTime horizonEnd;

  bool get anchorAvailable => anchorKind != SpendingAnchorKind.unavailable;

  /// 在 [day] 当天或之后花一笔钱，最多能花多少而不让之后任何一天见红。
  ///
  /// 这笔钱只影响它之后（含当天）的余额：取曲线里从那天起的最低点即可，
  /// 不必重算整条曲线。
  int? maxSpendableOn(DateTime day) {
    if (!anchorAvailable) return null;
    final d = DateTime(day.year, day.month, day.day);
    var found = false;
    var min = 0;
    for (final point in curve) {
      if (point.day.isBefore(d)) continue;
      if (!found || point.balanceCents < min) {
        min = point.balanceCents;
        found = true;
      }
    }
    if (!found) {
      min = curve.isEmpty ? (maxSpendableCents ?? 0) : curve.last.balanceCents;
    }
    return min < 0 ? 0 : min;
  }
}
