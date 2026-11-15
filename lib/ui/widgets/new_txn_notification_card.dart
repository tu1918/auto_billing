import 'package:flutter/material.dart';

import '../../ports/txn_notifier.dart';

/// 设置里的「新流水提醒」：说明只报条数、不报金额，并给出开启与系统设置入口。
final class NewTxnNotificationCard extends StatefulWidget {
  const NewTxnNotificationCard({super.key, required this.notifier});

  final TxnNotifier notifier;

  @override
  State<NewTxnNotificationCard> createState() => _NewTxnNotificationCardState();
}

class _NewTxnNotificationCardState extends State<NewTxnNotificationCard>
    with WidgetsBindingObserver {
  NotifyState? _state;
  bool _busy = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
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

  Future<void> _refresh() async {
    try {
      final state = await widget.notifier.status();
      if (!mounted) return;
      setState(() => _state = state);
    } catch (_) {
      if (!mounted) return;
      setState(() => _state = NotifyState.denied);
    }
  }

  Future<void> _enable() async {
    setState(() => _busy = true);
    try {
      final granted = await widget.notifier.requestPermission();
      if (!mounted) return;
      if (!granted) {
        _show('系统通知未开启，可在「系统设置」里打开');
      }
      await _refresh();
    } catch (error) {
      if (mounted) _show('开启通知失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSettings() async {
    try {
      await widget.notifier.openSettings();
    } catch (error) {
      if (mounted) _show('打开系统设置失败：$error');
    }
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_state == NotifyState.unsupported) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final granted = _state == NotifyState.granted;
    final status = _state == null
        ? '检查中…'
        : granted
        ? '已开启'
        : '未开启';
    final statusColor = granted
        ? theme.colorScheme.primary
        : theme.colorScheme.tertiary;

    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(
                    granted
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_off_outlined,
                    size: 20,
                    color: statusColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('新流水提醒', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          status,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '新流水只报条数；转账提醒带对方与金额。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!granted)
                        TextButton.icon(
                          onPressed: _busy ? null : _enable,
                          icon: const Icon(
                            Icons.notifications_active_outlined,
                            size: 18,
                          ),
                          label: const Text('开启通知'),
                        ),
                      TextButton.icon(
                        onPressed: _busy ? null : _openSettings,
                        icon: const Icon(Icons.settings_outlined, size: 18),
                        label: const Text('系统设置'),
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
}
