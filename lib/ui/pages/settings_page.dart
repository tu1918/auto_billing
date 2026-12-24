import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/app_filing.dart';
import '../../core/money.dart';
import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/replay_wechat_transfers.dart';
import '../../application/usecases/theme_extensions.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../application/usecases/total_funds.dart';
import '../../application/usecases/income_leverage.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/page_shell.dart';
import '../../ports/device_bridge.dart';
import '../../ports/local_data.dart';
import '../../ports/theme_extensions.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import '../widgets/glass_effect.dart';
import '../theme/brand_colors.dart';
import '../theme/ledger_theme.dart';
import '../widgets/background_keep_alive_card.dart';
import '../widgets/capture_status_card.dart';
import '../widgets/page_extension_card.dart';
import 'theme_pack_page.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import 'categories_page.dart';
import 'ios_onboarding_page.dart';
import '../widgets/ledger_selection_page.dart';
import 'privacy_consent_page.dart';
import 'privacy_policy_page.dart';
import 'new_txn_notification_settings_page.dart';
import 'app_defaults_settings_page.dart';
import 'data_management_settings_page.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/settings_badge_icon.dart';
import '../widgets/settings_control_rows.dart';

/// 设置：按「自动记账 / 高级 / 本地数据」分组。
/// 维护与诊断入口只在 debug 包出现，release 包不展示给普通用户。
final class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.opCount,
    required this.dataDirectory,
    required this.device,
    this.capture,
    this.localData,
    this.notifier,
    this.uiPrefs,
    this.themePreference = ThemePreference.system,
    this.onThemeChanged,
    this.themePacks,
    this.themeId,
    this.onThemePackChanged,
    this.resolveThemeFont,
    this.onStartThemeEdit,
    this.statsBasis = StatsBasis.economic,
    this.onStatsBasisChanged,
    this.onGlassModeChanged,
    this.onLiquidGlassStrengthChanged,
    this.pageExtensions,
    this.session,
    this.accountPrefs,
    this.accountTrackingEnabled = true,
    this.onChanged,
    this.onImport,
    this.onReload,
    this.reloading = false,
    this.showAppBar = true,
    this.showMaintenance = kDebugMode,
    this.contentTopInset = 0,
  });

  final int opCount;
  final String dataDirectory;
  final DeviceBridge device;
  final CaptureRunner? capture;
  final LocalData? localData;
  final TxnNotifier? notifier;
  final UiPrefsUseCase? uiPrefs;
  final ThemePreference themePreference;
  final ValueChanged<ThemePreference>? onThemeChanged;
  final ThemeExtensionService? themePacks;
  final String? themeId;
  final Future<bool> Function(String? id)? onThemePackChanged;
  final ThemeFontResolver? resolveThemeFont;

  /// 进入整页背景编辑；背景只在这里配置。
  final VoidCallback? onStartThemeEdit;
  final StatsBasis statsBasis;
  final ValueChanged<StatsBasis>? onStatsBasisChanged;

  /// 常规 / 液态玻璃；null 时仍可切换，只改 Scope 不落盘（用于预览）。
  final Future<bool> Function(GlassEffectMode)? onGlassModeChanged;
  final Future<bool> Function(double)? onLiquidGlassStrengthChanged;
  final PageExtensionService? pageExtensions;
  final LedgerSession? session;
  final AccountPrefsUseCase? accountPrefs;
  final bool accountTrackingEnabled;
  final VoidCallback? onChanged;
  final VoidCallback? onImport;
  final VoidCallback? onReload;
  final bool reloading;

  /// 作为首页页签嵌入时不重复画 AppBar。
  final bool showAppBar;
  final bool showMaintenance;
  final double contentTopInset;

  Future<bool> _changeTheme(BuildContext context, ThemePreference theme) async {
    final previous = themePreference;
    onThemeChanged?.call(theme);
    try {
      await uiPrefs?.setTheme(theme);
      return true;
    } catch (error) {
      onThemeChanged?.call(previous);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存主题失败：$error')));
      }
      return false;
    }
  }

  Future<bool> _changePageShell(BuildContext context, PageShell shell) async {
    try {
      await uiPrefs?.setPageShell(shell);
      onChanged?.call();
      return true;
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存导航栏设置失败：$error')));
      }
      return false;
    }
  }

  Future<bool> _changeGlassEffect(
    BuildContext context,
    GlassEffectMode mode,
  ) async {
    // 没有 uiPrefs 时（未同意隐私的预览页）不做持久化，仅更新 Scope。
    if (uiPrefs == null) {
      GlassEffectScope.notifierOf(context)?.value = mode;
      return true;
    }
    try {
      // 有根部回调时由根部落盘；独立使用（测试 / 预览）时直接写偏好。
      final saved = onGlassModeChanged == null
          ? await uiPrefs!.setGlassEffectMode(mode).then((_) => true)
          : await onGlassModeChanged!(mode);
      if (!saved && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存玻璃效果失败')));
      }
      return saved;
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存玻璃效果失败：$error')));
      }
      return false;
    }
  }

  Future<bool> _changeLiquidGlassStrength(
    BuildContext context,
    double strength,
  ) async {
    if (uiPrefs == null) {
      onLiquidGlassStrengthChanged?.call(strength);
      return true;
    }
    try {
      final saved = onLiquidGlassStrengthChanged == null
          ? await uiPrefs!.setLiquidGlassStrength(strength).then((_) => true)
          : await onLiquidGlassStrengthChanged!(strength);
      if (!saved && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存液态玻璃强度失败')));
      }
      return saved;
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存液态玻璃强度失败：$error')));
      }
      return false;
    }
  }

  Future<void> _openPaymentShortcutSetup(BuildContext context) async {
    try {
      await device.openPaymentShortcutSetup();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打开快捷指令失败：$error')));
      }
    }
  }

  Future<bool> _changeStatsBasis(BuildContext context, StatsBasis basis) async {
    final previous = statsBasis;
    onStatsBasisChanged?.call(basis);
    try {
      await uiPrefs?.setStatsBasis(basis);
      return true;
    } catch (error) {
      onStatsBasisChanged?.call(previous);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存统计口径失败：$error')));
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final showDataManagement = localData != null;
    final showAdvanced =
        pageExtensions != null ||
        showDataManagement ||
        (showMaintenance && session != null) ||
        capture != null ||
        uiPrefs != null;
    // 未同意隐私政策时，不展示任何尚未开启的采集/保活权限，避免诱导授权。
    final showCapturePermissions = uiPrefs?.privacyAccepted ?? true;
    final appearanceRows = <Widget>[
      _ThemeCard(
        value: themePreference,
        onChanged: (value) => _changeTheme(context, value),
      ),
      if (uiPrefs != null)
        _PageShellCard(
          value: uiPrefs!.pageShell,
          onChanged: (value) => _changePageShell(context, value),
        ),
      if (uiPrefs != null)
        _GlassEffectCard(
          onChanged: (value) => _changeGlassEffect(context, value),
          onStrengthChanged: (value) =>
              _changeLiquidGlassStrength(context, value),
        ),
      if (onStartThemeEdit != null)
        LedgerListTile(
          key: const ValueKey('settings-background-entry'),
          leading: const _SettingsIcon(
            Icons.wallpaper_outlined,
            SettingsIconColors.green,
          ),
          title: Text('应用背景', style: theme.settingsCardTitle),
          trailing: const Icon(Icons.chevron_right),
          dense: true,
          onTap: onStartThemeEdit,
        ),
      if (themePacks != null)
        LedgerListTile(
          key: const ValueKey('theme-pack-entry'),
          leading: const _SettingsIcon(
            Icons.palette_outlined,
            SettingsIconColors.purple,
          ),
          title: Text('主题包', style: theme.settingsCardTitle),
          trailing: const _ValueChevron('管理'),
          dense: true,
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ThemePackPage(
                  service: themePacks!,
                  device: device,
                  currentId: themeId,
                  dataDirectory: dataDirectory,
                  onSelected: onThemePackChanged ?? (_) async => false,
                  resolveFont: resolveThemeFont,
                  onCustomize: onStartThemeEdit,
                ),
              ),
            );
            onChanged?.call();
          },
        ),
    ];

    return Scaffold(
      appBar: showAppBar ? const LedgerAppBar(title: Text('设置')) : null,
      body: ListView(
        key: const ValueKey('settings-list'),
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8 + contentTopInset,
          spacing.pagePadding,
          showAppBar ? 40 : 112,
        ),
        children: [
          const _SectionHeader('外观'),
          LedgerGlassCard(
            key: uiPrefs == null
                ? null
                : const ValueKey('settings-appearance-controls'),
            pill: appearanceRows.length == 1,
            child: Column(children: _rowGroup(theme, appearanceRows)),
          ),
          if (onImport != null) ...[
            const _SectionHeader('账单'),
            LedgerGlassCard(
              key: const ValueKey('settings-import-card'),
              pill: true,
              child: LedgerListTile(
                leading: const _SettingsIcon(
                  Icons.file_download_outlined,
                  SettingsIconColors.orange,
                ),
                title: Text('账单导入', style: theme.settingsCardTitle),
                trailing: const Icon(Icons.chevron_right),
                dense: true,
                onTap: onImport,
              ),
            ),
          ],
          if (session != null) ...[
            const _SectionHeader('账本'),
            LedgerGlassCard(
              child: Column(
                children: _rowGroup(theme, [
                  LedgerListTile(
                    key: const ValueKey('settings-categories'),
                    leading: const _SettingsIcon(
                      Icons.category_outlined,
                      SettingsIconColors.green,
                    ),
                    title: Text('收支类型', style: theme.settingsCardTitle),
                    trailing: const Icon(Icons.chevron_right),
                    dense: true,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => CategoriesPage(
                          session: session!,
                          onChanged: onChanged,
                        ),
                      ),
                    ),
                  ),
                  if (!accountTrackingEnabled ||
                      session!.view.accounts.isEmpty)
                    _TotalFundsBaselineRow(
                      session: session!,
                      onChanged: onChanged,
                    ),
                  _IncomeLeverageLimitRow(
                    session: session!,
                    onChanged: onChanged,
                  ),
                  if (accountTrackingEnabled)
                    _StatsBasisCard(
                      value: statsBasis,
                      onChanged: (value) => _changeStatsBasis(context, value),
                    ),
                ]),
              ),
            ),
          ],
          const _SectionHeader('自动记账'),
          if (capture != null &&
              defaultTargetPlatform != TargetPlatform.iOS &&
              uiPrefs != null &&
              !uiPrefs!.privacyAccepted) ...[
            _ConsentCtaCard(
              prefs: uiPrefs!,
              capture: capture!,
              onChanged: onChanged,
            ),
            const SizedBox(height: 12),
          ],
          if (showCapturePermissions) ...[
            if (notifier != null && uiPrefs != null) ...[
              _NotificationSettingsEntry(notifier: notifier!, prefs: uiPrefs!),
              const SizedBox(height: 12),
            ],
            if (defaultTargetPlatform == TargetPlatform.iOS) ...[
              LedgerGlassCard(
                key: const ValueKey('settings-ios-shortcut-setup'),
                pill: true,
                child: LedgerListTile(
                  key: const ValueKey('settings-ios-shortcut-setup-button'),
                  leading: const _SettingsIcon(
                    Icons.bolt_outlined,
                    SettingsIconColors.blue,
                  ),
                  title: Text('支付截图快捷指令', style: theme.settingsCardTitle),
                  subtitle: const Text('获取当前 App → 截屏 → 寄己记识别'),
                  trailing: const _ValueChevron('一键配置'),
                  dense: true,
                  onTap: () => _openPaymentShortcutSetup(context),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (defaultTargetPlatform == TargetPlatform.iOS &&
                uiPrefs != null) ...[
              LedgerGlassCard(
                key: const ValueKey('settings-auto-open-capture-review'),
                child: Column(
                  children: [
                    _AutoOpenCaptureReviewRow(
                      prefs: uiPrefs!,
                      onChanged: onChanged,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (defaultTargetPlatform != TargetPlatform.iOS)
              BackgroundKeepAliveCard(bridge: device),
            if (accountTrackingEnabled &&
                session != null &&
                accountPrefs != null) ...[
              const SizedBox(height: 12),
              LedgerGlassCard(
                pill: true,
                child: LedgerListTile(
                  key: const ValueKey('settings-app-defaults-entry'),
                  leading: const _SettingsIcon(
                    Icons.apps_outlined,
                    SettingsIconColors.teal,
                  ),
                  title: Text('按应用设置默认账户', style: theme.settingsCardTitle),
                  trailing: const Icon(Icons.chevron_right),
                  dense: true,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AppDefaultsSettingsPage(
                        session: session!,
                        prefs: accountPrefs!,
                        extensions: pageExtensions?.extensions ?? const [],
                        onChanged: onChanged,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
          if (showAdvanced) ...[
            const _SectionHeader('高级'),
            if (capture != null ||
                defaultTargetPlatform == TargetPlatform.iOS ||
                uiPrefs != null) ...[
              LedgerGlassCard(
                key: const ValueKey('settings-advanced-automation'),
                child: Column(
                  children: _rowGroup(theme, [
                    if (capture != null)
                      CaptureStatusCard(runner: capture!, embedded: true),
                    if (defaultTargetPlatform == TargetPlatform.iOS)
                      LedgerListTile(
                        leading: const _SettingsIcon(
                          Icons.phone_iphone_outlined,
                          SettingsIconColors.blue,
                        ),
                        title: Text(
                          'iOS 自动化进阶',
                          style: theme.settingsCardTitle,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        dense: true,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => IosOnboardingPage(
                              device: device,
                              notifier: notifier,
                              advancedSetup: true,
                              onDone: () async {
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    if (uiPrefs != null)
                      _AccountTrackingRow(
                        prefs: uiPrefs!,
                        enabled: accountTrackingEnabled,
                        onChanged: onChanged,
                      ),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (pageExtensions != null &&
                defaultTargetPlatform != TargetPlatform.iOS) ...[
              PageExtensionCard(
                service: pageExtensions!,
                device: device,
                prefs: uiPrefs,
                onChanged: onChanged,
              ),
              const SizedBox(height: 12),
            ],
            if (showDataManagement)
              LedgerGlassCard(
                pill: true,
                child: LedgerListTile(
                  key: const ValueKey('settings-data-management-entry'),
                  leading: const _SettingsIcon(
                    Icons.storage_outlined,
                    SettingsIconColors.gray,
                  ),
                  title: Text('数据管理', style: theme.settingsCardTitle),
                  trailing: const Icon(Icons.chevron_right),
                  dense: true,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DataManagementSettingsPage(
                        localData: localData!,
                        device: device,
                        capture: capture,
                      ),
                    ),
                  ),
                ),
              ),
            if (showMaintenance && session != null) ...[
              if (showDataManagement) const SizedBox(height: 12),
              _WechatTransferReplayCard(
                session: session!,
                onChanged: onChanged,
              ),
            ],
          ],
          if (showMaintenance) ...[
            const _SectionHeader('本地数据'),
            if (onReload != null)
              LedgerGlassCard(
                pill: true,
                child: LedgerListTile(
                  leading: const _SettingsIcon(
                    Icons.refresh,
                    SettingsIconColors.gray,
                  ),
                  title: Text('重新处理流水', style: theme.settingsCardTitle),
                  trailing: reloading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  dense: true,
                  onTap: reloading ? null : onReload,
                ),
              ),
            if (onReload != null) const SizedBox(height: 12),
            _LocalDataCard(opCount: opCount, dataDirectory: dataDirectory),
          ],
          const SizedBox(height: 24),
          const _SectionHeader('隐私与合规'),
          _PrivacyCard(prefs: uiPrefs, capture: capture, onChanged: onChanged),
          const SizedBox(height: 24),
          _IcpFilingLine(device: device),
        ],
      ),
    );
  }
}

final class _AccountTrackingRow extends StatefulWidget {
  const _AccountTrackingRow({
    required this.prefs,
    required this.enabled,
    this.onChanged,
  });

  final UiPrefsUseCase prefs;
  final bool enabled;
  final VoidCallback? onChanged;

  @override
  State<_AccountTrackingRow> createState() => _AccountTrackingRowState();
}

class _AccountTrackingRowState extends State<_AccountTrackingRow> {
  bool _busy = false;
  late bool _enabled = widget.enabled;

  @override
  void didUpdateWidget(covariant _AccountTrackingRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 上层功能快照仍按“重启生效”的契约更新；保存期间不让旧值反向覆盖。
    if (!_busy && widget.enabled != oldWidget.enabled) {
      _enabled = widget.enabled;
    }
  }

  Future<void> _toggle(bool enabled) async {
    if (_busy || enabled == _enabled) return;
    final previous = _enabled;
    setState(() {
      _busy = true;
      // 开关先反映用户意图，能力面重建仍等待下一次启动。
      _enabled = enabled;
    });
    try {
      await widget.prefs.setAccountTrackingEnabled(enabled);
      widget.onChanged?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('资金追踪将在重启后生效')));
    } catch (error) {
      if (mounted) {
        setState(() => _enabled = previous);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存资金追踪设置失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LedgerSwitchListTile(
        controlKey: const ValueKey('settings-account-tracking'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        liquid: true,
        value: _enabled,
        onChanged: _busy ? null : _toggle,
        leading: const _SettingsIcon(
          Icons.account_balance_wallet_outlined,
          SettingsIconColors.teal,
        ),
        title: Text('启用资金追踪', style: theme.settingsCardTitle),
      ),
    );
  }
}

final class _AutoOpenCaptureReviewRow extends StatefulWidget {
  const _AutoOpenCaptureReviewRow({required this.prefs, this.onChanged});

  final UiPrefsUseCase prefs;
  final VoidCallback? onChanged;

  @override
  State<_AutoOpenCaptureReviewRow> createState() =>
      _AutoOpenCaptureReviewRowState();
}

class _AutoOpenCaptureReviewRowState extends State<_AutoOpenCaptureReviewRow> {
  bool _busy = false;

  Future<void> _toggle(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.prefs.setAutoOpenCaptureReview(enabled);
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存自动进入设置失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LedgerSwitchListTile(
        controlKey: const ValueKey('settings-auto-open-capture-review-switch'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        liquid: true,
        value: widget.prefs.autoOpenCaptureReview,
        onChanged: _busy ? null : _toggle,
        leading: const _SettingsIcon(
          Icons.open_in_new_outlined,
          SettingsIconColors.blue,
        ),
        title: Text('识别后自动打开应用', style: theme.settingsCardTitle),
      ),
    );
  }
}

final class _ThemeCard extends StatefulWidget {
  const _ThemeCard({required this.value, required this.onChanged});

  final ThemePreference value;
  final Future<bool> Function(ThemePreference) onChanged;

  @override
  State<_ThemeCard> createState() => _ThemeCardState();
}

class _ThemeCardState extends State<_ThemeCard> {
  late ThemePreference _value = widget.value;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _ThemeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving && widget.value != oldWidget.value) _value = widget.value;
  }

  String get _label => switch (_value) {
    ThemePreference.system => '跟随系统',
    ThemePreference.light => '白昼模式',
    ThemePreference.dark => '暗夜模式',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerListTile(
      key: const ValueKey('settings-theme-choice'),
      leading: const _SettingsIcon(
        Icons.palette_outlined,
        SettingsIconColors.purple,
      ),
      title: Text('主题', style: theme.settingsCardTitle),
      trailing: _ValueChevron(_label),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LedgerSelectionPage<ThemePreference>(
            title: '主题',
            currentValue: _value,
            onSelected: (value) async {
              if (_saving || value == _value) return value == _value;
              final previous = _value;
              setState(() {
                _saving = true;
                _value = value;
              });
              final saved = await widget.onChanged(value);
              if (!mounted) return saved;
              setState(() {
                _saving = false;
                if (!saved) _value = previous;
              });
              return saved;
            },
            options: const [
              LedgerSelectionOption(
                value: ThemePreference.system,
                label: '跟随系统',
              ),
              LedgerSelectionOption(
                value: ThemePreference.light,
                label: '白昼模式',
              ),
              LedgerSelectionOption(value: ThemePreference.dark, label: '暗夜模式'),
            ],
          ),
        ),
      ),
    );
  }
}

final class _PageShellCard extends StatefulWidget {
  const _PageShellCard({required this.value, required this.onChanged});

  final PageShell value;
  final Future<bool> Function(PageShell) onChanged;

  @override
  State<_PageShellCard> createState() => _PageShellCardState();
}

class _PageShellCardState extends State<_PageShellCard> {
  late PageShell _value = widget.value;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _PageShellCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving && widget.value != oldWidget.value) _value = widget.value;
  }

  String get _label => switch (_value) {
    PageShell.tray => '底部托盘',
    PageShell.topTabs => '顶部页签',
    PageShell.ios => '底部页签',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerListTile(
      key: const ValueKey('settings-page-shell-choice'),
      leading: const _SettingsIcon(
        Icons.dock_outlined,
        SettingsIconColors.blue,
      ),
      title: Text('导航栏', style: theme.settingsCardTitle),
      trailing: _ValueChevron(_label),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LedgerSelectionPage<PageShell>(
            title: '导航栏',
            currentValue: _value,
            onSelected: (value) async {
              if (_saving || value == _value) return value == _value;
              final previous = _value;
              setState(() {
                _saving = true;
                _value = value;
              });
              final saved = await widget.onChanged(value);
              if (!mounted) return saved;
              setState(() {
                _saving = false;
                if (!saved) _value = previous;
              });
              return saved;
            },
            options: const [
              LedgerSelectionOption(value: PageShell.tray, label: '底部托盘'),
              LedgerSelectionOption(value: PageShell.topTabs, label: '顶部页签'),
              LedgerSelectionOption(value: PageShell.ios, label: '底部页签'),
            ],
          ),
        ),
      ),
    );
  }
}

/// 底部托盘玻璃档位与液态强度；强度滑杆直接映射主题包三档光学参数。
final class _GlassEffectCard extends StatefulWidget {
  const _GlassEffectCard({
    required this.onChanged,
    required this.onStrengthChanged,
  });

  final Future<bool> Function(GlassEffectMode) onChanged;
  final Future<bool> Function(double) onStrengthChanged;

  @override
  State<_GlassEffectCard> createState() => _GlassEffectCardState();
}

class _GlassEffectCardState extends State<_GlassEffectCard> {
  double? _dragStartStrength;

  void _previewStrength(double value) {
    _dragStartStrength ??= LiquidGlassStrengthScope.maybeOf(context);
    LiquidGlassStrengthScope.notifierOf(context)?.value = value;
  }

  Future<void> _commitStrength(double value) async {
    final previous = _dragStartStrength ?? value;
    _dragStartStrength = null;
    final saved = await widget.onStrengthChanged(value);
    if (!saved && mounted) {
      LiquidGlassStrengthScope.notifierOf(context)?.value = previous;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mode = GlassEffectScope.maybeOf(context);
    final strength = LiquidGlassStrengthScope.maybeOf(context);
    return Column(
      key: const ValueKey('settings-glass-effect'),
      children: [
        LedgerListTile(
          key: const ValueKey('settings-glass-effect-choice'),
          leading: const _SettingsIcon(Icons.blur_on, SettingsIconColors.teal),
          title: Text('托盘玻璃', style: theme.settingsCardTitle),
          trailing: _ValueChevron(
            mode == GlassEffectMode.liquid ? '液态玻璃' : '常规',
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => LedgerSelectionPage<GlassEffectMode>(
                title: '托盘玻璃',
                currentValue: mode,
                onSelected: (value) async {
                  // 先取 Scope 引用，避免 await 之后跨 async gap 读 context。
                  final previous = GlassEffectScope.maybeOf(context);
                  final scope = GlassEffectScope.notifierOf(context);
                  if (value == GlassEffectMode.liquid) {
                    // 液态玻璃 GPU 占用高，开启前先确认性能与掉帧风险。
                    final confirmed = await _confirmLiquidRisk(context);
                    if (!confirmed) return false;
                  }
                  // 先切 Scope 让托盘立即响应；保存失败再回滚。
                  scope?.value = value;
                  final saved = await widget.onChanged(value);
                  if (!saved) {
                    scope?.value = previous;
                  }
                  return saved;
                },
                options: const [
                  LedgerSelectionOption(
                    value: GlassEffectMode.regular,
                    label: '常规',
                  ),
                  LedgerSelectionOption(
                    value: GlassEffectMode.liquid,
                    label: '液态玻璃',
                  ),
                ],
              ),
            ),
          ),
        ),
        if (mode == GlassEffectMode.liquid) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: SliderRow(
              key: const ValueKey('liquid-strength'),
              label: '液态玻璃强度',
              value: strength,
              min: 0,
              max: 1,
              divisions: 100,
              format: (value) => '${(value * 100).round()}%',
              onChanged: _previewStrength,
              onChangeEnd: _commitStrength,
            ),
          ),
        ],
      ],
    );
  }
}

/// 液态玻璃用着色器实时折射背后内容，GPU 占用较高；
/// 开启前需确认性能与掉帧风险。
Future<bool> _confirmLiquidRisk(BuildContext context) {
  return showLedgerDialog<bool>(
    context: context,
    builder: (dialogContext) => LedgerFormDialog(
      title: const Text('开启液态玻璃？'),
      confirmLabel: '开启',
      confirmKey: const ValueKey('liquid-glass-confirm'),
      onConfirm: () => Navigator.of(dialogContext).pop(true),
      child: const Text(
        '液态玻璃用着色器实时折射背后内容，GPU 占用较高，'
        '中低端设备可能出现掉帧、发热和耗电增加；'
        '设备不支持时会自动退回常规材质。随时可改回常规。',
      ),
    ),
  ).then((value) => value ?? false);
}

final class _StatsBasisCard extends StatefulWidget {
  const _StatsBasisCard({required this.value, required this.onChanged});

  final StatsBasis value;
  final Future<bool> Function(StatsBasis) onChanged;

  @override
  State<_StatsBasisCard> createState() => _StatsBasisCardState();
}

class _StatsBasisCardState extends State<_StatsBasisCard> {
  late StatsBasis _value = widget.value;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _StatsBasisCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving && widget.value != oldWidget.value) _value = widget.value;
  }

  String get _label => switch (_value) {
    StatsBasis.economic => '经济实质',
    StatsBasis.cashFlow => '资金池现金',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerListTile(
      key: const ValueKey('settings-stats-basis'),
      leading: const _SettingsIcon(
        Icons.calculate_outlined,
        SettingsIconColors.teal,
      ),
      title: Text('统计口径', style: theme.settingsCardTitle),
      trailing: _ValueChevron(_label),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LedgerSelectionPage<StatsBasis>(
            title: '统计口径',
            currentValue: _value,
            onSelected: (value) async {
              if (_saving || value == _value) return value == _value;
              final previous = _value;
              setState(() {
                _saving = true;
                _value = value;
              });
              final saved = await widget.onChanged(value);
              if (!mounted) return saved;
              setState(() {
                _saving = false;
                if (!saved) _value = previous;
              });
              return saved;
            },
            options: const [
              LedgerSelectionOption(
                value: StatsBasis.economic,
                label: '经济实质',
                description:
                    '支出 = 消费支出 + 结束垫付的未收回\n'
                    '收入 = 收入类流水\n'
                    '收回垫付 = 0 收入\n'
                    '账户详情 = 现金流',
              ),
              LedgerSelectionOption(
                value: StatsBasis.cashFlow,
                label: '资金池现金',
                description:
                    '只统计常规账户实际进出\n'
                    '特殊账户消费不动资金池\n'
                    '还款 / 收款本金单列为结算\n'
                    '垫付、还款不再冒充消费',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 新流水提醒入口；平台不支持时隐藏，与设置页内部的处理保持一致。
final class _NotificationSettingsEntry extends StatefulWidget {
  const _NotificationSettingsEntry({
    required this.notifier,
    required this.prefs,
  });

  final TxnNotifier notifier;
  final UiPrefsUseCase prefs;

  @override
  State<_NotificationSettingsEntry> createState() =>
      _NotificationSettingsEntryState();
}

final class _NotificationSettingsEntryState
    extends State<_NotificationSettingsEntry>
    with WidgetsBindingObserver {
  late Future<NotifyState> _status = _loadStatus();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<NotifyState> _loadStatus() async {
    try {
      return await widget.notifier.status();
    } catch (_) {
      return NotifyState.denied;
    }
  }

  void _refresh() {
    if (!mounted) return;
    setState(() => _status = _loadStatus());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<NotifyState>(
      future: _status,
      builder: (context, snapshot) {
        if (snapshot.data == NotifyState.unsupported) {
          return const SizedBox.shrink();
        }
        return LedgerGlassCard(
          pill: true,
          child: LedgerListTile(
            key: const ValueKey('settings-notification-entry'),
            leading: const _SettingsIcon(
              Icons.notifications_outlined,
              SettingsIconColors.blue,
            ),
            title: Text('新流水提醒', style: theme.settingsCardTitle),
            trailing: const Icon(Icons.chevron_right),
            dense: true,
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NewTxnNotificationSettingsPage(
                    notifier: widget.notifier,
                    prefs: widget.prefs,
                  ),
                ),
              );
              _refresh();
            },
          ),
        );
      },
    );
  }
}

/// 同一分组下的设置行共用一张卡片；行间只做细分割线。
List<Widget> _rowGroup(ThemeData theme, List<Widget> rows) {
  final children = <Widget>[];
  for (final row in rows) {
    if (children.isNotEmpty) {
      children.add(
        Divider(
          height: 1,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      );
    }
    children.add(row);
  }
  return children;
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(title, style: theme.settingsSection),
    );
  }
}

/// 本机存储的技术信息，只在 debug 包用于排查。
class _LocalDataCard extends StatelessWidget {
  const _LocalDataCard({required this.opCount, required this.dataDirectory});

  final int opCount;
  final String dataDirectory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('op 记录 $opCount 条', style: theme.settingsItemTitle),
            const SizedBox(height: 8),
            Text('数据目录', style: theme.settingsItemTitle),
            SelectableText(
              dataDirectory,
              style: theme.settingsCaption?.copyWith(fontFamily: 'monospace'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 显式重放历史微信转账。默认不跑：旧 JSON 已把转出记在零钱上，
/// 重放后账户未知的转账会暂时离开流水，等用户在微信转账区块补账户。
class _WechatTransferReplayCard extends StatefulWidget {
  const _WechatTransferReplayCard({required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  State<_WechatTransferReplayCard> createState() =>
      _WechatTransferReplayCardState();
}

class _WechatTransferReplayCardState extends State<_WechatTransferReplayCard> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('重新解析历史微信转账？'),
        confirmLabel: '重新解析',
        onConfirm: () => Navigator.of(context).pop(true),
        child: Text(
          AccountTrackingScope.enabledOf(
                context,
                fallback: widget.session.config.accountTrackingEnabled,
              )
              ? '历史转出可能暂时离开流水，补上出账账户后会重新入账。'
              : '历史转出可能暂时离开流水，稍后补充完整后会重新入账。',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final count = await ReplayWechatTransfersUseCase(
        session: widget.session,
      )();
      if (!mounted) return;
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已重新解析 $count 条')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('重新解析失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('历史微信转账', style: theme.settingsCardTitle),
            const SizedBox(height: 12),
            LedgerGlassButton(
              onPressed: _busy ? null : _run,
              height: 40,
              child: Text(_busy ? '正在解析…' : '重新解析'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConsentCtaCard extends StatelessWidget {
  const _ConsentCtaCard({
    required this.prefs,
    required this.capture,
    this.onChanged,
  });

  final UiPrefsUseCase prefs;
  final CaptureRunner capture;
  final VoidCallback? onChanged;

  Future<void> _open(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PrivacyConsentPage(
          prefs: prefs,
          onAccepted: () async {
            if (context.mounted) Navigator.of(context).pop();
            capture.start();
            onChanged?.call();
          },
          onDeclined: () async {
            if (context.mounted) Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('自动记账未开启', style: theme.settingsCardTitle),
            const SizedBox(height: 12),
            LedgerGlassButton(
              onPressed: () => _open(context),
              height: 40,
              variant: LedgerGlassButtonVariant.prominent,
              child: const Text('阅读并同意'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrivacyCard extends StatefulWidget {
  const _PrivacyCard({
    required this.prefs,
    required this.capture,
    this.onChanged,
  });

  final UiPrefsUseCase? prefs;
  final CaptureRunner? capture;
  final VoidCallback? onChanged;

  @override
  State<_PrivacyCard> createState() => _PrivacyCardState();
}

class _PrivacyCardState extends State<_PrivacyCard> {
  bool _busy = false;

  Future<void> _revoke() async {
    final prefs = widget.prefs;
    if (prefs == null || _busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('撤回同意并关闭自动记账？'),
        confirmLabel: '撤回',
        onConfirm: () => Navigator.of(context).pop(true),
        child: const Text(
          '撤回后立即停止读取通知、短信与页面内容；已记入的流水保留。'
          '系统里的通知使用权与无障碍开关仍需在系统设置中关闭。',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await prefs.revokePrivacy();
      widget.capture?.stop();
      widget.onChanged?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已停止自动记账；可在系统设置中关闭无障碍与通知使用权')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('撤回失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showContact() {
    showLedgerDialog<void>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('投诉与联系'),
        confirmLabel: '知道了',
        showCancel: false,
        onConfirm: () => Navigator.of(context).pop(),
        child: const Text(
          '个人信息保护相关事宜可通过$privacyContact联系我们。\n\n'
          '也可以向网信、工信或市场监管部门投诉举报。',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = widget.prefs;
    final accepted = prefs?.privacyAccepted ?? false;
    return LedgerGlassCard(
      child: Column(
        children: [
          LedgerListTile(
            leading: _SettingsIcon(
              accepted
                  ? Icons.verified_user_outlined
                  : Icons.description_outlined,
              SettingsIconColors.blue,
            ),
            title: Text('隐私政策', style: theme.settingsCardTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PrivacyPolicyPage(),
              ),
            ),
          ),
          if (prefs != null && accepted) ...[
            const Divider(height: 1),
            LedgerListTile(
              key: const ValueKey('settings-revoke-consent'),
              leading: _SettingsIcon(
                Icons.pause_circle_outline,
                theme.colorScheme.error,
              ),
              title: Text('撤回同意并关闭自动记账', style: theme.settingsCardTitle),
              onTap: _busy ? null : _revoke,
            ),
          ],
          const Divider(height: 1),
          LedgerListTile(
            leading: const _SettingsIcon(
              Icons.support_agent_outlined,
              SettingsIconColors.gray,
            ),
            title: Text('投诉与联系', style: theme.settingsCardTitle),
            onTap: _showContact,
          ),
        ],
      ),
    );
  }
}

/// 设置页内部沿用统一彩色徽标；公共控件也可直接复用。
typedef _SettingsIcon = SettingsBadgeIcon;

/// 导航行右侧的「当前值 + chevron」（规范 §6.4）。
final class _ValueChevron extends StatelessWidget {
  const _ValueChevron(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.settingsCaption,
          ),
        ),
        const Icon(Icons.chevron_right),
      ],
    );
  }
}

/// 用户级默认账户（总资金）的基线入口：只在没有账户时展示。
final class _TotalFundsBaselineRow extends StatefulWidget {
  const _TotalFundsBaselineRow({required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  State<_TotalFundsBaselineRow> createState() => _TotalFundsBaselineRowState();
}

class _TotalFundsBaselineRowState extends State<_TotalFundsBaselineRow> {
  bool _busy = false;

  Future<void> _edit() async {
    if (_busy) return;
    final result = await showLedgerDialog<int>(
      context: context,
      builder: (_) => _TotalFundsBaselineDialog(
        initialCents: widget.session.view.totalFundsBaselineCents,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await SetTotalFundsBaselineUseCase(session: widget.session)(
        amountCents: result,
      );
      widget.onChanged?.call();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('总资金基线已更新')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('保存总资金基线失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseline = widget.session.view.totalFundsBaselineCents;
    return LedgerListTile(
      key: const ValueKey('settings-total-funds-baseline'),
      leading: const _SettingsIcon(
        Icons.savings_outlined,
        SettingsIconColors.teal,
      ),
      title: Text('总资金基线', style: theme.settingsCardTitle),
      subtitle: const Text('资金追踪未启用时按基线 + 流水推算总资金'),
      trailing: _ValueChevron('¥ ${Money(baseline)}'),
      dense: true,
      onTap: _busy ? null : _edit,
    );
  }
}

final class _TotalFundsBaselineDialog extends StatefulWidget {
  const _TotalFundsBaselineDialog({required this.initialCents});

  final int initialCents;

  @override
  State<_TotalFundsBaselineDialog> createState() =>
      _TotalFundsBaselineDialogState();
}

class _TotalFundsBaselineDialogState
    extends State<_TotalFundsBaselineDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: Money(widget.initialCents).toString(),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final money = Money.tryParse(_controller.text);
    if (money == null || money.cents < 0) {
      setState(() => _error = '请输入有效的金额');
      return;
    }
    Navigator.of(context).pop(money.cents);
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: const Text('总资金基线'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('total-funds-baseline-confirm'),
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('没有账户时，总资金 = 基线 + 基线之后的无账户流水。'),
          TextField(
            key: const ValueKey('total-funds-baseline-input'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '基线金额（元）',
              prefixText: '¥ ',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}

/// 支出预算的收入负债比上限入口（百分比，可配置）。
final class _IncomeLeverageLimitRow extends StatefulWidget {
  const _IncomeLeverageLimitRow({required this.session, this.onChanged});

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  State<_IncomeLeverageLimitRow> createState() =>
      _IncomeLeverageLimitRowState();
}

class _IncomeLeverageLimitRowState extends State<_IncomeLeverageLimitRow> {
  bool _busy = false;

  Future<void> _edit() async {
    if (_busy) return;
    final result = await showLedgerDialog<int>(
      context: context,
      builder: (_) => _IncomeLeverageLimitDialog(
        initialPercent: widget.session.view.incomeLeverageLimitPercent,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await SetIncomeLeverageLimitUseCase(session: widget.session)(
        percent: result,
      );
      widget.onChanged?.call();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('收入负债比上限已更新')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('保存收入负债比上限失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = widget.session.view.incomeLeverageLimitPercent;
    return LedgerListTile(
      key: const ValueKey('settings-income-leverage-limit'),
      leading: const _SettingsIcon(
        Icons.balance_outlined,
        SettingsIconColors.orange,
      ),
      title: Text('收入负债比上限', style: theme.settingsCardTitle),
      subtitle: const Text('超前金额占预期收入超过该比例时，保存支出预算需要确认或调拨'),
      trailing: _ValueChevron('$percent%'),
      dense: true,
      onTap: _busy ? null : _edit,
    );
  }
}

final class _IncomeLeverageLimitDialog extends StatefulWidget {
  const _IncomeLeverageLimitDialog({required this.initialPercent});

  final int initialPercent;

  @override
  State<_IncomeLeverageLimitDialog> createState() =>
      _IncomeLeverageLimitDialogState();
}

class _IncomeLeverageLimitDialogState
    extends State<_IncomeLeverageLimitDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialPercent.toString(),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final percent = int.tryParse(_controller.text.trim());
    if (percent == null || percent < 0 || percent > 100) {
      setState(() => _error = '请输入 0–100 的整数百分比');
      return;
    }
    Navigator.of(context).pop(percent);
  }

  @override
  Widget build(BuildContext context) {
    return LedgerFormDialog(
      title: const Text('收入负债比上限'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('income-leverage-limit-confirm'),
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '超前金额 = 把待保存的支出预算放进可支配曲线后，未来 12 个月最低点跌破 0 的部分；'
            '预期收入 = 窗口内确定性收入（没有收入计划时用最近 12 个月实际收入）。'
            '超过上限时可以二次确认，或从其他支出预算 / 支出计划调拨。',
          ),
          TextField(
            key: const ValueKey('income-leverage-limit-input'),
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '上限（%）',
              suffixText: '%',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}

/// 设置页底部的 App 备案号：工信部要求在 App 内悬挂备案号，点击跳工信部备案系统。
final class _IcpFilingLine extends StatelessWidget {
  const _IcpFilingLine({required this.device});

  final DeviceBridge device;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: TextButton(
        key: const ValueKey('settings-icp-filing'),
        onPressed: _open,
        style: TextButton.styleFrom(
          foregroundColor: theme.colorScheme.primary,
          textStyle: theme.settingsCaption,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        child: const Text(
          appIcpFilingNumber,
          style: TextStyle(decoration: TextDecoration.underline),
        ),
      ),
    );
  }

  Future<void> _open() async {
    try {
      await device.openUrl(appIcpFilingUrl);
    } catch (_) {
      // 打不开链接不影响设置页其它功能，平台侧会写诊断日志。
    }
  }
}
