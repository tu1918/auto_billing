import '../domain/model/ledger_view.dart';
import '../domain/model/page_shell.dart';
import '../domain/model/privacy.dart';
import '../domain/model/tray_page.dart';
import '../domain/model/txn_view_mode.dart';

/// 界面主题：跟随系统、白昼或暗夜。
enum ThemePreference { system, light, dark }

/// 底部托盘材质：常规或液态玻璃。液态玻璃强度与当前主题包共同决定光学参数。
enum GlassEffectMode { regular, liquid }

/// 液态玻璃强度默认值，对应主题包内置的「标准」预设。
const double defaultLiquidGlassStrength = 0.5;

/// 底部托盘参数。三种档位共用同一套托盘几何，只切换材质：
/// - 关闭档读取 offTransparency；
/// - 模糊档读取 blurStrength / blurTransparency；
/// - 液态档读取 liquidStrength / liquidTransparency。
final class GlassTuning {
  const GlassTuning({
    this.offTransparency = defaultOffTransparency,
    this.blurStrength = defaultBlurStrength,
    this.blurTransparency = defaultTransparency,
    this.liquidStrength = defaultLiquidStrength,
    this.liquidTransparency = defaultTransparency,
  }) : assert(offTransparency >= 0 && offTransparency <= 1),
       assert(blurStrength >= 0 && blurStrength <= 1),
       assert(blurTransparency >= 0 && blurTransparency <= 1),
       assert(liquidStrength >= 0 && liquidStrength <= 1),
       assert(liquidTransparency >= 0 && liquidTransparency <= 1);

  /// 关闭玻璃效果时默认保持主题原本的不透明度。
  static const double defaultOffTransparency = 0.0;
  static const double defaultBlurStrength = 0.45;
  static const double defaultLiquidStrength = 0.62;
  static const double defaultTransparency = 0.72;
  static const GlassTuning defaults = GlassTuning();

  final double offTransparency;
  final double blurStrength;
  final double blurTransparency;
  final double liquidStrength;
  final double liquidTransparency;

  /// 托盘内容底色不透明度；透明度滑杆越高，底色越透。
  double surfaceOpacity(GlassEffectMode mode) => switch (mode) {
    GlassEffectMode.regular => (1.0 - offTransparency).clamp(0, 1),
    GlassEffectMode.liquid => (1.0 - liquidTransparency).clamp(0.08, 1),
  };

  GlassTuning copyWith({
    double? offTransparency,
    double? blurStrength,
    double? blurTransparency,
    double? liquidStrength,
    double? liquidTransparency,
  }) => GlassTuning(
    offTransparency: (offTransparency ?? this.offTransparency).clamp(0, 1),
    blurStrength: (blurStrength ?? this.blurStrength).clamp(0, 1),
    blurTransparency: (blurTransparency ?? this.blurTransparency).clamp(0, 1),
    liquidStrength: (liquidStrength ?? this.liquidStrength).clamp(0, 1),
    liquidTransparency: (liquidTransparency ?? this.liquidTransparency).clamp(
      0,
      1,
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is GlassTuning &&
      other.offTransparency == offTransparency &&
      other.blurStrength == blurStrength &&
      other.blurTransparency == blurTransparency &&
      other.liquidStrength == liquidStrength &&
      other.liquidTransparency == liquidTransparency;

  @override
  int get hashCode => Object.hash(
    offTransparency,
    blurStrength,
    blurTransparency,
    liquidStrength,
    liquidTransparency,
  );
}

/// 可单独开关的系统通知类型。
enum TxnNotifyType {
  /// 识别到流水但支出账户还没确定。
  accountConfirm,

  /// 识别到新的流水。
  newTxn,

  /// 微信转账发起、收款或缺少出账账户。
  wechatTransfer,

  /// 用户主动分享截图或快捷指令识别后，没有产出待入账流水。
  captureMissed,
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

  /// 流水页上次停留的形态；未配置过时为逐笔明细。
  Future<TxnViewMode> loadTxnsViewMode();

  Future<void> saveTxnsViewMode(TxnViewMode mode);

  /// 玻璃表面效果档位；未配置过时关闭。
  Future<GlassEffectMode> loadGlassEffectMode();

  Future<void> saveGlassEffectMode(GlassEffectMode mode);

  /// 液态玻璃强度；0 对应清透，1 对应浓郁，0.5 对应主题包标准预设。
  Future<double> loadLiquidGlassStrength();

  Future<void> saveLiquidGlassStrength(double strength);

  /// 旧版滑杆参数，仅为读取历史偏好保留；托盘材质已改由主题 JSON 配置。
  Future<GlassTuning> loadGlassTuning();

  Future<void> saveGlassTuning(GlassTuning tuning);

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

  /// 账户与余额功能是否开启；null 表示尚未做过迁移决策。
  Future<bool?> loadAccountTrackingEnabled();

  Future<void> saveAccountTrackingEnabled(bool enabled);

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

  /// 截图分享识别完成后是否自动打开待入账卡片；默认关闭。
  Future<bool> loadAutoOpenCaptureReview();

  Future<void> saveAutoOpenCaptureReview(bool enabled);

  /// 已经打开过的待办 id；未出现在集合里的待办算未读。
  Future<Set<String>> loadReadTodoIds();

  Future<void> saveReadTodoIds(Set<String> ids);

  /// 首页提示条的显示配置；未配置过时只显示本月待收 / 待还。
  /// 存 JSON 字符串，模型自己负责缺字段的回落。
  Future<String?> loadHomeStrips();

  Future<void> saveHomeStrips(String json);

  /// 首页预算进度固定看哪条预算：预算规则 / 预算节点的引用；null 表示自动。
  Future<String?> loadHomeBudgetRef();

  Future<void> saveHomeBudgetRef(String? ref);

  /// 用户加入常驻托盘的展示页；首页固定常驻，不在这里。
  ///
  /// null 表示从未配置过（读取默认托盘：收入、分配、往来）；空集合表示
  /// 用户把首页之外的页面全部移出。
  Future<Set<TrayPage>?> loadTrayPages();

  Future<void> saveTrayPages(Set<TrayPage> pages);
}
