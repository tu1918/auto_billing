import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_glass_card.dart';

/// 新手机第一次打开时的权限引导。
///
/// 逐项检查自动记账需要的权限；缺哪一项就直接拉起对应的系统授权框或设置页，
/// 用户允许后返回应用会自动继续下一项。能查询状态的项显示实时结果，
/// 自启动这类查不到状态的项只提供跳转与手动确认。
final class AndroidPermissionPage extends StatefulWidget {
  const AndroidPermissionPage({
    super.key,
    required this.capture,
    required this.notifier,
    required this.device,
    required this.onDone,
    this.uiPrefs,
  });

  final CaptureRunner capture;
  final TxnNotifier notifier;
  final DeviceBridge device;

  /// 页面文字读取与截图 OCR 的开关；测试可以不传。
  final UiPrefsUseCase? uiPrefs;

  /// 完成或跳过时调用；由调用方负责落盘完成标记与页面切换。
  final Future<void> Function() onDone;

  @override
  State<AndroidPermissionPage> createState() => _AndroidPermissionPageState();
}

enum _Permission { sms, notifications, notificationAccess, accessibility, battery }

class _AndroidPermissionPageState extends State<AndroidPermissionPage>
    with WidgetsBindingObserver {
  static const _order = [
    _Permission.sms,
    _Permission.notifications,
    _Permission.notificationAccess,
    _Permission.accessibility,
    _Permission.battery,
  ];

  _PermissionStatus? _status;
  _Permission? _busy;
  bool _confirmingAutoStart = false;
  bool _evaluating = false;
  bool _waitingForReturn = false;
  bool _failed = false;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 只读状态，不自动拉起系统权限框；每一项都由用户主动开启。
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统权限框或设置页回来时状态可能刚变，重新读一遍。
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  Future<_PermissionStatus?> _readStatus() async {
    try {
      final overview = await widget.capture.status();
      final notifyState = await widget.notifier.status();
      final health = await widget.device.health();
      bool watcher(TxnSource source) => overview.watchers
          .where((item) => item.source == source)
          .any((item) => item.permissionGranted);
      return _PermissionStatus(
        sms: watcher(TxnSource.sms),
        notifications: notifyState == NotifyState.granted,
        notificationAccess: watcher(TxnSource.notify),
        accessibility: watcher(TxnSource.page),
        battery: health.batteryOptimizationIgnored,
        autoStart: health.autoStartConfirmedAt != null,
      );
    } catch (_) {
      return null;
    }
  }

  /// 只刷新状态，不自动请求任何权限。
  Future<void> _refresh() async {
    if (_evaluating || !mounted) return;
    _evaluating = true;
    try {
      final status = await _readStatus();
      if (!mounted) return;
      setState(() {
        _status = status;
        _failed = status == null;
        _waitingForReturn = false;
      });
    } finally {
      _evaluating = false;
    }
  }

  /// 返回 true 表示无需等用户从系统页面返回，可以立即继续检查下一项。
  Future<bool> _request(_Permission permission) async {
    if (_busy != null) return false;
    setState(() => _busy = permission);
    var immediate = false;
    var waitForReturn = false;
    try {
      switch (permission) {
        case _Permission.sms:
          await _watcher(TxnSource.sms)?.requestPermission();
          immediate = true;
        case _Permission.notifications:
          immediate = await widget.notifier.requestPermission();
        case _Permission.notificationAccess:
          // 设置页里要用户手动勾选，不能凭「返回时仍在前台」就跳过。
          await _watcher(TxnSource.notify)?.requestPermission();
          waitForReturn = true;
        case _Permission.accessibility:
          await _watcher(TxnSource.page)?.requestPermission();
          waitForReturn = true;
        case _Permission.battery:
          await widget.device.requestBatteryOptimizationExemption();
      }
    } catch (error) {
      if (mounted) _show('未能打开系统页面：$error');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (waitForReturn) {
      if (mounted) setState(() => _waitingForReturn = true);
      return false;
    }
    if (immediate) return true;

    // 电池优化确认框不一定让 Activity 暂停；稍等一下再看生命周期，
    // 仍在前台说明系统框已经处理完，可以继续检查下一项。
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted) return false;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return true;
    }
    setState(() => _waitingForReturn = true);
    return false;
  }

  Future<void> _requestManually(_Permission permission) async {
    if (_busy != null || _finishing) return;
    final immediate = await _request(permission);
    if (immediate) await _refresh();
  }

  Future<void> _confirmAutoStart() async {
    if (_confirmingAutoStart || _finishing) return;
    setState(() => _confirmingAutoStart = true);
    try {
      await widget.device.confirmAutoStart();
    } catch (error) {
      if (mounted) _show('保存确认状态失败：$error');
    } finally {
      if (mounted) setState(() => _confirmingAutoStart = false);
    }
    if (mounted) await _refresh();
  }

  Future<void> _openAutoStart() async {
    try {
      await widget.device.openAutoStartSettings();
    } catch (error) {
      if (mounted) _show('未能打开系统页面：$error');
    }
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await widget.onDone();
    } catch (error) {
      if (!mounted) return;
      setState(() => _finishing = false);
      _show('保存引导状态失败：$error');
    }
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  BillingWatcher? _watcher(TxnSource source) =>
      widget.capture.registry.bySource(source);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = _status;
    final done = _order.where((item) => status?.granted(item) ?? false).length;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                children: [
                  Text('开启自动记账', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(
                    '下面每一项都可以跳过。开启哪一项，才会拉起对应的系统授权页或设置页；'
                    '不开启只影响这一项自动记账能力，账本、手动记账与账单导入仍然可用。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (status == null)
                    const LinearProgressIndicator(minHeight: 2)
                  else
                    ClipRRect(
                      borderRadius: context.ledgerShapes.circular(2),
                      child: LinearProgressIndicator(
                        value: done / _order.length,
                        minHeight: 4,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        status == null
                            ? '正在检查权限…'
                            : '已开启 $done/${_order.length}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      if (_waitingForReturn)
                        Text(
                          '返回后自动刷新',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.tertiary,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LedgerGlassCard(
                    child: Column(
                      children: [
                        for (final permission in _order)
                          _permissionRow(
                            permission,
                            granted: status?.granted(permission),
                          ),
                      ],
                    ),
                  ),
                  if (status?.accessibility == true &&
                      widget.uiPrefs != null) ...[
                    const SizedBox(height: 12),
                    _pageCapabilities(theme, colors),
                  ],
                  if (_failed) ...[
                    const SizedBox(height: 12),
                    Text(
                      '读取权限状态失败，可以逐项打开系统页面，或稍后重新检查。',
                      style: theme.settingsCaption?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  LedgerGlassCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.battery_saver_outlined,
                            size: 20,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '自启动 / 后台管理',
                                  style: theme.settingsItemTitle,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '不同品牌入口不同；允许后系统不会轻易杀掉后台采集。',
                                  style: theme.settingsCaption,
                                ),
                              ],
                            ),
                          ),
                          if (_confirmingAutoStart)
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          else ...[
                            TextButton(
                              onPressed: _finishing ? null : _openAutoStart,
                              child: const Text('去设置'),
                            ),
                            if (status?.autoStart != true)
                              TextButton(
                                onPressed: _finishing
                                    ? null
                                    : _confirmAutoStart,
                                child: const Text('我已允许'),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _finishing ? null : _finish,
                    child: const Text('仅手动记账，稍后再开'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _finishing ? null : _finish,
                    child: Text(_finishing ? '正在进入…' : '进入账本'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _setPageRead(bool enabled) async {
    final prefs = widget.uiPrefs;
    if (prefs == null) return;
    await prefs.setPageReadEnabled(enabled);
    if (mounted) setState(() {});
  }

  Future<void> _setPageOcr(bool enabled) async {
    final prefs = widget.uiPrefs;
    if (prefs == null) return;
    await prefs.setPageOcrEnabled(enabled);
    if (mounted) setState(() {});
  }

  Widget _pageCapabilities(ThemeData theme, ColorScheme colors) {
    final prefs = widget.uiPrefs!;
    final read = prefs.pageReadEnabled;
    final ocr = prefs.pageOcrEnabled;
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('页面识别范围', style: theme.settingsCardTitle),
            const SizedBox(height: 4),
            Text(
              '无障碍服务只是系统允许。下面两项默认关闭，需要分别授权；随时可以关掉。',
              style: theme.settingsCaption,
            ),
            LedgerSwitchListTile(
              controlKey: const ValueKey('page-read-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: read,
              onChanged: _finishing ? null : _setPageRead,
              title: const Text('读取支付结果页文字'),
              subtitle: const Text(
                '只读微信、支付宝支付结果页的可见文字；不读输入框、聊天页与历史账单列表。',
              ),
            ),
            LedgerSwitchListTile(
              controlKey: const ValueKey('page-ocr-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: ocr,
              onChanged: read && !_finishing ? _setPageOcr : null,
              title: const Text('空树页截图识别'),
              subtitle: Text(
                read
                    ? '只对已登记的微信转账、红包等空树页截一次屏并在本机识别；图片不保存、不上传。'
                    : '先开启“读取支付结果页文字”后才能使用。',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _permissionRow(_Permission permission, {required bool? granted}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = _busy == permission;
    final on = granted == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              granted == null
                  ? Icons.help_outline
                  : on
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              size: 18,
              color: granted == null
                  ? colors.onSurfaceVariant
                  : on
                  ? colors.primary
                  : colors.error,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_titleOf(permission), style: theme.settingsItemTitle),
                const SizedBox(height: 2),
                Text(
                  _descriptionOf(permission),
                  style: theme.settingsCaption,
                ),
                const SizedBox(height: 2),
                Text(
                  _consequenceOf(permission),
                  style: theme.settingsCaption?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (on)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
              child: Text(
                '已开启',
                style: theme.settingsCaption?.copyWith(color: colors.primary),
              ),
            )
          else
            TextButton(
              key: ValueKey('permission-enable-${permission.name}'),
              onPressed: _finishing ? null : () => _requestManually(permission),
              child: const Text('开启'),
            ),
        ],
      ),
    );
  }
}

String _titleOf(_Permission permission) => switch (permission) {
  _Permission.notificationAccess => '通知使用权',
  _Permission.accessibility => '无障碍服务',
  _Permission.sms => '短信权限',
  _Permission.notifications => '系统通知',
  _Permission.battery => '电池优化',
};

String _descriptionOf(_Permission permission) => switch (permission) {
  _Permission.notificationAccess => '读取微信、支付宝支付通知里的金额、商户与单号',
  _Permission.accessibility => '只读支付结果页文字；节点读取与截图识别分别受开关控制',
  _Permission.sms => '只识别银行短信里的金额、余额与卡尾号',
  _Permission.notifications => '记到新流水时提醒，正文只报条数',
  _Permission.battery => '把应用加入电池白名单，避免后台采集被清理',
};

String _consequenceOf(_Permission permission) => switch (permission) {
  _Permission.notificationAccess => '不开：扫码支付不会自动入账。',
  _Permission.accessibility => '不开：支付页面采集不可用。',
  _Permission.sms => '不开：银行短信不会自动入账。',
  _Permission.notifications => '不开：不影响记账，只是没有提醒。',
  _Permission.battery => '不开：后台采集可能不及时。',
};

final class _PermissionStatus {
  const _PermissionStatus({
    required this.sms,
    required this.notifications,
    required this.notificationAccess,
    required this.accessibility,
    required this.battery,
    required this.autoStart,
  });

  final bool sms;
  final bool notifications;
  final bool notificationAccess;
  final bool accessibility;
  final bool battery;
  final bool autoStart;

  bool granted(_Permission permission) => switch (permission) {
    _Permission.sms => sms,
    _Permission.notifications => notifications,
    _Permission.notificationAccess => notificationAccess,
    _Permission.accessibility => accessibility,
    _Permission.battery => battery,
  };
}
