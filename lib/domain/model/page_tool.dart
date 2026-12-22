/// 主层页面顶栏的工具项。
///
/// 工具按页签组合，不再全局共用一套配置；右下/托盘里的主操作不在这里，
/// 避免“记一笔”这类高频入口重复出现。
enum PageTool {
  openSettings,
  filter,
  toggleAmounts,
  txnSummary,
  txnDetail,
  notifications,
  recurring,
  editStrips,
  import,
  batch,
  batchExit,
  batchSelectAll,
  batchFlow,
  batchLinkPlan,
  batchDelete,
  themeEdit,
  txnSearch,
  report,
  mine,
  createPlan,
  smartRepayment,
  spendingCalculator,
  save,
}
