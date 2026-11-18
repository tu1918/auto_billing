import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_card.dart';
import 'ledger_controls.dart';

/// 设置里的通知卡：默认收起，展开后按通知类型给开关。
/// 系统通知权限单独处理；类型开关只决定应用要不要发。
final class NewTxnNotificationCard extends StatefulWidget {
  const NewTxnNotificationCard({
    super.key,
    required this.notifier,
    required this.prefs,
  });

  final TxnNotifier notifier;
  final UiPrefsUseCase prefs;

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

  Future<void> _toggle(TxnNotifyType type, bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.prefs.setNotificationEnabled(type, enabled: enabled);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) _show('保存通知设置失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_state == NotifyState.unsupported) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final granted = _state == NotifyState.granted;
    final enabledCount = granted
        ? TxnNotifyType.values.where(widget.prefs.isNotificationEnabled).length
        : 0;
    final allEnabled = granted && enabledCount == TxnNotifyType.values.length;
    final status = _state == null
        ? '检查中…'
        : allEnabled
        ? '已开启'
        : '${TxnNotifyType.values.length - enabledCount}/'
              '${TxnNotifyType.values.length} 未开启';
    final statusColor = allEnabled
        ? theme.colorScheme.primary
        : theme.colorScheme.tertiary;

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
                    allEnabled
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
                        Text('新流水提醒', style: theme.settingsCardTitle),
                        const SizedBox(height: 2),
                        Text(
                          status,
                          style: theme.settingsCaption?.copyWith(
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final type in TxnNotifyType.values)
                    LedgerSwitchListTile(
                      controlKey: ValueKey('notify-${type.name}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: widget.prefs.isNotificationEnabled(type),
                      onChanged: _busy ? null : (value) => _toggle(type, value),
                      title: Text(
                        _labelOf(type),
                        style: theme.settingsItemTitle,
                      ),
                      subtitle: Text(
                        _descriptionOf(type),
                        style: theme.settingsCaption,
                      ),
                    ),
                  if (!granted) ...[
                    const SizedBox(height: 4),
                    Text(
                      '系统通知未开启，下面的开关暂时不会发出提醒。',
                      style: theme.settingsCaption?.copyWith(
                        color: theme.colorScheme.tertiary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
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

String _labelOf(TxnNotifyType type) => switch (type) {
  TxnNotifyType.accountConfirm => '支出账户确认通知',
  TxnNotifyType.newTxn => '新流水通知',
  TxnNotifyType.wechatTransfer => '微信转账通知',
};

String _descriptionOf(TxnNotifyType type) => switch (type) {
  TxnNotifyType.accountConfirm => '流水已记下但支出账户未确定时提醒',
  TxnNotifyType.newTxn => '只报条数，不带金额与商户',
  TxnNotifyType.wechatTransfer => '转账发起、对方收款或缺出账账户时提醒',
};
