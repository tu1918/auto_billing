import 'dart:convert';
import 'dart:io';

import '../../domain/model/ledger_view.dart';
import '../../domain/model/page_shell.dart';
import '../../domain/model/privacy.dart';
import '../../domain/model/tray_page.dart';
import '../../domain/model/txn_view_mode.dart';
import '../../ports/ui_prefs.dart';

/// 界面偏好存成应用私有目录下的小 JSON：
/// `{"notifications":["newTxn","wechatTransfer"]}`。损坏时按默认全开处理。
final class FileUiPrefsStore implements UiPrefsStore {
  FileUiPrefsStore({required Directory directory})
    : _file = File('${directory.path}${Platform.pathSeparator}ui_prefs.json');

  final File _file;

  /// 通知类型列表的格式版本。旧版本没有这个字段，升级时按「新类型默认开启」
  /// 迁移，用户主动关掉之后才按保存的列表为准。
  static const _notificationsVersion = 2;

  @override
  Future<Set<TxnNotifyType>> loadNotificationTypes() async {
    final raw = await _read();
    final saved = raw['notifications'];
    if (saved is! List) return {...TxnNotifyType.values};
    final names = TxnNotifyType.values.asNameMap();
    final enabled = {
      for (final name in saved)
        if (name is String && names[name] != null) names[name]!,
    };
    final version = raw['notificationsVersion'];
    if (version is! int || version < _notificationsVersion) {
      // v1 只有三种通知；新增的「未识别流水」默认开启，之后由开关决定。
      enabled.add(TxnNotifyType.captureMissed);
    }
    return enabled;
  }

  @override
  Future<void> saveNotificationTypes(Set<TxnNotifyType> enabled) async {
    final raw = await _read();
    raw['notifications'] = [
      for (final type in TxnNotifyType.values)
        if (enabled.contains(type)) type.name,
    ];
    raw['notificationsVersion'] = _notificationsVersion;
    await _write(raw);
  }

  @override
  Future<ThemePreference> loadTheme() async {
    final raw = await _read();
    final name = raw['theme'];
    if (name is! String) return ThemePreference.system;
    return ThemePreference.values.asNameMap()[name] ?? ThemePreference.system;
  }

  @override
  Future<void> saveTheme(ThemePreference theme) async {
    final raw = await _read();
    raw['theme'] = theme.name;
    await _write(raw);
  }

