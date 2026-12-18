import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
import '../theme/ledger_theme.dart';

/// iOS 采集引导。
///
/// 首次引导只讲最快能用的路径：导入截图、本地识别、手动确认。
/// 快捷指令、短信自动化与来源提示属于进阶配置，从设置页按需进入。
final class IosOnboardingPage extends StatefulWidget {
  const IosOnboardingPage({
    super.key,
    required this.onDone,
    this.device,
    this.notifier,
    this.advancedSetup = false,
  });

  /// 完成或跳过时调用；由调用方负责落盘完成标记与页面切换。
  final Future<void> Function() onDone;

  final DeviceBridge? device;
  final TxnNotifier? notifier;

  /// 设置页展示快捷指令与自动化配置；首次引导默认只保留两步。
  final bool advancedSetup;

  @override
  State<IosOnboardingPage> createState() => _IosOnboardingPageState();
}

class _IosOnboardingPageState extends State<IosOnboardingPage> {
  int _index = 0;
  bool _busy = false;

  static const _basicSteps = [
    _OnboardingStep(
      title: '先记第一笔',
      body:
          'iOS 不允许 App 读取其他 App 的通知或屏幕。先不用配置自动化：'
          '在单笔支付成功页截屏预览点分享选择寄己记，或从相册导入截图，App 会在本机识别并进入待确认。',
      bullets: [
        '只在单笔支付成功页截屏，再点分享选择寄己记',
        '不要传历史账单列表，App 不按整张列表自动记账',
        '也可以从相册导入支付截图，识别不离开手机',
        '识别结果先确认，不会直接改账',
        '也可以先手动记账或导入账单',
        '快捷指令自动化稍后可在设置里配置',
      ],
    ),
    _OnboardingStep(
      title: '新流水提醒',
      body: '识别到新流水时发一条本地通知，只报条数，不带金额、商户与账户。',
      bullets: ['稍后可以在系统设置里关闭通知', '通知不是采集权限，不影响记账'],
    ),
  ];

  static const _advancedSteps = [
    _OnboardingStep(
      title: '支付截图快捷指令',
      body: '配置后可以从支付成功页更快截屏并交给本 App，识别仍在手机本地完成。',
      bullets: [
        '点下面的「一键配置」，在快捷指令页点「添加快捷指令」',
        '这条快捷指令会：获取当前 App → 截屏 → 寄己记识别',
        '不配置快捷指令时，也可以在截屏预览点分享选择寄己记',
        '设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下 → 选择这条快捷指令',
        '打开微信/支付宝的支付成功页，轻点背面试一次',
        '详情页上的「全部账单」是入口链接，不影响识别',
        '图片只在本机暂存与识别，识别后立即删除，不上传',
      ],
    ),
    _OnboardingStep(
      title: '银行短信',
      body: '让快捷指令在收到银行短信时自动把正文交给本 App。不常用银行短信可以先跳过。',
      bullets: [
        '快捷指令 → 自动化 → 信息，按发件人或关键词过滤',
        '添加本 App 的「记录银行短信」动作',
        '把短信正文和发件人变量传给动作',
        '关闭「运行前询问」，否则每条短信都会弹确认',
      ],
      optional: true,
    ),
    _OnboardingStep(
      title: '来源提示',
      body:
          '为微信、支付宝各建一条「App」自动化，记录打开与关闭时间；'
          '截图进来时可以据此判断来自哪个 App。',
      bullets: [
        '自动化 → App → 选择微信 → 打开 → 添加「记录应用活动」，活动填 open',
        '再建一条微信关闭自动化，活动填 close',
        '支付宝同样建两条',
        '不建也能用，App 会按截图内容识别平台，只是准确率略低',
      ],
      optional: true,
    ),
  ];

  List<_OnboardingStep> get _steps =>
      widget.advancedSetup ? _advancedSteps : _basicSteps;

