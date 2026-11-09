import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';

/// 保活提示卡：无障碍与电池优化可直接读状态，自启动与最近任务锁定只能手动确认。
/// 无障碍或电池优化没就绪时默认展开；用户从系统设置返回时重新读取状态。
final class BackgroundKeepAliveCard extends StatefulWidget {
  const BackgroundKeepAliveCard({
    super.key,
    required this.bridge,
    this.startExpanded = false,
  });

  final DeviceBridge bridge;
  final bool startExpanded;

  @override
  State<BackgroundKeepAliveCard> createState() =>
      _BackgroundKeepAliveCardState();
}

class _BackgroundKeepAliveCardState extends State<BackgroundKeepAliveCard>
    with WidgetsBindingObserver {
  DeviceHealthStatus? _health;
  bool _failed = false;
  bool _busy = false;
  bool _expanded = false;
  bool _autoExpanded = false;
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshHealth();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshHealth();
    }
  }

  Future<void> _refreshHealth() async {
    DeviceHealthStatus? health;
    var failed = false;
    try {
      health = await widget.bridge.health();
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _health = health;
      _failed = failed;
      final ready =
          health != null &&
          health.accessibilityEnabled &&
          health.batteryOptimizationIgnored;
      if (!_autoExpanded) {
        _autoExpanded = true;
        _expanded = widget.startExpanded || !ready;
      } else if (!widget.startExpanded && ready && _expanded && !_touched) {
        _expanded = false;
      }
    });
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool refresh = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能完成操作，请到系统设置中手动检查')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (refresh && mounted) await _refreshHealth();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final health = _health;
    final accessibilityOn = health?.accessibilityEnabled ?? false;
    final batteryOn = health?.batteryOptimizationIgnored ?? false;
    final autoStartAt = health?.autoStartConfirmedAt;
    final recentTaskAt = health?.recentTaskLockedConfirmedAt;

    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () {
              setState(() {
                _touched = true;
                _expanded = !_expanded;
              });
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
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
                        Text('保持自动记账运行', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(_summary, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '微信 / 支付宝的支付页面只在你停留的几秒内可读。系统或厂商清理后台后，'
                    '页面识别会停止。请把本应用加入无障碍、电池优化与自启动白名单；'
                    '最近任务锁定无法自动检测，需要你手动确认。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  _row(
                    icon: _statusIcon(
                      _failed || health == null,
                      accessibilityOn,
                    ),
                    color: _statusColor(
                      _failed || health == null,
                      accessibilityOn,
                    ),
                    title: '无障碍服务',
                    value: _flagText(accessibilityOn, on: '已开启', off: '未开启'),
                    actions: [
                      if (!accessibilityOn)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  widget.bridge.openAccessibilitySettings,
                                ),
                          child: const Text('去开启'),
                        ),
                    ],
                  ),
                  _row(
                    icon: _statusIcon(_failed || health == null, batteryOn),
                    color: _statusColor(_failed || health == null, batteryOn),
                    title: '电池优化',
                    value: _flagText(batteryOn, on: '已加入白名单', off: '未加入白名单'),
                    actions: [
                      if (!batteryOn)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  widget.bridge.openBatteryOptimizationSettings,
                                ),
                          child: const Text('去设置'),
                        ),
                    ],
                  ),
                  _row(
                    icon: autoStartAt == null
                        ? Icons.help_outline
                        : Icons.check_circle_outline,
                    color: autoStartAt == null
                        ? colors.onSurfaceVariant
                        : colors.primary,
                    title: '自启动 / 后台管理',
                    value: _confirmedText(autoStartAt),
                    actions: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(widget.bridge.openAutoStartSettings),
                        child: const Text('去管理'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                widget.bridge.confirmAutoStart,
                                refresh: true,
                              ),
                        child: const Text('我已设置'),
                      ),
                    ],
                  ),
                  _row(
                    icon: recentTaskAt == null
                        ? Icons.help_outline
                        : Icons.check_circle_outline,
                    color: recentTaskAt == null
                        ? colors.onSurfaceVariant
                        : colors.primary,
                    title: '最近任务锁定',
                    value: _confirmedText(recentTaskAt),
                    actions: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                widget.bridge.confirmRecentTaskLocked,
                                refresh: true,
                              ),
                        child: const Text('我已锁定'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String get _summary {
    if (_failed) return '无法读取系统状态，请手动检查';
    final health = _health;
    if (health == null) return '正在读取系统状态';
    final done = [
      health.accessibilityEnabled,
      health.batteryOptimizationIgnored,
      health.autoStartConfirmedAt != null,
      health.recentTaskLockedConfirmedAt != null,
    ].where((item) => item).length;
    return '$done/4 项已就绪';
  }

  String _flagText(bool value, {required String on, required String off}) {
    if (_failed) return '未能读取';
    if (_health == null) return '检测中';
    return value ? on : off;
  }

  String _confirmedText(DateTime? value) =>
      value == null ? '未确认' : '上次确认：${_localTime(value)}';

  IconData _statusIcon(bool unknown, bool on) => unknown
      ? Icons.help_outline
      : on
      ? Icons.check_circle_outline
      : Icons.error_outline;

  Color _statusColor(bool unknown, bool on) {
    final colors = Theme.of(context).colorScheme;
    if (unknown) return colors.onSurfaceVariant;
    return on ? colors.primary : colors.error;
  }

  Widget _row({
    required IconData icon,
    required Color color,
    required String title,
    required String value,
    required List<Widget> actions,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyMedium),
                Text(
                  value,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

String _localTime(DateTime value) {
  final local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
