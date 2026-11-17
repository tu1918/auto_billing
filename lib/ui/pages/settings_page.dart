import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/replay_wechat_transfers.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/device_bridge.dart';
import '../../ports/local_data.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import '../theme/ledger_theme.dart';
import '../widgets/app_defaults_card.dart';
import '../widgets/background_keep_alive_card.dart';
import '../widgets/capture_status_card.dart';
import '../widgets/new_txn_notification_card.dart';
import '../widgets/page_extension_card.dart';
import 'ios_onboarding_page.dart';
import 'categories_page.dart';
import 'privacy_consent_page.dart';
import 'privacy_policy_page.dart';
import 'receivable_parties_page.dart';
import '../widgets/ledger_glass_card.dart';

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
    this.statsBasis = StatsBasis.economic,
    this.onStatsBasisChanged,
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
  final StatsBasis statsBasis;
  final ValueChanged<StatsBasis>? onStatsBasisChanged;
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
    final showAdvanced =
        pageExtensions != null || (showMaintenance && session != null);
    // 未同意隐私政策时，不展示任何尚未开启的采集/保活权限，避免诱导授权。
    final showCapturePermissions = uiPrefs?.privacyAccepted ?? true;

    return Scaffold(
      appBar: showAppBar ? AppBar(title: const Text('设置')) : null,
      body: ListView(
        key: const ValueKey('settings-list'),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          const _SectionHeader('外观'),
          _ThemeCard(
            value: themePreference,
            onChanged: (value) => _changeTheme(context, value),
          ),
          if (onImport != null) ...[
            const _SectionHeader('账单'),
            LedgerGlassCard(
              child: ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: Text('账单导入', style: theme.settingsCardTitle),
                subtitle: Text('微信、支付宝、京东与美团账单', style: theme.settingsCaption),
                trailing: const Icon(Icons.chevron_right),
                onTap: onImport,
              ),
            ),
          ],
          if (session != null) ...[
            const _SectionHeader('账本'),
            LedgerGlassCard(
              child: ListTile(
                key: const ValueKey('settings-categories'),
                leading: const Icon(Icons.category_outlined),
                title: Text('收支类型', style: theme.settingsCardTitle),
                subtitle: Text('大类、小类、自动归类与垫付应收', style: theme.settingsCaption),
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
            const SizedBox(height: 12),
            LedgerGlassCard(
              child: ListTile(
                key: const ValueKey('settings-receivable-parties'),
                leading: const Icon(Icons.badge_outlined),
                title: Text('待收对象', style: theme.settingsCardTitle),
                subtitle: Text('报销垫付时可选的对象', style: theme.settingsCaption),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReceivablePartiesPage(
                      session: session!,
                      onChanged: onChanged,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const _SectionHeader('自动记账'),
          if (capture != null) ...[
            if (uiPrefs != null && !uiPrefs!.privacyAccepted)
              _ConsentCtaCard(
                prefs: uiPrefs!,
                capture: capture!,
                onChanged: onChanged,
              )
            else ...[
              CaptureStatusCard(runner: capture!),
              if (uiPrefs != null &&
                  defaultTargetPlatform == TargetPlatform.android) ...[
                const SizedBox(height: 12),
                _PageCaptureSwitchesCard(prefs: uiPrefs!),
              ],
            ],
          ] else
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('当前平台不支持通知与短信采集。', style: theme.settingsCaption),
              ),
            ),
          if (defaultTargetPlatform == TargetPlatform.iOS) ...[
            const SizedBox(height: 12),
            LedgerGlassCard(
              child: ListTile(
                leading: const Icon(Icons.phone_iphone_outlined),
                title: Text('iOS 采集设置', style: theme.settingsCardTitle),
                subtitle: Text('截图、银行短信与来源提示的引导', style: theme.settingsCaption),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => IosOnboardingPage(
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
            if (pageExtensions != null)
              PageExtensionCard(
                service: pageExtensions!,
                device: device,
                onChanged: onChanged,
              ),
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
                child: ListTile(
                  leading: const Icon(Icons.refresh),
                  title: Text('重新处理流水', style: theme.settingsCardTitle),
                  subtitle: Text('按当前规则重算全部历史流水', style: theme.settingsCaption),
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
          _PrivacyCard(
            prefs: uiPrefs,
            localData: localData,
            device: device,
            capture: capture,
            onChanged: onChanged,
          ),
          const SizedBox(height: 24),
          Text('账本、采集原文与日志只存在本机。', style: theme.settingsCaption),
        ],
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
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('主题', style: theme.settingsCardTitle),
            const SizedBox(height: 12),
            SegmentedButton<ThemePreference>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: ThemePreference.system,
                  label: Text('跟随系统'),
                ),
                ButtonSegment(
                  value: ThemePreference.light,
                  label: Text('白昼模式'),
                ),
                ButtonSegment(value: ThemePreference.dark, label: Text('暗夜模式')),
              ],
              selected: {_value},
              onSelectionChanged: (selection) => _select(selection.first),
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
            SegmentedButton<StatsBasis>(
              key: const ValueKey('settings-stats-basis'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: StatsBasis.economic,
                  label: Text('经济实质'),
                ),
                ButtonSegment(
                  value: StatsBasis.cashFlow,
                  label: Text('现金流'),
                ),
              ],
              selected: {_value},
              onSelectionChanged: (selection) => _select(selection.first),
            ),
            const SizedBox(height: 10),
            Text(
              '经济实质：垫付的原始支出与收回都不计收支，只把未收回部分算作个人支出。'
              '现金流：按实际进出计入。账户详情始终按现金流。',
              style: theme.settingsCaption,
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重新解析历史微信转账？'),
        content: const Text('历史转出可能暂时离开流水，补上出账账户后会重新入账。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('重新解析'),
          ),
        ],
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
            const SizedBox(height: 6),
            Text('旧记录按新规则重算。', style: theme.settingsCaption),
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
            const SizedBox(height: 6),
            Text(
              '需要先阅读并同意隐私政策，才会读取支付通知、银行短信与支付页面。'
              '账本、手动记账与账单导入不受影响。',
              style: theme.settingsCaption,
            ),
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

class _PageCaptureSwitchesCard extends StatefulWidget {
  const _PageCaptureSwitchesCard({required this.prefs});

  final UiPrefsUseCase prefs;

  @override
  State<_PageCaptureSwitchesCard> createState() =>
      _PageCaptureSwitchesCardState();
}

class _PageCaptureSwitchesCardState extends State<_PageCaptureSwitchesCard> {
  Future<void> _setRead(bool value) async {
    await widget.prefs.setPageReadEnabled(value);
    if (mounted) setState(() {});
  }

  Future<void> _setOcr(bool value) async {
    await widget.prefs.setPageOcrEnabled(value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final read = widget.prefs.pageReadEnabled;
    final ocr = widget.prefs.pageOcrEnabled;
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('页面识别', style: theme.settingsCardTitle),
            const SizedBox(height: 4),
            Text(
              '无障碍服务开启后，下面两项仍默认关闭；分别授权后才读取页面。',
              style: theme.settingsCaption,
            ),
            SwitchListTile(
              key: const ValueKey('settings-page-read-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: read,
              onChanged: _setRead,
              title: const Text('读取支付结果页文字'),
              subtitle: const Text('只读支付结果页，不读输入框、聊天页与历史列表。'),
            ),
            SwitchListTile(
              key: const ValueKey('settings-page-ocr-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: ocr,
              onChanged: read ? _setOcr : null,
              title: const Text('空树页截图识别'),
              subtitle: Text(
                read
                    ? '只对已登记的空树页截屏并在本机识别，图片不保存。'
                    : '先开启“读取支付结果页文字”。',
              ),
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
    required this.localData,
    required this.device,
    required this.capture,
    this.onChanged,
  });

  final UiPrefsUseCase? prefs;
  final LocalData? localData;
  final DeviceBridge device;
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤回同意并关闭自动记账？'),
        content: const Text(
          '撤回后立即停止读取通知、短信与页面内容；已记入的流水保留。'
          '系统里的通知使用权与无障碍开关仍需在系统设置中关闭。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('撤回'),
          ),
        ],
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

  Future<void> _export() async {
    final localData = widget.localData;
    if (localData == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导出账本数据？'),
        content: const Text(
          '导出的是完整 op_log，包含采集原文（通知、短信与页面文字）与流水。'
          '只保存到你信任的位置；导出文件不会自动上传。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('导出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final path = await localData.exportLedger();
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
    final localData = widget.localData;
    if (localData == null || _busy) return;
    final confirmed = await showDialog<bool>(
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
      await localData.eraseAll();
      await widget.device.restartApp();
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('清除失败：$error')));
      }
    }
  }

  void _showContact() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('投诉与联系'),
        content: const Text(
          '个人信息保护相关事宜可通过$privacyContact联系我们。\n\n'
          '也可以向网信、工信或市场监管部门投诉举报。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = widget.prefs;
    final accepted = prefs?.privacyAccepted ?? false;
    final version = prefs?.privacyConsent?.policyVersion;
    return LedgerGlassCard(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text('隐私政策', style: theme.settingsCardTitle),
            subtitle: Text('处理清单、保留期、第三方组件与你的权利', style: theme.settingsCaption),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PrivacyPolicyPage(),
              ),
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              accepted ? Icons.verified_user_outlined : Icons.shield_outlined,
            ),
            title: Text('同意状态', style: theme.settingsCardTitle),
            subtitle: Text(
              accepted ? '已同意（政策版本 ${version ?? '-'}）' : '未同意自动记账',
              style: theme.settingsCaption,
            ),
          ),
          if (prefs != null && accepted) ...[
            const Divider(height: 1),
            ListTile(
              key: const ValueKey('settings-revoke-consent'),
              leading: const Icon(Icons.pause_circle_outline),
              title: Text('撤回同意并关闭自动记账', style: theme.settingsCardTitle),
              subtitle: Text('立即停止后续采集；历史流水保留', style: theme.settingsCaption),
              onTap: _busy ? null : _revoke,
            ),
          ],
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('settings-export-ledger'),
            leading: const Icon(Icons.save_alt),
            title: Text('导出账本数据', style: theme.settingsCardTitle),
            subtitle: Text('完整 op_log；含采集原文，请妥善保存', style: theme.settingsCaption),
            onTap: widget.localData == null || _busy ? null : _export,
          ),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('settings-erase-data'),
            leading: Icon(Icons.delete_forever_outlined, color: theme.colorScheme.error),
            title: Text('清除本机全部数据', style: theme.settingsCardTitle),
            subtitle: Text('账本、采集、账单、诊断、凭据与偏好', style: theme.settingsCaption),
            onTap: widget.localData == null || _busy ? null : _erase,
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.support_agent_outlined),
            title: Text('投诉与联系', style: theme.settingsCardTitle),
            subtitle: Text(privacyContact, style: theme.settingsCaption),
            onTap: _showContact,
          ),
        ],
      ),
    );
  }
}
