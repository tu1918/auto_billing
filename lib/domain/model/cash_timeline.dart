final class FinancialTimelinePoint {
  const FinancialTimelinePoint({
    required this.date,
    required this.freeFundsCents,
    required this.projectedFundsCents,
    this.conditionalChangeCents = 0,
  });

  final DateTime date;

  /// 查询日已经明确可动用的资金；账户关闭时为 null。
  final int? freeFundsCents;

  /// 叠加未来收支、且不把尚未收回收入算进来的资金。
  final int? projectedFundsCents;

  /// 当天仍未收回的收入，只用于条件提示。
  final int conditionalChangeCents;
}

final class FinancialTimeline {
  const FinancialTimeline({
    required this.points,
    required this.conditionalIncomeCents,
  });

  final List<FinancialTimelinePoint> points;
  final int conditionalIncomeCents;

  int? get lowestProjectedCents {
    int? lowest;
    for (final point in points) {
      final value = point.projectedFundsCents;
      if (value != null && (lowest == null || value < lowest)) lowest = value;
    }
    return lowest;
  }
}
