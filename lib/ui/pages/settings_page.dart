import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/replay_wechat_transfers.dart';
import '../../application/usecases/theme_extensions.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/page_shell.dart';
import '../../ports/device_bridge.dart';
import '../../ports/local_data.dart';
import '../../ports/theme_extensions.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import '../widgets/glass_effect.dart';
import '../theme/ledger_theme.dart';
import '../widgets/app_defaults_card.dart';
import '../widgets/background_keep_alive_card.dart';
import '../widgets/capture_status_card.dart';
import '../widgets/new_txn_notification_card.dart';
import '../widgets/page_extension_card.dart';
import '../widgets/theme_pack_card.dart';
import '../theme/page_themes.dart';
import 'categories_page.dart';
import 'fab_settings_page.dart';
import 'ios_onboarding_page.dart';
import 'privacy_consent_page.dart';
import 'privacy_policy_page.dart';
import 'home_toolbar_settings_page.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';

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
    this.pageExtensions,
    this.session,
    this.accountPrefs,
    this.onChanged,
    this.onImport,
    this.onReload,
    this.reloading = false,
    this.showAppBar = true,
    this.showMaintenance = kDebugMode,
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

  /// 玻璃档位三选一；null 时仍可切换，只改 Scope 不落盘（用于预览）。
  final Future<bool> Function(GlassEffectMode)? onGlassModeChanged;
  final PageExtensionService? pageExtensions;
  final LedgerSession? session;
  final AccountPrefsUseCase? accountPrefs;
  final VoidCallback? onChanged;
  final VoidCallback? onImport;
  final VoidCallback? onReload;
  final bool reloading;

  /// 作为首页页签嵌入时不重复画 AppBar。
  final bool showAppBar;
  final bool showMaintenance;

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

  Future<bool> _changeGlassTuning(
    BuildContext context,
    GlassTuning tuning,
  ) async {
    GlassTuningScope.notifierOf(context)?.value = tuning;
    if (uiPrefs == null) return true;
    try {
      await uiPrefs!.setGlassTuning(tuning);
      return true;
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存玻璃参数失败：$error')));
      }
      return false;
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
        (showMaintenance && session != null);
    // 未同意隐私政策时，不展示任何尚未开启的采集/保活权限，避免诱导授权。
    final showCapturePermissions = uiPrefs?.privacyAccepted ?? true;

    return Scaffold(
      appBar: showAppBar ? const LedgerAppBar(title: Text('设置')) : null,
      body: ListView(
        key: const ValueKey('settings-list'),
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          showAppBar ? 40 : 112,
        ),
        children: [
          const _SectionHeader('外观'),
          if (uiPrefs == null)
            LedgerGlassCard(
              child: _ThemeCard(
                value: themePreference,
                onChanged: (value) => _changeTheme(context, value),
              ),
            )
          else
            LedgerGlassCard(
              key: const ValueKey('settings-appearance-controls'),
              child: Column(
                children: [
                  _ThemeCard(
                    value: themePreference,
                    onChanged: (value) => _changeTheme(context, value),
                  ),
                  Divider(
                    height: 1,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                  _PageShellCard(
                    value: uiPrefs!.pageShell,
                    onChanged: (value) => _changePageShell(context, value),
                  ),
                  Divider(
                    height: 1,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                  _GlassEffectCard(
                    onChanged: (value) => _changeGlassEffect(context, value),
                    onTuningChanged: (value) =>
                        _changeGlassTuning(context, value),
                  ),
                ],
              ),
            ),
          if (uiPrefs != null) ...[
            const SizedBox(height: 12),
            LedgerGlassCard(
              key: const ValueKey('settings-home-toolbar'),
              child: LedgerListTile(
                key: const ValueKey('settings-home-toolbar-entry'),
                leading: const Icon(Icons.tune),
                title: Text('右上角工具栏', style: theme.settingsCardTitle),
                trailing: const Icon(Icons.chevron_right),
                dense: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => HomeToolbarSettingsPage(
                      prefs: uiPrefs!,
                      onSaved: onChanged,
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (onStartThemeEdit != null) ...[
            const SizedBox(height: 12),
            LedgerGlassCard(
              child: LedgerListTile(
                key: const ValueKey('settings-background-entry'),
                leading: Icon(
                  Icons.wallpaper_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: Text('应用背景', style: theme.settingsCardTitle),
                trailing: const Icon(Icons.chevron_right),
                dense: true,
                onTap: onStartThemeEdit,
              ),
            ),
          ],
          if (uiPrefs != null) ...[
            const SizedBox(height: 12),
            _FabSettingsCard(prefs: uiPrefs!, onChanged: onChanged),
          ],
          if (themePacks != null) ...[
            const SizedBox(height: 12),
            ThemePackCard(
              service: themePacks!,
              device: device,
              currentId: themeId,
              dataDirectory: dataDirectory,
              onSelected: onThemePackChanged ?? (_) async => false,
              resolveFont: resolveThemeFont,
              onChanged: onChanged,
              onCustomize: onStartThemeEdit,
            ),
          ],
          if (onImport != null) ...[
            const _SectionHeader('账单'),
            LedgerGlassCard(
              child: LedgerListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: Text('账单导入', style: theme.settingsCardTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: onImport,
              ),
            ),
          ],
          if (session != null) ...[
            const _SectionHeader('账本'),
            LedgerGlassCard(
              child: LedgerListTile(
                key: const ValueKey('settings-categories'),
                leading: const Icon(Icons.category_outlined),
                title: Text('收支类型', style: theme.settingsCardTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        CategoriesPage(session: session!, onChanged: onChanged),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _StatsBasisCard(
              value: statsBasis,
              onChanged: (value) => _changeStatsBasis(context, value),
            ),
          ],
          const _SectionHeader('自动记账'),
          if (capture != null &&
              defaultTargetPlatform != TargetPlatform.iOS) ...[
            if (uiPrefs != null && !uiPrefs!.privacyAccepted)
              _ConsentCtaCard(
                prefs: uiPrefs!,
                capture: capture!,
                onChanged: onChanged,
              )
            else
              CaptureStatusCard(runner: capture!),
          ],
          if (defaultTargetPlatform == TargetPlatform.iOS) ...[
            const SizedBox(height: 12),
            LedgerGlassCard(
              child: LedgerListTile(
                leading: const Icon(Icons.phone_iphone_outlined),
                title: Text('iOS 自动化进阶', style: theme.settingsCardTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => IosOnboardingPage(
                      device: device,
                      notifier: notifier,
                      advancedSetup: true,
                      onDone: () async {
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (showCapturePermissions) ...[
            if (notifier != null && uiPrefs != null) ...[
              const SizedBox(height: 12),
              NewTxnNotificationCard(notifier: notifier!, prefs: uiPrefs!),
            ],
            const SizedBox(height: 12),
            if (defaultTargetPlatform != TargetPlatform.iOS)
              BackgroundKeepAliveCard(bridge: device),
          ],
          if (showCapturePermissions &&
              session != null &&
              accountPrefs != null) ...[
            const SizedBox(height: 12),
            AppDefaultsCard(
              session: session!,
              prefs: accountPrefs!,
              extensions: pageExtensions?.extensions ?? const [],
              onChanged: onChanged,
            ),
          ],
          if (showAdvanced) ...[
            const _SectionHeader('高级'),
            if (pageExtensions != null &&
                defaultTargetPlatform != TargetPlatform.iOS)
              PageExtensionCard(
                service: pageExtensions!,
                device: device,
                prefs: uiPrefs,
                onChanged: onChanged,
              ),
            if (showDataManagement) ...[
              if (pageExtensions != null) const SizedBox(height: 12),
              _DataManagementCard(
                localData: localData!,
                device: device,
                capture: capture,
              ),
            ],
            if (showMaintenance && session != null) ...[
              const SizedBox(height: 12),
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
                child: LedgerListTile(
                  leading: const Icon(Icons.refresh),
                  title: Text('重新处理流水', style: theme.settingsCardTitle),
                  trailing: reloading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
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
          Text('账本、采集原文与日志只存在本机。', style: theme.settingsCaption),
        ],
      ),
    );
  }
}

class _FabSettingsCard extends StatelessWidget {
  const _FabSettingsCard({required this.prefs, this.onChanged});

  final UiPrefsUseCase prefs;
  final VoidCallback? onChanged;

  Future<void> _open(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FabSettingsPage(prefs: prefs, onSaved: onChanged),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: LedgerListTile(
        key: const ValueKey('fab-settings-entry'),
        leading: Icon(
          Icons.add_circle_outline,
          color: theme.colorScheme.primary,
        ),
        title: Text('记一笔加号', style: theme.settingsCardTitle),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('自定义', style: theme.settingsCaption),
            const Icon(Icons.chevron_right),
          ],
        ),
        onTap: () => _open(context),
      ),
    );
  }
}

class _ThemeCard extends StatefulWidget {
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

  Future<void> _select(ThemePreference theme) async {
    if (_saving || theme == _value) return;
    final previous = _value;
    setState(() {
      _saving = true;
      _value = theme;
    });
    final saved = await widget.onChanged(theme);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) _value = previous;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          Text('主题', style: theme.settingsCardTitle),
          const Spacer(),
          _InlineChoicePill<ThemePreference>(
            controlKey: const ValueKey('settings-theme-choice'),
            title: '主题',
            value: _value,
            options: const {
              ThemePreference.system: '跟随系统',
              ThemePreference.light: '白昼模式',
              ThemePreference.dark: '暗夜模式',
            },
            enabled: !_saving,
            onSelected: (value) => _select(value),
          ),
        ],
      ),
    );
  }
}

class _PageShellCard extends StatefulWidget {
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

  Future<void> _select(PageShell shell) async {
    if (_saving || shell == _value) return;
    final previous = _value;
    setState(() {
      _saving = true;
      _value = shell;
    });
    final saved = await widget.onChanged(shell);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) _value = previous;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('settings-page-shell'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          Text('导航栏', style: theme.settingsCardTitle),
          const Spacer(),
          _InlineChoicePill<PageShell>(
            controlKey: const ValueKey('settings-page-shell-choice'),
            title: '导航栏',
            value: _value,
            options: const {
              PageShell.tray: '底部托盘',
              PageShell.topTabs: '顶部页签',
              PageShell.ios: '底部页签',
            },
            enabled: !_saving,
            onSelected: (value) => _select(value),
          ),
        ],
      ),
    );
  }
}

/// 底部托盘的玻璃效果：关闭 / 模糊 / 液态玻璃。
/// 三档都显示托盘透明度；模糊 / 液态档额外显示自己的强度滑杆。
class _GlassEffectCard extends StatefulWidget {
  const _GlassEffectCard({
    required this.onChanged,
    required this.onTuningChanged,
  });

  final Future<bool> Function(GlassEffectMode) onChanged;
  final Future<bool> Function(GlassTuning) onTuningChanged;

  @override
  State<_GlassEffectCard> createState() => _GlassEffectCardState();
}

class _GlassEffectCardState extends State<_GlassEffectCard> {
  GlassEffectMode? _optimistic;
  bool _saving = false;
  bool _savingTuning = false;
  GlassTuning? _tuningBeforeGesture;

  Future<void> _select(GlassEffectMode mode) async {
    if (_saving) return;
    final previous = GlassEffectScope.maybeOf(context);
    if (mode == previous) return;
    if (mode == GlassEffectMode.liquid) {
      // 液态玻璃 GPU 占用高，开启前先确认性能与掉帧风险。
      final confirmed = await _confirmLiquidRisk();
      if (!confirmed || !mounted) return;
    }
    setState(() {
      _saving = true;
      _optimistic = mode;
    });
    GlassEffectScope.notifierOf(context)?.value = mode;
    final saved = await widget.onChanged(mode);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) GlassEffectScope.notifierOf(context)?.value = previous;
      _optimistic = null;
    });
  }

  void _changeTuning(GlassTuning tuning) {
    GlassTuningScope.notifierOf(context)?.value = tuning;
  }

  void _beginTuning(GlassTuning tuning) {
    _tuningBeforeGesture = tuning;
  }

  Future<void> _saveTuning(GlassTuning tuning) async {
    if (_savingTuning) return;
    final previous = _tuningBeforeGesture ?? GlassTuningScope.maybeOf(context);
    _tuningBeforeGesture = null;
    _savingTuning = true;
    final saved = await widget.onTuningChanged(tuning);
    if (!mounted) return;
    _savingTuning = false;
    if (!saved) GlassTuningScope.notifierOf(context)?.value = previous;
  }

  Future<bool> _confirmLiquidRisk() {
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
          '设备不支持时会自动退回模糊。随时可改回其他档位。',
        ),
      ),
    ).then((value) => value ?? false);
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required VoidCallback onChangeStart,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
    Key? sliderKey,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Slider(
              key: sliderKey,
              value: value,
              onChangeStart: (_) => onChangeStart(),
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
          SizedBox(
            width: 38,
            child: Text(
              '${(value * 100).round()}%',
              textAlign: TextAlign.end,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = _optimistic ?? GlassEffectScope.maybeOf(context);
    final tuning = GlassTuningScope.maybeOf(context);
    return Padding(
      key: const ValueKey('settings-glass-effect'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Column(
        children: [
          Row(
            children: [
              Text('托盘玻璃', style: theme.settingsCardTitle),
              const Spacer(),
              _InlineChoicePill<GlassEffectMode>(
                controlKey: const ValueKey('settings-glass-effect-choice'),
                title: '玻璃效果',
                value: value,
                options: const {
                  GlassEffectMode.off: '关闭',
                  GlassEffectMode.frosted: '模糊',
                  GlassEffectMode.liquid: '液态玻璃',
                },
                enabled: !_saving,
                onSelected: _select,
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '仅影响底部托盘；卡片效果在主题编辑中单独设置',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (value == GlassEffectMode.off)
            _sliderRow(
              label: '透明度',
              value: tuning.offTransparency,
              sliderKey: const ValueKey('off-transparency-slider'),
              onChangeStart: () => _beginTuning(tuning),
              onChanged: (input) =>
                  _changeTuning(tuning.copyWith(offTransparency: input)),
              onChangeEnd: (input) =>
                  _saveTuning(tuning.copyWith(offTransparency: input)),
            ),
          if (value == GlassEffectMode.frosted) ...[
            _sliderRow(
              label: '模糊强度',
              value: tuning.blurStrength,
              sliderKey: const ValueKey('blur-strength-slider'),
              onChangeStart: () => _beginTuning(tuning),
              onChanged: (input) =>
                  _changeTuning(tuning.copyWith(blurStrength: input)),
              onChangeEnd: (input) =>
                  _saveTuning(tuning.copyWith(blurStrength: input)),
            ),
            _sliderRow(
              label: '透明度',
              value: tuning.blurTransparency,
              sliderKey: const ValueKey('blur-transparency-slider'),
              onChangeStart: () => _beginTuning(tuning),
              onChanged: (input) =>
                  _changeTuning(tuning.copyWith(blurTransparency: input)),
              onChangeEnd: (input) =>
                  _saveTuning(tuning.copyWith(blurTransparency: input)),
            ),
          ],
          if (value == GlassEffectMode.liquid) ...[
            _sliderRow(
              label: '折射强度',
              value: tuning.liquidStrength,
              sliderKey: const ValueKey('liquid-strength-slider'),
              onChangeStart: () => _beginTuning(tuning),
              onChanged: (input) =>
                  _changeTuning(tuning.copyWith(liquidStrength: input)),
              onChangeEnd: (input) =>
                  _saveTuning(tuning.copyWith(liquidStrength: input)),
            ),
            _sliderRow(
              label: '透明度',
              value: tuning.liquidTransparency,
              sliderKey: const ValueKey('liquid-transparency-slider'),
              onChangeStart: () => _beginTuning(tuning),
              onChanged: (input) =>
                  _changeTuning(tuning.copyWith(liquidTransparency: input)),
              onChangeEnd: (input) =>
                  _saveTuning(tuning.copyWith(liquidTransparency: input)),
            ),
          ],
        ],
      ),
    );
  }
}

final class _InlineChoicePill<T extends Object> extends StatelessWidget {
  const _InlineChoicePill({
    required this.controlKey,
    required this.title,
    required this.value,
    required this.options,
    required this.enabled,
    required this.onSelected,
  });

  final Key controlKey;
  final String title;
  final T value;
  final Map<T, String> options;
  final bool enabled;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = options[value] ?? value.toString();
    return LedgerPopupMenu<T>(
      key: controlKey,
      enabled: enabled,
      initialValue: value,
      tooltip: '更换$title',
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final entry in options.entries)
          PopupMenuItem<T>(
            value: entry.key,
            child: Row(
              children: [
                Expanded(child: Text(entry.value)),
                if (entry.key == value)
                  Icon(Icons.check, size: 18, color: theme.colorScheme.primary),
              ],
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minWidth: 92, maxWidth: 146),
        padding: const EdgeInsets.fromLTRB(11, 5, 7, 5),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withValues(alpha: 0.08),
          borderRadius: context.ledgerShapes.circular(999),
          border: Border.all(
            color: theme.colorScheme.primary.withValues(alpha: 0.24),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.expand_more,
              size: 18,
              color: theme.colorScheme.primary.withValues(alpha: 0.75),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsBasisCard extends StatefulWidget {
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

  String get _formula => switch (_value) {
    StatsBasis.economic =>
      '支出 = 消费支出 + 结束垫付的未收回\n'
          '收入 = 收入类流水\n'
          '收回垫付 = 0 收入\n'
          '账户详情 = 现金流',
    StatsBasis.cashFlow =>
      '支出 = Σ 账户实际流出\n'
          '收入 = Σ 账户实际流入\n'
          '收回垫付 = 收入\n'
          '账户详情 = 现金流',
  };

  Future<void> _select(StatsBasis basis) async {
    if (_saving || basis == _value) return;
    final previous = _value;
    setState(() {
      _saving = true;
      _value = basis;
    });
    final saved = await widget.onChanged(basis);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) _value = previous;
    });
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
            Text('统计口径', style: theme.settingsCardTitle),
            const SizedBox(height: 12),
            LedgerSegmentedButton<StatsBasis>(
              controlKey: const ValueKey('settings-stats-basis'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: StatsBasis.economic, label: Text('经济实质')),
                ButtonSegment(value: StatsBasis.cashFlow, label: Text('现金流')),
              ],
              selected: {_value},
              onSelectionChanged: (selection) => _select(selection.first),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: context.ledgerShapes.circular(10),
              ),
              child: Text(
                _formula,
                style: theme.settingsCaption?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontFamily: 'monospace',
                  height: 1.7,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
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
        child: const Text('历史转出可能暂时离开流水，补上出账账户后会重新入账。'),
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
            FilledButton.tonal(
              onPressed: _busy ? null : _run,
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
            FilledButton.tonal(
              onPressed: () => _open(context),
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
            leading: Icon(
              accepted
                  ? Icons.verified_user_outlined
                  : Icons.description_outlined,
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
              leading: Icon(
                Icons.pause_circle_outline,
                color: theme.colorScheme.error,
              ),
              title: Text('撤回同意并关闭自动记账', style: theme.settingsCardTitle),
              onTap: _busy ? null : _revoke,
            ),
          ],
          const Divider(height: 1),
          LedgerListTile(
            leading: const Icon(Icons.support_agent_outlined),
            title: Text('投诉与联系', style: theme.settingsCardTitle),
            onTap: _showContact,
          ),
        ],
      ),
    );
  }
}

/// 数据管理：导出与清除属用户权利入口，收在「高级」的可展开卡片里，
/// 避免和隐私政策、撤回同意混在同一分组。
class _DataManagementCard extends StatefulWidget {
  const _DataManagementCard({
    required this.localData,
    required this.device,
    this.capture,
  });

  final LocalData localData;
  final DeviceBridge device;
  final CaptureRunner? capture;

  @override
  State<_DataManagementCard> createState() => _DataManagementCardState();
}

class _DataManagementCardState extends State<_DataManagementCard> {
  bool _busy = false;

  Future<void> _export() async {
    if (_busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('导出账本数据？'),
        confirmLabel: '导出',
        onConfirm: () => Navigator.of(context).pop(true),
        child: const Text(
          '导出的是完整 op_log，包含采集原文（通知、短信与页面文字）与流水。'
          '只保存到你信任的位置；导出文件不会自动上传。',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final path = await widget.localData.exportLedger();
      final saved = await widget.device.saveFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(saved ? '账本已导出' : '已生成，但未保存到所选位置')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _erase() async {
    if (_busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除本机全部数据？'),
        content: const Text(
          '会删除账本、采集队列、账单附件、诊断、页面适配、偏好与邮箱凭据，且无法恢复。'
          '应用会重启并重新进入首次同意页。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('清除全部'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      widget.capture?.stop();
      await widget.localData.eraseAll();
      await widget.device.restartApp();
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('清除失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const ValueKey('settings-data-management'),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: EdgeInsets.zero,
        leading: const Icon(Icons.storage_outlined),
        title: Text('数据管理', style: theme.settingsCardTitle),
        children: [
          const Divider(height: 1),
          LedgerListTile(
            key: const ValueKey('settings-export-ledger'),
            leading: const Icon(Icons.save_alt),
            title: Text('导出账本数据', style: theme.settingsCardTitle),
            onTap: _busy ? null : _export,
          ),
          const Divider(height: 1),
          LedgerListTile(
            key: const ValueKey('settings-erase-data'),
            leading: Icon(
              Icons.delete_forever_outlined,
              color: theme.colorScheme.error,
            ),
            title: Text('清除本机全部数据', style: theme.settingsCardTitle),
            onTap: _busy ? null : _erase,
          ),
        ],
      ),
    );
  }
}
