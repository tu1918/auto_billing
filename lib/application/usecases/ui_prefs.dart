import '../../domain/model/home_strips.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/page_shell.dart';
import '../../domain/model/privacy.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/model/txn_view_mode.dart';
import '../../ports/privacy_marker.dart';
import '../../ports/ui_prefs.dart';

/// 界面偏好：通知类型开关在内存里保留一份，采集轮询与设置页共用同一实例，
/// 设置页改完立即生效，不必等下一轮重新读文件。
final class UiPrefsUseCase {
  UiPrefsUseCase({
    required this.store,
    this.privacyMarker,
    this.policyVersion = privacyPolicyVersion,
    Set<TxnNotifyType>? notifications,
    ThemePreference? theme,
  }) : _notifications = {...(notifications ?? TxnNotifyType.values)},
       _theme = theme ?? ThemePreference.system;
  final UiPrefsStore store;

  /// 原生侧读取的同意与页面能力标记；测试可以不传。
  final PrivacyMarker? privacyMarker;

  /// 当前应用内置的隐私政策版本，用于判断旧同意是否仍然有效。
  final String policyVersion;

  Set<TxnNotifyType> _notifications;
  ThemePreference _theme;
  String? _themeId;
  PageShell _pageShell = PageShell.tray;
  TxnViewMode _txnsViewMode = TxnViewMode.detail;
  GlassEffectMode _glassEffectMode = GlassEffectMode.regular;
  double _liquidGlassStrength = defaultLiquidGlassStrength;
  GlassTuning _glassTuning = GlassTuning.defaults;
  StatsBasis _statsBasis = StatsBasis.economic;
  DateTime? _iosOnboardingCompletedAt;
  DateTime? _androidPermissionSetupCompletedAt;
  bool _autoRecognizePasswords = true;
  bool? _accountTrackingEnabled;
  int _billArchiveRecoveryVersion = 0;
  PrivacyConsent? _privacyConsent;
  String? _privacyDeclinedVersion;
  bool _pageReadEnabled = false;
  bool _pageOcrEnabled = false;
  bool _autoOpenCaptureReview = false;
  Set<String> _readTodoIds = {};
  HomeStripsSettings _homeStrips = const HomeStripsSettings.fallback();
  String? _homeBudgetRef;
  Set<TrayPage>? _trayPages;

  Set<TxnNotifyType> get notifications => {..._notifications};

  ThemePreference get theme => _theme;

  /// 当前主题包 id；null 表示内置默认主题。
  String? get themeId => _themeId;

  /// 首页骨架；与外观主题无关。
  PageShell get pageShell => _pageShell;

  /// 流水页上次停留的形态；明细与汇总共用筛选条件。
  TxnViewMode get txnsViewMode => _txnsViewMode;

  /// 玻璃表面效果档位；默认常规。
  GlassEffectMode get glassEffectMode => _glassEffectMode;
  double get liquidGlassStrength => _liquidGlassStrength;
  GlassTuning get glassTuning => _glassTuning;

  StatsBasis get statsBasis => _statsBasis;

  bool get iosOnboardingCompleted => _iosOnboardingCompletedAt != null;

  bool get androidPermissionSetupCompleted =>
      _androidPermissionSetupCompletedAt != null;

  bool get autoRecognizePasswords => _autoRecognizePasswords;

  /// null 表示还未根据已有账本做过首次迁移决策。
  bool? get accountTrackingPreference => _accountTrackingEnabled;

  int get billArchiveRecoveryVersion => _billArchiveRecoveryVersion;

  PrivacyConsent? get privacyConsent => _privacyConsent;

  /// 当前版本是否已经取得一般同意与敏感个人信息单独同意。
  bool get privacyAccepted => _privacyConsent?.covers(policyVersion) ?? false;

  /// 当前版本是否被明确拒绝。拒绝后不再重复弹窗。
  bool get privacyDeclined => _privacyDeclinedVersion == policyVersion;

  bool get privacyDecided => privacyAccepted || privacyDeclined;

  /// 读支付结果页节点；只有同意隐私政策后才可能为 true。
  bool get pageReadEnabled => privacyAccepted && _pageReadEnabled;

  /// 空树页截图 OCR；依赖页面文字读取。
  bool get pageOcrEnabled => pageReadEnabled && _pageOcrEnabled;

  /// 截图分享识别完成后是否自动打开待入账卡片。
  bool get autoOpenCaptureReview => _autoOpenCaptureReview;

  /// 首页提示条的显示配置。
  HomeStripsSettings get homeStrips => _homeStrips;

  /// 首页预算进度固定看哪条预算；null 表示自动（优先总支出预算）。
  String? get homeBudgetRef => _homeBudgetRef;

