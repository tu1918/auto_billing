import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/account_prefs.dart';
import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/replay_wechat_transfers.dart';
import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
import '../widgets/app_defaults_card.dart';
import '../widgets/background_keep_alive_card.dart';
import '../widgets/capture_status_card.dart';
import '../widgets/new_txn_notification_card.dart';
import '../widgets/page_extension_card.dart';

/// 设置：自动记账采集、新流水提醒、保活提示与本地数据信息。
final class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.opCount,
    required this.dataDirectory,
    required this.device,
    this.capture,
    this.notifier,
    this.pageExtensions,
    this.session,
    this.accountPrefs,
    this.onChanged,
  });

  final int opCount;
  final String dataDirectory;
  final DeviceBridge device;
  final CaptureRunner? capture;
  final TxnNotifier? notifier;
  final PageExtensionService? pageExtensions;
  final LedgerSession? session;
  final AccountPrefsUseCase? accountPrefs;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          if (capture != null)
            CaptureStatusCard(runner: capture!, startExpanded: true)
          else
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('当前平台不支持通知与短信采集。'),
              ),
            ),
          if (notifier != null) ...[
            const SizedBox(height: 20),
            NewTxnNotificationCard(notifier: notifier!),
          ],
          if (session != null && accountPrefs != null) ...[
            const SizedBox(height: 20),
            AppDefaultsCard(
              session: session!,
              prefs: accountPrefs!,
              extensions: pageExtensions?.extensions ?? const [],
              onChanged: onChanged,
            ),
          ],
          const SizedBox(height: 20),
          BackgroundKeepAliveCard(bridge: device, startExpanded: true),
          if (pageExtensions != null) ...[
            const SizedBox(height: 20),
            PageExtensionCard(
              service: pageExtensions!,
              device: device,
              onChanged: onChanged,
            ),
          ],
          if (session != null) ...[
            const SizedBox(height: 20),
            _WechatTransferReplayCard(
              session: session!,
              onChanged: onChanged,
            ),
          ],
          const SizedBox(height: 20),
          Text('数据与诊断', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('op 记录 $opCount 条', style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 8),
                  Text('数据目录', style: theme.textTheme.labelLarge),
                  SelectableText(
                    dataDirectory,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '账本、采集原文与日志都只存在本机。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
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
        title: const Text('重新解析历史微信转账'),
        content: const Text(
          '历史转出可能变成「未确认出账账户」，暂时离开流水；'
          '可在微信转账区块补上账户后重新入账。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('开始'),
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已重放 $count 条历史微信转账')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('重放失败：$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('微信转账', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(
              '用状态机重新解析历史微信转账页面。默认关闭，历史转出可能需要补账户。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: _busy ? null : _run,
              child: Text(_busy ? '正在重放…' : '用状态机重新解析历史微信转账'),
            ),
          ],
        ),
      ),
    );
  }
}
