final class LedgerReveal {
  const LedgerReveal({
    required this.txnIds,
    this.day,
    this.reconcileLatest = false,
  });

  /// 需要高亮的账本流水 id；导入历史里的旧记录没有 id，不会发起请求。
  final Set<String> txnIds;

  /// 只定位到某一天；用于 gap 待办，没有具体流水。
  final DateTime? day;

  /// 导入完成后直接进入最新一批导入对账。
  final bool reconcileLatest;
}
