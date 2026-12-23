/// 资金池结账的补回口径。
///
/// 一个结账周期是上一个自然月。期间的「流出」取消费性支出、债务还款本金和
/// 借出 / 垫付本金；「流入」取实际收入与收回本金。流入盖不住流出的部分
/// `deficitCents` 就是这一期超额消耗资金池的金额，需要后续补回。
enum PoolDeficitMode {
  /// 下期一次性补回。
  oneOff,

  /// 分若干期缓慢补回。
  installment,

  /// 暂不补回，只留记录。
  dismissed,
}

final class PoolDeficitAssessment {
  const PoolDeficitAssessment({
    required this.periodStart,
    required this.periodEnd,
    required this.outflowCents,
    required this.inflowCents,
    required this.deficitCents,
  });

  final DateTime periodStart;
  final DateTime periodEnd;
  final int outflowCents;
  final int inflowCents;
  final int deficitCents;

  String get periodKey =>
      '${periodStart.year}-${periodStart.month.toString().padLeft(2, '0')}';
}