  @override
  Future<String?> loadThemeId() async {
    final raw = await _read();
    final value = raw['themeId'];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> saveThemeId(String? id) async {
    final raw = await _read();
    final trimmed = id?.trim() ?? '';
    if (trimmed.isEmpty) {
      raw.remove('themeId');
    } else {
      raw['themeId'] = trimmed;
    }
    await _write(raw);
  }

  @override
  Future<PageShell> loadPageShell() async {
    final raw = await _read();
    final name = raw['pageShell'];
    if (name is! String) return PageShell.tray;
    return PageShell.values.asNameMap()[name] ?? PageShell.tray;
  }

  @override
  Future<void> savePageShell(PageShell shell) async {
    final raw = await _read();
    raw['pageShell'] = shell.name;
    await _write(raw);
  }

  @override
  Future<TxnViewMode> loadTxnsViewMode() async {
    final name = (await _read())['txnsViewMode'];
    if (name is! String) return TxnViewMode.detail;
    return TxnViewMode.values.asNameMap()[name] ?? TxnViewMode.detail;
  }

  @override
  Future<void> saveTxnsViewMode(TxnViewMode mode) async {
    final raw = await _read();
    raw['txnsViewMode'] = mode.name;
    await _write(raw);
  }

  @override
  Future<GlassEffectMode> loadGlassEffectMode() async {
    final raw = await _read();
    final name = raw['glassEffect'];
    if (name is! String) return GlassEffectMode.regular;
    // 旧版关闭 / 模糊都是无折射的常规材质；旧存档继续保留数据，
    // 下次保存时写成 regular。
    if (name == 'off' || name == 'frosted') {
      return GlassEffectMode.regular;
    }
    return GlassEffectMode.values.asNameMap()[name] ?? GlassEffectMode.regular;
  }

  @override
  Future<void> saveGlassEffectMode(GlassEffectMode mode) async {
    final raw = await _read();
    raw['glassEffect'] = mode.name;
    await _write(raw);
  }

  @override
  Future<double> loadLiquidGlassStrength() async {
    final raw = await _read();
    final value = raw['liquidGlassStrength'];
    if (value is num) return value.toDouble().clamp(0.0, 1.0).toDouble();

    // 旧存档只有离散预设或更早期的滑杆值；迁移成同一把 0~1 强度滑杆。
    final preset = raw['liquidGlassPreset'];
    if (preset == 'clear') return 0.0;
    if (preset == 'rich') return 1.0;
    if (preset == 'standard') return 0.5;
    final tuning = raw['glassTuning'];
    if (tuning is Map && tuning['liquidStrength'] is num) {
      return tuning['liquidStrength']!.toDouble().clamp(0.0, 1.0).toDouble();
    }
    return defaultLiquidGlassStrength;
  }

  @override
  Future<void> saveLiquidGlassStrength(double strength) async {
    final raw = await _read();
    raw['liquidGlassStrength'] = strength.clamp(0.0, 1.0);
    // 清理旧预设键，避免下次读取又绕回离散档位。
    raw.remove('liquidGlassPreset');
    await _write(raw);
  }

  @override
  Future<GlassTuning> loadGlassTuning() async {
    final raw = await _read();
    final value = raw['glassTuning'];
    if (value is! Map) return GlassTuning.defaults;
    double number(Object? input, double fallback) =>
        input is num ? input.toDouble().clamp(0, 1) : fallback;
    return GlassTuning(
      offTransparency: number(
        value['offTransparency'],
        GlassTuning.defaultOffTransparency,
      ),
      blurStrength: number(
        value['blurStrength'],
        GlassTuning.defaultBlurStrength,
      ),
      blurTransparency: number(
        value['blurTransparency'],
        GlassTuning.defaultTransparency,
      ),
      liquidStrength: number(
        value['liquidStrength'],
        GlassTuning.defaultLiquidStrength,
      ),
      liquidTransparency: number(
        value['liquidTransparency'],
        GlassTuning.defaultTransparency,
      ),
    );
  }

  @override
  Future<void> saveGlassTuning(GlassTuning tuning) async {
    final raw = await _read();
    raw['glassTuning'] = {
      'offTransparency': tuning.offTransparency,
      'blurStrength': tuning.blurStrength,
      'blurTransparency': tuning.blurTransparency,
      'liquidStrength': tuning.liquidStrength,
      'liquidTransparency': tuning.liquidTransparency,
    };
    await _write(raw);
  }

  @override
  Future<StatsBasis> loadStatsBasis() async {
    final raw = await _read();
    final name = raw['statsBasis'];
    if (name is! String) return StatsBasis.economic;
    return StatsBasis.values.asNameMap()[name] ?? StatsBasis.economic;
  }

  @override
  Future<void> saveStatsBasis(StatsBasis basis) async {
    final raw = await _read();
    raw['statsBasis'] = basis.name;
    await _write(raw);
  }

  @override
  Future<DateTime?> loadIosOnboardingCompletedAt() async {
    final raw = await _read();
    final value = raw['iosOnboardingCompletedAt'];
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  @override
  Future<void> saveIosOnboardingCompletedAt(DateTime at) async {
    final raw = await _read();
    raw['iosOnboardingCompletedAt'] = at.toIso8601String();
    await _write(raw);
  }

  @override
  Future<DateTime?> loadAndroidPermissionSetupCompletedAt() async {
    final raw = await _read();
    final value = raw['androidPermissionSetupCompletedAt'];
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  @override
  Future<void> saveAndroidPermissionSetupCompletedAt(DateTime at) async {
    final raw = await _read();
    raw['androidPermissionSetupCompletedAt'] = at.toIso8601String();
    await _write(raw);
  }

  @override
  Future<bool> loadAutoRecognizePasswords() async =>
      _readBool('autoRecognizePasswords', true);

  @override
  Future<void> saveAutoRecognizePasswords(bool enabled) async {
    final raw = await _read();
    raw['autoRecognizePasswords'] = enabled;
    await _write(raw);
  }

  @override
  Future<bool?> loadAccountTrackingEnabled() async {
    final raw = await _read();
    final value = raw['accountTrackingEnabled'];
    return value is bool ? value : null;
  }

  @override
  Future<void> saveAccountTrackingEnabled(bool enabled) async {
    final raw = await _read();
    raw['accountTrackingEnabled'] = enabled;
    await _write(raw);
  }

  @override
  Future<int> loadBillArchiveRecoveryVersion() async {
    final raw = await _read();
    final value = raw['billArchiveRecoveryVersion'];
    return value is int ? value : 0;
  }

  @override
  Future<void> saveBillArchiveRecoveryVersion(int version) async {
    final raw = await _read();
    raw['billArchiveRecoveryVersion'] = version;
    await _write(raw);
  }

  @override
  Future<PrivacyConsent?> loadPrivacyConsent() async {
    final raw = await _read();
    final value = raw['privacyConsent'];
    if (value is! Map) return null;
    final version = value['version'];
    final acceptedAt = DateTime.tryParse('${value['acceptedAt'] ?? ''}');
    final sensitiveAt = DateTime.tryParse(
      '${value['sensitiveAcceptedAt'] ?? ''}',
    );
    if (version is! String || acceptedAt == null || sensitiveAt == null) {
      return null;
    }
    return PrivacyConsent(
      policyVersion: version,
      acceptedAt: acceptedAt,
      sensitiveAcceptedAt: sensitiveAt,
    );
  }

  @override
  Future<void> savePrivacyConsent(PrivacyConsent? consent) async {
    final raw = await _read();
    if (consent == null) {
      raw.remove('privacyConsent');
    } else {
      raw['privacyConsent'] = {
        'version': consent.policyVersion,
        'acceptedAt': consent.acceptedAt.toIso8601String(),
        'sensitiveAcceptedAt': consent.sensitiveAcceptedAt.toIso8601String(),
      };
    }
    await _write(raw);
  }

  @override
  Future<String?> loadPrivacyDeclinedVersion() async {
    final raw = await _read();
    final value = raw['privacyDeclinedVersion'];
    return value is String ? value : null;
  }

  @override
  Future<void> savePrivacyDeclinedVersion(String? version) async {
    final raw = await _read();
    if (version == null) {
      raw.remove('privacyDeclinedVersion');
    } else {
      raw['privacyDeclinedVersion'] = version;
    }
    await _write(raw);
  }

  @override
  Future<bool> loadPageReadEnabled() async =>
      _readBool('pageReadEnabled', false);

  @override
  Future<void> savePageReadEnabled(bool enabled) async {
    final raw = await _read();
    raw['pageReadEnabled'] = enabled;
    await _write(raw);
  }

  @override
  Future<bool> loadPageOcrEnabled() async => _readBool('pageOcrEnabled', false);

  @override
  Future<void> savePageOcrEnabled(bool enabled) async {
    final raw = await _read();
    raw['pageOcrEnabled'] = enabled;
    await _write(raw);
  }

  @override
  Future<bool> loadAutoOpenCaptureReview() async =>
      _readBool('autoOpenCaptureReview', false);

  @override
  Future<void> saveAutoOpenCaptureReview(bool enabled) async {
    final raw = await _read();
    raw['autoOpenCaptureReview'] = enabled;
    await _write(raw);
  }

  @override
  Future<Set<String>> loadReadTodoIds() async {
    final raw = await _read();
    final saved = raw['readTodoIds'];
    if (saved is! List) return {};
    return {
      for (final id in saved)
        if (id is String) id,
    };
  }

  @override
  Future<void> saveReadTodoIds(Set<String> ids) async {
    final raw = await _read();
    raw['readTodoIds'] = ids.toList()..sort();
    await _write(raw);
  }

  @override
  Future<String?> loadHomeStrips() async {
    final value = (await _read())['homeStrips'];
    return value is String && value.isNotEmpty ? value : null;
  }

  @override
  Future<void> saveHomeStrips(String json) async {
    final raw = await _read();
    raw['homeStrips'] = json;
    await _write(raw);
  }

  @override
  Future<String?> loadHomeBudgetRef() async {
    final value = (await _read())['homeBudgetRef'];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> saveHomeBudgetRef(String? ref) async {
    final raw = await _read();
    final trimmed = ref?.trim() ?? '';
    if (trimmed.isEmpty) {
      raw.remove('homeBudgetRef');
    } else {
      raw['homeBudgetRef'] = trimmed;
    }
    await _write(raw);
  }

  @override
  Future<Set<TrayPage>?> loadTrayPages() async {
    final raw = await _read();
    final names = TrayPage.values.asNameMap();
    final current = raw['trayPagesV2'];
    if (current is List) {
      return {
        for (final name in current)
          if (name is String &&
              names[name] != null &&
              TrayPage.pinnable.contains(names[name]))
            names[name]!,
      };
    }
    final legacy = raw['trayPages'];
    if (legacy is List) {
      // 旧版托盘：规划常驻，计划管理 / 周期管理作为可加入页。新分类把这些
      // 合并成收入 / 分配两页，迁移时保留账户与设置的选择并补上默认页。
      final migrated = {TrayPage.income, TrayPage.allocation, TrayPage.debts};
      for (final name in legacy) {
        if (name == 'accounts') migrated.add(TrayPage.accounts);
        if (name == 'settings') migrated.add(TrayPage.settings);
      }
      return migrated;
    }
    return null;
  }

  @override
  Future<void> saveTrayPages(Set<TrayPage> pages) async {
    final raw = await _read();
    raw.remove('trayPages');
    raw['trayPagesV2'] = [
      for (final page in TrayPage.pinnable)
        if (pages.contains(page)) page.name,
    ];
    await _write(raw);
  }

  Future<bool> _readBool(String key, bool fallback) async {
    final raw = await _read();
    final value = raw[key];
    return value is bool ? value : fallback;
  }

  Future<Map<String, Object?>> _read() async {
    if (!await _file.exists()) return {};
    try {
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! Map) return {};
      return raw.cast<String, Object?>();
    } on Object {
      return {};
    }
  }

  Future<void> _write(Map<String, Object?> payload) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(payload), flush: true);
    try {
      await tmp.rename(_file.path);
    } on FileSystemException {
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
    }
  }
}

/// 测试与无持久化场景用的内存实现。
///
/// 默认视为已同意隐私政策，避免所有界面测试都要先过同意页；测试同意流程时
/// 传 `consented: false`。
final class MemoryUiPrefsStore implements UiPrefsStore {
  MemoryUiPrefsStore({
    Set<TxnNotifyType>? enabled,
    this._theme = ThemePreference.system,
    this._themeId,
    this._iosOnboardingCompletedAt,
    bool consented = true,
    this._pageReadEnabled = false,
    this._pageOcrEnabled = false,
    PrivacyConsent? privacyConsent,
  }) : _enabled = {...(enabled ?? TxnNotifyType.values)},
       _privacyConsent = consented
           ? (privacyConsent ??
                 PrivacyConsent(
                   policyVersion: privacyPolicyVersion,
                   acceptedAt: DateTime.utc(2026, 11, 17),
                   sensitiveAcceptedAt: DateTime.utc(2026, 11, 17),
                 ))
           : null;

