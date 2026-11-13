import 'package:flutter/material.dart';

import '../../application/capture/capture_runner.dart';
import '../../application/usecases/page_extensions.dart';
import '../../ports/device_bridge.dart';
import '../../ports/txn_notifier.dart';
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
    this.onChanged,
  });

  final int opCount;
  final String dataDirectory;
  final DeviceBridge device;
  final CaptureRunner? capture;
  final TxnNotifier? notifier;
  final PageExtensionService? pageExtensions;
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
