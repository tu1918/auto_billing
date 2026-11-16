import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_card.dart';

/// 保活提示卡：无障碍与电池优化可直接读状态，自启动与最近任务锁定只能手动确认。
/// 默认收起，标题下用「x/4 未开启」或「已开启」概括四项状态。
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
  late bool _expanded = widget.startExpanded;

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
    final allReady = _doneCount == 4;

    return LedgerGlassCard(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: context.ledgerShapes.chipRadius,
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
                        Text('保持自动记账运行', style: theme.settingsCardTitle),
                        const SizedBox(height: 2),
                        Text(
                          _summary,
                          style: theme.settingsCaption?.copyWith(
                            color: health != null && !allReady
                                ? colors.tertiary
                                : colors.onSurfaceVariant,
                          ),
                        ),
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
                      if (autoStartAt == null)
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
                      if (recentTaskAt == null)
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

  int get _doneCount {
    final health = _health;
    if (health == null) return 0;
    return [
      health.accessibilityEnabled,
      health.batteryOptimizationIgnored,
      health.autoStartConfirmedAt != null,
      health.recentTaskLockedConfirmedAt != null,
    ].where((item) => item).length;
  }

  String get _summary {
    if (_failed) return '无法读取系统状态，请手动检查';
    final health = _health;
    if (health == null) return '正在读取系统状态';
    final done = _doneCount;
    if (done == 4) return '已开启';
    return '${4 - done}/4 未开启';
  }

  String _flagText(bool value, {required String on, required String off}) {
    if (_failed) return '未能读取';
    if (_health == null) return '检测中';
    return value ? on : off;
  }

  String _confirmedText(DateTime? value) => value == null ? '未确认' : '已确认';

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
                Text(title, style: theme.settingsItemTitle),
                Text(
                  value,
                  style: theme.settingsCaption?.copyWith(color: color),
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