  bool get _isLast => _index == _steps.length - 1;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) _show('操作失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _requestNotifications() => _run(() async {
    final notifier = widget.notifier;
    if (notifier == null) {
      _show('当前平台没有通知入口');
      return;
    }
    final granted = await notifier.requestPermission();
    if (mounted) {
      _show(granted ? '已允许新流水提醒' : '未允许通知，可稍后在设置里开启');
    }
  });

  Future<void> _openShortcuts() => _run(() async {
    final device = widget.device;
    if (device == null) {
      _show('当前平台没有快捷指令入口');
      return;
    }
    await device.openShortcuts();
  });

  Future<void> _openPaymentShortcutSetup() => _run(() async {
    final device = widget.device;
    if (device == null) {
      _show('当前平台没有快捷指令入口');
      return;
    }
    await device.openPaymentShortcutSetup();
  });

  Future<void> _openAppSettings() => _run(() async {
    final device = widget.device;
    if (device == null) {
      _show('当前平台没有应用设置入口');
      return;
    }
    await device.openAppSettings();
  });

  Future<void> _importScreenshot() => _run(() async {
    final device = widget.device;
    if (device == null) {
      _show('当前平台不支持相册导入');
      return;
    }
    final message = await device.importScreenshot();
    if (mounted) _show(message ?? '已取消导入');
  });

  Future<void> _finish() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onDone();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final step = _steps[_index];
    final progress = (_index + 1) / _steps.length;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    widget.advancedSetup
                        ? 'iOS 进阶设置 · ${_index + 1}/${_steps.length}'
                        : '第 ${_index + 1}/${_steps.length} 步',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _busy ? null : _finish,
                    child: Text(widget.advancedSetup ? '完成' : '跳过'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: context.ledgerShapes.circular(2),
                child: LinearProgressIndicator(value: progress, minHeight: 4),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              step.title,
                              style: theme.textTheme.headlineSmall,
                            ),
                          ),
                          if (step.optional)
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Chip(
                                label: const Text('可选'),
                                visualDensity: VisualDensity.compact,
                                side: BorderSide(color: colors.outlineVariant),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        step.body,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      for (final bullet in step.bullets)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.circle,
                                size: 6,
                                color: colors.primary,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  bullet,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_stepActions() case final actions?) ...[
                        const SizedBox(height: 8),
                        actions,
                      ],
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  if (_index > 0)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _index -= 1),
                      child: const Text('上一步'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () {
                            if (_isLast) {
                              _finish();
                            } else {
                              setState(() => _index += 1);
                            }
                          },
                    child: Text(_busy ? '保存中…' : (_isLast ? '开始使用' : '下一步')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _stepActions() {
    if (!widget.advancedSetup) {
      final actions = <Widget>[
        if (_index == 0)
          FilledButton.icon(
            key: const ValueKey('ios-onboarding-import-screenshot'),
            onPressed: _busy ? null : _importScreenshot,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('从相册导入截图'),
          ),
        if (_index == 1)
          OutlinedButton.icon(
            key: const ValueKey('ios-onboarding-notify'),
            onPressed: _busy ? null : _requestNotifications,
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('允许通知'),
          ),
      ];
      if (actions.isEmpty) return null;
      return Wrap(spacing: 8, runSpacing: 8, children: actions);
    }

    final actions = <Widget>[
      if (_index == 0) ...[
        FilledButton.icon(
          key: const ValueKey('ios-onboarding-shortcut-setup'),
          onPressed: _busy ? null : _openPaymentShortcutSetup,
          icon: const Icon(Icons.bolt_outlined),
          label: const Text('一键配置快捷指令'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('ios-onboarding-import-screenshot'),
          onPressed: _busy ? null : _importScreenshot,
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('从相册导入截图'),
        ),
      ],
      if (_index > 0)
        FilledButton.icon(
          key: const ValueKey('ios-onboarding-shortcuts'),
          onPressed: _busy ? null : _openShortcuts,
          icon: const Icon(Icons.bolt_outlined),
          label: const Text('打开快捷指令'),
        ),
      TextButton.icon(
        key: const ValueKey('ios-onboarding-app-settings'),
        onPressed: _busy ? null : _openAppSettings,
        icon: const Icon(Icons.settings_outlined),
        label: const Text('打开本 App 设置'),
      ),
    ];
    return Wrap(spacing: 8, runSpacing: 8, children: actions);
  }
}

final class _OnboardingStep {
  const _OnboardingStep({
    required this.title,
    required this.body,
    required this.bullets,
    this.optional = false,
  });

  final String title;
  final String body;
  final List<String> bullets;
  final bool optional;
}
