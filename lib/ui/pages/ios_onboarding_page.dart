import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
import '../theme/ledger_theme.dart';

/// iOS 采集引导。iOS 没有通知/无障碍采集，用户必须手动建快捷指令；
/// 这里把「能做什么、要配什么、怎么验证」讲清楚，所有步骤都可跳过。
///
/// 纯 Flutter，不依赖任何 iOS API；权限与快捷指令的创建动作由用户在系统里完成。
final class IosOnboardingPage extends StatefulWidget {
  const IosOnboardingPage({
    super.key,
    required this.onDone,
    this.device,
    this.notifier,
  });

  /// 完成或跳过时调用；由调用方负责落盘完成标记与页面切换。
  final Future<void> Function() onDone;

  final DeviceBridge? device;
  final TxnNotifier? notifier;

  @override
  State<IosOnboardingPage> createState() => _IosOnboardingPageState();
}

class _IosOnboardingPageState extends State<IosOnboardingPage> {
  int _index = 0;
  bool _busy = false;

  static const _steps = [
    _OnboardingStep(
      title: 'iOS 上的自动记账',
      body:
          'iOS 不允许 App 读取其他 App 的通知或屏幕。流水账本不会在后台偷看；'
          '只有你截图、或短信到达时，系统才会把那一份内容交给它。',
      bullets: [
        '支付截图：识别后先进入待确认，不会直接改账',
        '银行短信：由快捷指令把短信内容转给本 App',
        '账单文件：继续用手动导入',
      ],
    ),
    _OnboardingStep(
      title: '通知权限',
      body: '识别到新流水时发一条本地通知，只报条数，不带金额、商户与账户。',
      bullets: ['稍后可以在系统设置里关闭通知', '通知不是采集权限，不影响记账'],
    ),
    _OnboardingStep(
      title: '支付截图',
      body: '用快捷指令截屏并交给本 App，识别在本机完成。',
      bullets: [
        '在快捷指令里新建「记录支付截图」：先「截屏」，再添加本 App 的「记录支付截图」动作',
        '设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下 → 选择这条快捷指令',
        '打开微信/支付宝的支付成功页，轻点背面试一次',
        '图片只在本机识别，不保存、不上传',
      ],
    ),
    _OnboardingStep(
      title: '银行短信（可选）',
      body: '让快捷指令在收到银行短信时自动把正文交给本 App。',
      bullets: [
        '快捷指令 → 自动化 → 信息，按发件人或关键词过滤',
        '添加本 App 的「记录银行短信」动作',
        '关闭「运行前询问」，否则每条短信都会弹确认',
      ],
      optional: true,
    ),
    _OnboardingStep(
      title: '来源提示（可选）',
      body:
          '为微信、支付宝各建一条「App」自动化，记录打开与关闭时间；'
          '截图进来时可以据此判断来自哪个 App。',
      bullets: [
        '自动化 → App → 选择微信 → 打开/关闭 → 添加「记录应用活动」',
        '支付宝同样建一条',
        '不建也能用，App 会按截图内容识别平台，只是准确率略低',
      ],
      optional: true,
    ),
    _OnboardingStep(
      title: '第一条流水',
      body: '任选一种开始；跳过也没关系，账本、手动记账和账单导入仍然可用。',
      bullets: ['去截一张支付页', '手动记一笔', '导入账单文件'],
    ),
  ];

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
                    '第 ${_index + 1}/${_steps.length} 步',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _busy ? null : _finish,
                    child: const Text('跳过'),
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
    final actions = <Widget>[
      if (_index == 1)
        OutlinedButton.icon(
          key: const ValueKey('ios-onboarding-notify'),
          onPressed: _busy ? null : _requestNotifications,
          icon: const Icon(Icons.notifications_active_outlined),
          label: const Text('允许通知'),
        ),
      if (_index == 2) ...[
        FilledButton.icon(
          key: const ValueKey('ios-onboarding-shortcuts'),
          onPressed: _busy ? null : _openShortcuts,
          icon: const Icon(Icons.bolt_outlined),
          label: const Text('打开快捷指令'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('ios-onboarding-import-screenshot'),
          onPressed: _busy ? null : _importScreenshot,
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('从相册导入截图'),
        ),
      ],
      if (_index >= 1 && _index <= 4)
        TextButton.icon(
          key: const ValueKey('ios-onboarding-app-settings'),
          onPressed: _busy ? null : _openAppSettings,
          icon: const Icon(Icons.settings_outlined),
          label: const Text('打开本 App 设置'),
        ),
      if (_index == 3 || _index == 4)
        TextButton.icon(
          onPressed: _busy ? null : _openShortcuts,
          icon: const Icon(Icons.bolt_outlined),
          label: const Text('打开快捷指令'),
        ),
    ];
    if (actions.isEmpty) return null;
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