  Set<TxnNotifyType> _enabled;
  ThemePreference _theme;
  String? _themeId;
  PageShell pageShell = PageShell.tray;
  DateTime? _iosOnboardingCompletedAt;
  PrivacyConsent? _privacyConsent;
  String? _privacyDeclinedVersion;
  bool _pageReadEnabled;
  bool _pageOcrEnabled;

  bool autoRecognizePasswords = true;
  bool? accountTrackingEnabled;
  bool autoOpenCaptureReview = false;
  int billArchiveRecoveryVersion = 0;
  DateTime? androidPermissionSetupCompletedAt;

  @override
  Future<Set<TxnNotifyType>> loadNotificationTypes() async => {..._enabled};

  @override
  Future<void> saveNotificationTypes(Set<TxnNotifyType> enabled) async {
    _enabled = {...enabled};
  }

  @override
  Future<ThemePreference> loadTheme() async => _theme;

  @override
  Future<void> saveTheme(ThemePreference theme) async => _theme = theme;

  @override
  Future<String?> loadThemeId() async => _themeId;

  @override
  Future<void> saveThemeId(String? id) async {
    final trimmed = id?.trim() ?? '';
    _themeId = trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<PageShell> loadPageShell() async => pageShell;

  @override
  Future<void> savePageShell(PageShell shell) async => pageShell = shell;

  TxnViewMode txnsViewMode = TxnViewMode.detail;

  @override
  Future<TxnViewMode> loadTxnsViewMode() async => txnsViewMode;

  @override
  Future<void> saveTxnsViewMode(TxnViewMode mode) async => txnsViewMode = mode;

  GlassEffectMode glassEffectMode = GlassEffectMode.regular;
  double liquidGlassStrength = defaultLiquidGlassStrength;
  GlassTuning glassTuning = GlassTuning.defaults;

  @override
  Future<GlassEffectMode> loadGlassEffectMode() async => glassEffectMode;

  @override
  Future<void> saveGlassEffectMode(GlassEffectMode mode) async =>
      glassEffectMode = mode;

  @override
  Future<double> loadLiquidGlassStrength() async => liquidGlassStrength;

  @override
  Future<void> saveLiquidGlassStrength(double strength) async =>
      liquidGlassStrength = strength.clamp(0.0, 1.0).toDouble();

  @override
  Future<GlassTuning> loadGlassTuning() async => glassTuning;

  @override
  Future<void> saveGlassTuning(GlassTuning tuning) async =>
      glassTuning = tuning;

  StatsBasis statsBasis = StatsBasis.economic;

  @override
  Future<StatsBasis> loadStatsBasis() async => statsBasis;

  @override
  Future<void> saveStatsBasis(StatsBasis basis) async => statsBasis = basis;

  @override
  Future<DateTime?> loadIosOnboardingCompletedAt() async =>
      _iosOnboardingCompletedAt;

  @override
  Future<void> saveIosOnboardingCompletedAt(DateTime at) async =>
      _iosOnboardingCompletedAt = at;

  @override
  Future<DateTime?> loadAndroidPermissionSetupCompletedAt() async =>
      androidPermissionSetupCompletedAt;

  @override
  Future<void> saveAndroidPermissionSetupCompletedAt(DateTime at) async =>
      androidPermissionSetupCompletedAt = at;

  @override
  Future<bool> loadAutoRecognizePasswords() async => autoRecognizePasswords;

  @override
  Future<void> saveAutoRecognizePasswords(bool enabled) async =>
      autoRecognizePasswords = enabled;

  @override
  Future<bool?> loadAccountTrackingEnabled() async => accountTrackingEnabled;

  @override
  Future<void> saveAccountTrackingEnabled(bool enabled) async =>
      accountTrackingEnabled = enabled;

  @override
  Future<int> loadBillArchiveRecoveryVersion() async =>
      billArchiveRecoveryVersion;

  @override
  Future<void> saveBillArchiveRecoveryVersion(int version) async =>
      billArchiveRecoveryVersion = version;

  @override
  Future<PrivacyConsent?> loadPrivacyConsent() async => _privacyConsent;

  @override
  Future<void> savePrivacyConsent(PrivacyConsent? consent) async =>
      _privacyConsent = consent;

  @override
  Future<String?> loadPrivacyDeclinedVersion() async => _privacyDeclinedVersion;

  @override
  Future<void> savePrivacyDeclinedVersion(String? version) async =>
      _privacyDeclinedVersion = version;

  @override
  Future<bool> loadPageReadEnabled() async => _pageReadEnabled;

  @override
  Future<void> savePageReadEnabled(bool enabled) async =>
      _pageReadEnabled = enabled;

  @override
  Future<bool> loadPageOcrEnabled() async => _pageOcrEnabled;

  @override
  Future<void> savePageOcrEnabled(bool enabled) async =>
      _pageOcrEnabled = enabled;

  @override
  Future<bool> loadAutoOpenCaptureReview() async => autoOpenCaptureReview;

  @override
  Future<void> saveAutoOpenCaptureReview(bool enabled) async =>
      autoOpenCaptureReview = enabled;

  Set<String> readTodoIds = {};

  @override
  Future<Set<String>> loadReadTodoIds() async => {...readTodoIds};

  @override
  Future<void> saveReadTodoIds(Set<String> ids) async => readTodoIds = {...ids};

  String? homeStripsJson;

  @override
  Future<String?> loadHomeStrips() async => homeStripsJson;

  @override
  Future<void> saveHomeStrips(String json) async => homeStripsJson = json;

  String? homeBudgetRef;

  @override
  Future<String?> loadHomeBudgetRef() async => homeBudgetRef;

  @override
  Future<void> saveHomeBudgetRef(String? ref) async => homeBudgetRef = ref;

  /// null 表示未配置，读默认托盘；空集合表示只剩首页。
  Set<TrayPage>? trayPages;

  @override
  Future<Set<TrayPage>?> loadTrayPages() async =>
      trayPages == null ? null : {...trayPages!};

  @override
  Future<void> saveTrayPages(Set<TrayPage> pages) async {
    trayPages = {
      for (final page in TrayPage.pinnable)
        if (pages.contains(page)) page,
    };
  }
}
