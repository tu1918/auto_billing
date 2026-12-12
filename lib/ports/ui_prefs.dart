import '../domain/model/fab_settings.dart';
import '../domain/model/home_toolbar.dart';
import '../domain/model/ledger_view.dart';
import '../domain/model/page_shell.dart';
import '../domain/model/privacy.dart';

/// 界面主题：跟随系统、白昼或暗夜。
enum ThemePreference { system, light, dark }

/// 玻璃表面效果档位：三档由用户自选，默认关闭（维持主题原本的表现）。
/// - off：不启用玻璃特效，表面按主题效果（纯色 / 主题毛玻璃）渲染；
/// - liquid：液态玻璃，shader 对背后内容做边缘折射与色散；
/// - frosted：毛玻璃，只做背景模糊；
/// - tint：透明度色块，只有半透明底色。
enum GlassEffectMode { off, liquid, frosted, tint }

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

  /// 当前主题包 id；null 表示内置默认主题。
  Future<String?> loadThemeId();

  Future<void> saveThemeId(String? id);

  /// 首页骨架；未配置过时为底部托盘。与外观主题分开保存。
  Future<PageShell> loadPageShell();

  Future<void> savePageShell(PageShell shell);

  /// 玻璃表面效果档位；未配置过时关闭。
  Future<GlassEffectMode> loadGlassEffectMode();

  Future<void> saveGlassEffectMode(GlassEffectMode mode);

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

  /// 已取得的隐私同意；null 表示还没同意或已撤回。
  Future<PrivacyConsent?> loadPrivacyConsent();

  Future<void> savePrivacyConsent(PrivacyConsent? consent);

  /// 明确拒绝过的隐私政策版本。拒绝后不再重复弹窗，直到政策版本更新。
  Future<String?> loadPrivacyDeclinedVersion();

  Future<void> savePrivacyDeclinedVersion(String? version);

  /// 是否读取支付结果页的无障碍节点；未配置过时关闭。
  Future<bool> loadPageReadEnabled();

  Future<void> savePageReadEnabled(bool enabled);

  /// 是否允许对登记过的空树页截图并本机 OCR；未配置过时关闭。
  Future<bool> loadPageOcrEnabled();

  Future<void> savePageOcrEnabled(bool enabled);

  /// 已经打开过的待办 id；未出现在集合里的待办算未读。
  Future<Set<String>> loadReadTodoIds();

  Future<void> saveReadTodoIds(Set<String> ids);

  /// 首页右上角工具栏；未配置过时按默认顺序下拉显示。
  Future<HomeToolbarSettings> loadHomeToolbar();

  Future<void> saveHomeToolbar(HomeToolbarSettings settings);

  /// 首页提示条的显示配置；未配置过时只显示本月待收 / 待还。
  /// 存 JSON 字符串，模型自己负责缺字段的回落。
  Future<String?> loadHomeStrips();

  Future<void> saveHomeStrips(String json);

  /// 右下角记一笔浮动按钮；未配置过时跟随页面骨架。
  Future<FabSettings> loadFabSettings();

  Future<void> saveFabSettings(FabSettings settings);
}
