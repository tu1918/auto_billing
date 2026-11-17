import '../domain/model/ledger_view.dart';

/// 界面主题：跟随系统、白昼或暗夜。
enum ThemePreference { system, light, dark }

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

  /// 未配置过时跟随系统。
  Future<ThemePreference> loadTheme();

  Future<void> saveTheme(ThemePreference theme);

  /// 账本合计口径；未配置过时为经济实质。
  Future<StatsBasis> loadStatsBasis();

  Future<void> saveStatsBasis(StatsBasis basis);

  /// iOS 采集引导的完成时间；null 表示还没走过引导。
  Future<DateTime?> loadIosOnboardingCompletedAt();

  Future<void> saveIosOnboardingCompletedAt(DateTime at);

  /// Android 权限引导的完成时间；null 表示还没走过引导。
  Future<DateTime?> loadAndroidPermissionSetupCompletedAt();

  Future<void> saveAndroidPermissionSetupCompletedAt(DateTime at);

  /// 是否显示解压码悬浮球；未配置过时开启。
  Future<bool> loadAutoRecognizePasswords();

  Future<void> saveAutoRecognizePasswords(bool enabled);

  /// 旧归档密码补匹配的一次性迁移版本；未配置过时为 0。
  Future<int> loadBillArchiveRecoveryVersion();

  Future<void> saveBillArchiveRecoveryVersion(int version);
}