  /// 用户加入常驻托盘的展示页；首页固定常驻，不在这里。
  ///
  /// 从未配置过时返回默认托盘（收入、分配、往来）；用户全部移出时返回空集。
  Set<TrayPage> get trayPages => {
    for (final page in TrayPage.pinnable)
      if ((_trayPages ?? TrayPage.defaults).contains(page)) page,
  };

  bool isTodoUnread(String id) => !_readTodoIds.contains(id);

  bool isNotificationEnabled(TxnNotifyType type) =>
      _notifications.contains(type);

  Future<void> load() async {
    _notifications = {...await store.loadNotificationTypes()};
    _theme = await store.loadTheme();
    _themeId = await store.loadThemeId();
    _pageShell = await store.loadPageShell();
    _txnsViewMode = await store.loadTxnsViewMode();
    _glassEffectMode = await store.loadGlassEffectMode();
    _liquidGlassStrength = await store.loadLiquidGlassStrength();
    _glassTuning = await store.loadGlassTuning();
    _statsBasis = await store.loadStatsBasis();
    _iosOnboardingCompletedAt = await store.loadIosOnboardingCompletedAt();
    _androidPermissionSetupCompletedAt = await store
        .loadAndroidPermissionSetupCompletedAt();
    _autoRecognizePasswords = await store.loadAutoRecognizePasswords();
    _accountTrackingEnabled = await store.loadAccountTrackingEnabled();
    _billArchiveRecoveryVersion = await store.loadBillArchiveRecoveryVersion();
    _privacyConsent = await store.loadPrivacyConsent();
    _privacyDeclinedVersion = await store.loadPrivacyDeclinedVersion();
    _pageReadEnabled = await store.loadPageReadEnabled();
    _pageOcrEnabled = await store.loadPageOcrEnabled();
    _autoOpenCaptureReview = await store.loadAutoOpenCaptureReview();
    _readTodoIds = await store.loadReadTodoIds();
    final rawStrips = await store.loadHomeStrips();
    if (rawStrips != null) {
      _homeStrips = HomeStripsSettings.fromJsonString(rawStrips);
    }
    _homeBudgetRef = await store.loadHomeBudgetRef();
    _trayPages = switch (await store.loadTrayPages()) {
      null => null,
      final pages => {...pages},
    };
    await _syncPrivacyMarker();
  }

  Future<void> completeIosOnboarding({DateTime? at}) async {
    final completedAt = (at ?? DateTime.now()).toUtc();
    await store.saveIosOnboardingCompletedAt(completedAt);
    _iosOnboardingCompletedAt = completedAt;
  }

  Future<void> completeAndroidPermissionSetup({DateTime? at}) async {
    final completedAt = (at ?? DateTime.now()).toUtc();
    await store.saveAndroidPermissionSetupCompletedAt(completedAt);
    _androidPermissionSetupCompletedAt = completedAt;
  }

  Future<void> setTheme(ThemePreference theme) async {
    await store.saveTheme(theme);
    _theme = theme;
  }

  Future<void> setThemeId(String? id) async {
    await store.saveThemeId(id);
    _themeId = id;
  }

  Future<void> setPageShell(PageShell shell) async {
    await store.savePageShell(shell);
    _pageShell = shell;
  }

  Future<void> setTxnsViewMode(TxnViewMode mode) async {
    if (mode == _txnsViewMode) return;
    await store.saveTxnsViewMode(mode);
    _txnsViewMode = mode;
  }

  Future<void> setGlassEffectMode(GlassEffectMode mode) async {
    await store.saveGlassEffectMode(mode);
    _glassEffectMode = mode;
  }

  Future<void> setLiquidGlassStrength(double strength) async {
    await store.saveLiquidGlassStrength(strength);
    _liquidGlassStrength = strength.clamp(0.0, 1.0).toDouble();
  }

  Future<void> setGlassTuning(GlassTuning tuning) async {
    await store.saveGlassTuning(tuning);
    _glassTuning = tuning;
  }

  Future<void> setStatsBasis(StatsBasis basis) async {
    await store.saveStatsBasis(basis);
    _statsBasis = basis;
  }

  Future<void> setHomeStrips(HomeStripsSettings settings) async {
    await store.saveHomeStrips(settings.toJsonString());
    _homeStrips = settings;
  }

  Future<void> setHomeBudgetRef(String? ref) async {
    final value = ref?.trim();
    final normalized = value == null || value.isEmpty ? null : value;
    await store.saveHomeBudgetRef(normalized);
    _homeBudgetRef = normalized;
  }

