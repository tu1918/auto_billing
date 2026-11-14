/// 系统通知权限状态。
enum NotifyState { granted, denied, unsupported }

/// 识别到新的流水记录时给用户发系统通知。
///
/// 通知只报条数，不带金额、商户与账户，避免在锁屏上泄露账本内容。
abstract interface class TxnNotifier {
  Future<NotifyState> status();

  /// Android 13+ 会弹系统权限框；返回用户是否最终允许了通知。
  Future<bool> requestPermission();

  /// 打开系统的应用通知设置，权限被永久拒绝时使用。
  Future<void> openSettings();

  Future<bool> notifyNewTxns(int count);

  /// 微信转账状态变化：对方已收款，或者已确认但还缺出账账户。
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  });
}
