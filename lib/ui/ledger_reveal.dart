/// 请求流水页定位到一组流水所在的日期并临时高亮。
/// 由导入历史「去对账」产生，跟着导航结果一路传回首页。
final class LedgerReveal {
  const LedgerReveal({required this.txnIds});

  /// 需要高亮的账本流水 id；导入历史里的旧记录没有 id，不会发起请求。
  final Set<String> txnIds;
}