  Future<void> setTrayPages(Set<TrayPage> pages) async {
    final next = {
      for (final page in TrayPage.pinnable)
        if (pages.contains(page)) page,
    };
    await store.saveTrayPages(next);
    _trayPages = next;
  }

  /// 把某个展示页加入 / 移出常驻托盘。
  Future<void> toggleTrayPage(TrayPage page) {
    final next = {...(_trayPages ?? TrayPage.defaults)};
    if (!next.remove(page)) next.add(page);
    return setTrayPages(next);
  }

  Future<void> setNotificationEnabled(
    TxnNotifyType type, {
    required bool enabled,
  }) async {
    final next = {..._notifications};
    if (enabled) {
      next.add(type);
    } else {
      next.remove(type);
    }
    await store.saveNotificationTypes(next);
    _notifications = next;
    await _syncPrivacyMarker();
  }

  Future<void> setAutoRecognizePasswords(bool enabled) async {
    await store.saveAutoRecognizePasswords(enabled);
    _autoRecognizePasswords = enabled;
  }

  Future<bool> ensureAccountTrackingEnabled({
    required bool hasAccountEvidence,
  }) async {
    final existing = _accountTrackingEnabled;
    if (existing != null) return existing;
    final resolved = hasAccountEvidence;
    await store.saveAccountTrackingEnabled(resolved);
    _accountTrackingEnabled = resolved;
    return resolved;
  }

  Future<void> setAccountTrackingEnabled(bool enabled) async {
    await store.saveAccountTrackingEnabled(enabled);
    _accountTrackingEnabled = enabled;
  }

  Future<void> setBillArchiveRecoveryVersion(int version) async {
    await store.saveBillArchiveRecoveryVersion(version);
    _billArchiveRecoveryVersion = version;
  }

  Future<void> acceptPrivacy({DateTime? at}) async {
    final now = (at ?? DateTime.now()).toUtc();
    final consent = PrivacyConsent(
      policyVersion: policyVersion,
      acceptedAt: now,
      sensitiveAcceptedAt: now,
    );
    await store.savePrivacyConsent(consent);
    await store.savePrivacyDeclinedVersion(null);
    _privacyConsent = consent;
    _privacyDeclinedVersion = null;
    await _syncPrivacyMarker();
  }

  Future<void> declinePrivacy() async {
    await store.savePrivacyConsent(null);
    await store.savePrivacyDeclinedVersion(policyVersion);
    _privacyConsent = null;
    _privacyDeclinedVersion = policyVersion;
    await _persistPageSwitches(pageRead: false, pageOcr: false);
    await _syncPrivacyMarker();
  }

  /// 撤回同意：停止后续采集，并把两个页面能力一起关掉。
  Future<void> revokePrivacy() => declinePrivacy();

  Future<void> setPageReadEnabled(bool enabled) async {
    if (enabled && !privacyAccepted) return;
    await _persistPageSwitches(
      pageRead: enabled,
      pageOcr: enabled ? _pageOcrEnabled : false,
    );
    await _syncPrivacyMarker();
  }

  Future<void> markTodoRead(String id) => markTodosRead([id]);

  /// 批量标记已读，只写一次偏好文件。
  Future<void> markTodosRead(Iterable<String> ids) async {
    var changed = false;
    for (final raw in ids) {
      final id = raw.trim();
      if (id.isEmpty) continue;
      if (_readTodoIds.add(id)) changed = true;
    }
    if (!changed) return;
    await store.saveReadTodoIds(_readTodoIds);
  }

  Future<void> setPageOcrEnabled(bool enabled) async {
    if (enabled && !pageReadEnabled) return;
    await _persistPageSwitches(pageRead: _pageReadEnabled, pageOcr: enabled);
    await _syncPrivacyMarker();
  }

  Future<void> setAutoOpenCaptureReview(bool enabled) async {
    await store.saveAutoOpenCaptureReview(enabled);
    _autoOpenCaptureReview = enabled;
    await _syncPrivacyMarker();
  }

  Future<void> _persistPageSwitches({
    required bool pageRead,
    required bool pageOcr,
  }) async {
    _pageReadEnabled = pageRead;
    _pageOcrEnabled = pageOcr;
    await store.savePageReadEnabled(pageRead);
    await store.savePageOcrEnabled(pageOcr);
  }

  Future<void> _syncPrivacyMarker() async {
    final marker = privacyMarker;
    if (marker == null) return;
    await marker.write(
      granted: privacyAccepted,
      policyVersion: policyVersion,
      pageRead: pageReadEnabled,
      pageOcr: pageOcrEnabled,
      autoOpenCaptureReview: autoOpenCaptureReview,
      captureMissedNotify: isNotificationEnabled(TxnNotifyType.captureMissed),
    );
  }
}
