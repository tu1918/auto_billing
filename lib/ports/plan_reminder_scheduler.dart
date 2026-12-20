/// 支出 / 还款计划的前一天本地提醒。
///
/// 领域层只生成提醒摘要；具体是否真的能跨进程定时送达，由平台实现决定。
abstract interface class PlanReminderScheduler {
  /// 初始化定时通知能力并检查系统权限；不会主动弹权限框。
  Future<bool> ensureAvailable();

  /// 在本地时间 [at] 发出一条提醒；重复刷新会先清理旧预约。
  Future<bool> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  });

  /// 清掉当前应用已预约的计划提醒。
  Future<void> cancelAll();
}
