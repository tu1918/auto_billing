import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import '../account_tracking_scope.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';

/// 新流水提醒设置页：系统权限与各类型通知开关集中展示。
final class NewTxnNotificationSettingsPage extends StatefulWidget {
  const NewTxnNotificationSettingsPage({
    super.key,
    required this.notifier,
    required this.prefs,
  });

  final TxnNotifier notifier;
  final UiPrefsUseCase prefs;

  @override
  State<NewTxnNotificationSettingsPage> createState() =>
      _NewTxnNotificationSettingsPageState();
}

class _NewTxnNotificationSettingsPageState
    extends State<NewTxnNotificationSettingsPage>
    with WidgetsBindingObserver {
  NotifyState? _state;
  bool _busy = false;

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
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final state = _state;
    final granted = state == NotifyState.granted;
    final accountTrackingEnabled = AccountTrackingScope.enabledOf(
      context,
      fallback: true,
    );
    final notificationTypes = [
      for (final type in TxnNotifyType.values)
        if (accountTrackingEnabled || type != TxnNotifyType.accountConfirm)
          type,
    ];

    return Scaffold(
      appBar: const LedgerAppBar(title: Text('新流水提醒')),
      body: state == NotifyState.unsupported
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  '当前平台不支持新流水提醒。',
                  style: theme.settingsCaption,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              key: const ValueKey('new-txn-notification-settings-list'),
              padding: EdgeInsets.fromLTRB(
                spacing.pagePadding,
                8,
                spacing.pagePadding,
                32,
              ),
              children: [
                LedgerGlassCard(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: [
                        for (final type in notificationTypes) ...[
                          LedgerSwitchListTile(
                            controlKey: ValueKey('notify-${type.name}'),
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: widget.prefs.isNotificationEnabled(type),
                            onChanged: _busy
                                ? null
                                : (value) => _toggle(type, value),
                            title: Text(
                              _labelOf(type),
                              style: theme.settingsItemTitle,
                            ),
                          ),
                          if (type != notificationTypes.last)
                            const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
                ),
                if (!granted) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '系统通知未开启，下面的开关暂时不会发出提醒。',
                      style: theme.settingsCaption?.copyWith(
                        color: theme.colorScheme.tertiary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      LedgerGlassButton(
                        onPressed: _busy ? null : _enable,
                        height: 40,
                        variant: LedgerGlassButtonVariant.transparent,
                        foregroundColor: theme.colorScheme.primary,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.notifications_active_outlined, size: 18),
                            SizedBox(width: 6),
                            Text('开启通知'),
                          ],
                        ),
                      ),
                      LedgerGlassButton(
                        onPressed: _busy ? null : _openSettings,
                        height: 40,
                        variant: LedgerGlassButtonVariant.transparent,
                        foregroundColor: theme.colorScheme.primary,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.settings_outlined, size: 18),
                            SizedBox(width: 6),
                            Text('系统设置'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

String _labelOf(TxnNotifyType type) => switch (type) {
  TxnNotifyType.accountConfirm => '支出账户确认通知',
  TxnNotifyType.newTxn => '新流水通知',
  TxnNotifyType.wechatTransfer => '微信转账通知',
  TxnNotifyType.captureMissed => '未识别到流水通知',
};
