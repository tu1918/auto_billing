import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';

/// 新手机第一次打开时的引导。
///
/// 分两页讲清楚两种最常用的识别方式：
///
/// 1. 截图分享识别：支付后截屏分享给本应用，本机识别后入账，不需要任何权限；
/// 2. 通知识别：微信、支付宝的支付通知到达时自动入账，需要通知使用权。
///
/// 短信识别、无障碍识别、记账提醒、电池优化与后台保活属于进阶项，收在第二页
/// 「更多识别方式（可选）」折叠区里；无障碍识别具体读文字还是截图识别，改在
/// 「设置 → 高级 → 无障碍识别管理」里配置。
final class AndroidPermissionPage extends StatefulWidget {
  const AndroidPermissionPage({
    super.key,
    required this.capture,
    required this.notifier,
    required this.device,
    required this.onDone,
  });

  final CaptureRunner capture;
  final TxnNotifier notifier;
  final DeviceBridge device;

  /// 完成或跳过时调用；由调用方负责落盘完成标记与页面切换。
  final Future<void> Function() onDone;

  @override
  State<AndroidPermissionPage> createState() => _AndroidPermissionPageState();
}

enum _Permission {
  notificationAccess,
  notifications,
  sms,
  accessibility,
  battery,
}

class _AndroidPermissionPageState extends State<AndroidPermissionPage>
    with WidgetsBindingObserver {
  static const _stepCount = 3;

  int _step = 0;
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

  void _goToStep(int step) {
    if (_finishing) return;
    setState(() => _step = step);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Row(
                children: [
                  Text(
                    '第 ${_step + 1}/$_stepCount 步',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _finishing ? null : _finish,
                    child: const Text('跳过'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: ClipRRect(
                borderRadius: context.ledgerShapes.circular(2),
                child: LinearProgressIndicator(
                  value: (_step + 1) / _stepCount,
                  minHeight: 4,
                ),
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: switch (_step) {
                  0 => _shareStep(theme, colors),
                  1 => _notifyStep(theme, colors),
                  _ => _advancedStep(theme, colors),
                },
              ),
            ),
            if (_waitingForReturn || _failed)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_waitingForReturn)
                      Text(
                        '返回后自动刷新',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.tertiary,
                        ),
                      ),
                    if (_failed)
                      Text(
                        '读取权限状态失败，可以逐项打开系统页面，或稍后重新检查。',
                        style: theme.settingsCaption?.copyWith(
                          color: colors.error,
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Row(
                children: [
                  if (_step > 0)
                    TextButton(
                      onPressed: _finishing ? null : () => _goToStep(_step - 1),
                      child: const Text('上一步'),
                    )
                  else
                    TextButton(
                      onPressed: _finishing ? null : _finish,
                      child: const Text('仅手动记账，稍后再开'),
                    ),
                  const Spacer(),
                  FilledButton(
                    key: const ValueKey('onboarding-primary-action'),
                    onPressed: _finishing
                        ? null
                        : () {
                            if (_step == _stepCount - 1) {
                              _finish();
                            } else {
                              _goToStep(_step + 1);
                            }
                          },
                    child: Text(
                      _finishing
                          ? '正在进入…'
                          : _step == _stepCount - 1
                          ? '进入账本'
                          : '下一步',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 第一页：截图分享识别。
  Widget _shareStep(ThemeData theme, ColorScheme colors) {
    return const _StepScroll(
      key: ValueKey('onboarding-step-share'),
      title: '截图分享识别',
      subtitle: '支付完截一张图分享给「寄己记」，它在本机认出金额和商户。',
      illustration: _OnboardingFigure(
        key: ValueKey('onboarding-share-preview'),
        asset: 'assets/onboarding/share_recognize.png',
      ),
      bullets: [
        '在微信、支付宝的支付成功页截图，点分享选「寄己记」',
        '图片不保存、不上传，识别完立即丢弃',
        '认出金额、商户与时间，结果先进待确认，确认后才入账',
        '不需要任何权限，装好就能用',
      ],
    );
  }

  /// 第二页：通知识别。
  Widget _notifyStep(ThemeData theme, ColorScheme colors) {
    final status = _status;
    return _StepScroll(
      key: const ValueKey('onboarding-step-notify'),
      title: '通知识别',
      subtitle: '支付通知一到就直接入账，不用每次截图。',
      illustration: const _OnboardingFigure(
        key: ValueKey('onboarding-notify-preview'),
        asset: 'assets/onboarding/notify_recognize.png',
      ),
      bullets: const [
        '微信、支付宝的支付通知到达时自动记一笔',
        '需要在系统「通知使用权」里开启「寄己记通知采集」',
        '只读支付类通知里的金额与商户，不碰聊天内容',
        '识别结果同样先进待确认，确认后才入账',
      ],
      action: [
        LedgerGlassCard(
          child: _permissionRow(
            _Permission.notificationAccess,
            granted: status?.notificationAccess,
            compact: true,
          ),
        ),
      ],
    );
  }

  /// 第三页：更多识别方式（可选的进阶项）。
  Widget _advancedStep(ThemeData theme, ColorScheme colors) {
    final status = _status;
    return _StepScroll(
      key: const ValueKey('onboarding-step-advanced'),
      title: '更多识别方式',
      subtitle: '都是可选的，用不到就一直关着；随时可以在设置里再开。',
      action: [
        LedgerGlassCard(
          child: Column(
            children: [
              _permissionRow(_Permission.sms, granted: status?.sms),
              _permissionRow(
                _Permission.accessibility,
                granted: status?.accessibility,
              ),
              _permissionRow(
                _Permission.notifications,
                granted: status?.notifications,
              ),
              _permissionRow(_Permission.battery, granted: status?.battery),
            ],
          ),
        ),
        const SizedBox(height: 12),
        LedgerGlassCard(child: _autoStartRow(theme, colors, status)),
      ],
    );
  }

  Widget _autoStartRow(
    ThemeData theme,
    ColorScheme colors,
    _PermissionStatus? status,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.battery_saver_outlined,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('自启动 / 后台管理', style: theme.settingsItemTitle),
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
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else ...[
            TextButton(
              onPressed: _finishing ? null : _openAutoStart,
              child: const Text('去设置'),
            ),
            if (status?.autoStart != true)
              TextButton(
                onPressed: _finishing ? null : _confirmAutoStart,
                child: const Text('我已允许'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _permissionRow(
    _Permission permission, {
    required bool? granted,
    bool compact = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = _busy == permission;
    final on = granted == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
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
                Text(_descriptionOf(permission), style: theme.settingsCaption),
                if (!compact) ...[
                  const SizedBox(height: 2),
                  Text(
                    _consequenceOf(permission),
                    style: theme.settingsCaption?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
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

/// 一页引导内容：标题、图解、要点与可选的底部卡片。
class _StepScroll extends StatelessWidget {
  const _StepScroll({
    super.key,
    required this.title,
    required this.subtitle,
    this.illustration,
    this.bullets = const [],
    this.action = const [],
  });

  final String title;
  final String subtitle;
  final Widget? illustration;
  final List<String> bullets;

  /// 插图与要点之间的主要操作。
  final List<Widget> action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      children: [
        Text(title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        if (illustration != null) ...[
          const SizedBox(height: 20),
          illustration!,
        ],
        for (final widget in action) ...[
          const SizedBox(height: 16),
          widget,
        ],
        if (bullets.isNotEmpty) const SizedBox(height: 20),
        for (final bullet in bullets)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Icon(
                    Icons.circle,
                    size: 6,
                    color: colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(bullet, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 引导页的图解插图：安卓模拟器上截的系统界面。
class _OnboardingFigure extends StatelessWidget {
  const _OnboardingFigure({super.key, required this.asset});

  final String asset;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Image.asset(asset, fit: BoxFit.contain, excludeFromSemantics: true),
    );
  }
}

String _titleOf(_Permission permission) => switch (permission) {
  _Permission.notificationAccess => '通知使用权',
  _Permission.accessibility => '无障碍识别',
  _Permission.sms => '短信识别',
  _Permission.notifications => '记账提醒',
  _Permission.battery => '电池优化',
};

String _descriptionOf(_Permission permission) => switch (permission) {
  _Permission.notificationAccess =>
    '在系统「通知使用权」里开启「寄己记通知采集」。',
  _Permission.accessibility =>
    '自动读取支付结果页；读文字还是截图识别可在「设置 → 高级 → 无障碍识别管理」里配置。',
  _Permission.sms => '银行短信里的金额、余额与卡尾号自动入账。',
  _Permission.notifications => '记到新流水时提醒，正文只报条数。',
  _Permission.battery => '把应用加入电池白名单，避免后台采集被清理。',
};

String _consequenceOf(_Permission permission) => switch (permission) {
  _Permission.notificationAccess => '不开：支付通知不会自动入账。',
  _Permission.accessibility => '不开：支付页面不会自动入账。',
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
}
