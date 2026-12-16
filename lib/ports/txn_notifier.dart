/// 系统通知权限状态。
enum NotifyState { granted, denied, unsupported }

/// 识别到新的流水记录时给用户发系统通知。
///
/// 通知只报条数，不带金额、商户与账户，避免在锁屏上泄露账本内容；
/// 点开通知时带上对应流水 id，由界面直接打开详情。
abstract interface class TxnNotifier {
  Future<NotifyState> status();

  /// Android 13+ 会弹系统权限框；返回用户是否最终允许了通知。
  Future<bool> requestPermission();

  /// 打开系统的应用通知设置，权限被永久拒绝时使用。
  Future<void> openSettings();

  Future<bool> notifyNewTxns(int count, {String? txnId});

  /// 识别到流水但支出账户未确定，提醒用户补账户。
  Future<bool> notifyAccountConfirmation(int count, {String? txnId});

  /// 微信转账状态变化：对方已收款，或者已确认但还缺出账账户。
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  });

  /// 用户主动识别截图后没有产出待入账；只说明结果，不带截图内容。
  Future<bool> notifyCaptureMissed();

  /// 应用已在运行时用户点了通知：推送要打开的流水 id。
  Stream<String> get openTxnRequests;

  /// 冷启动时从原生侧取一次待打开的流水 id，取完即清空。
  Future<String?> takePendingTxnId();
}
