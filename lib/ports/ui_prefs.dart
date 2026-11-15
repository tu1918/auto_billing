/// 可单独开关的系统通知类型。
enum TxnNotifyType {
  /// 识别到流水但支出账户还没确定。
  accountConfirm,

  /// 识别到新的流水。
  newTxn,

  /// 微信转账发起、收款或缺少出账账户。
  wechatTransfer,
}

/// 界面偏好的本地存储：目前只有通知类型开关。
abstract interface class UiPrefsStore {
  /// 返回已开启的通知类型；未配置过时返回全部类型。
  Future<Set<TxnNotifyType>> loadNotificationTypes();

  Future<void> saveNotificationTypes(Set<TxnNotifyType> enabled);
}
