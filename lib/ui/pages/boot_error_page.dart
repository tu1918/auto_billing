import 'package:flutter/material.dart';
import '../widgets/ledger_app_bar.dart';

final class BootErrorPage extends StatelessWidget {
  const BootErrorPage({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const LedgerAppBar(title: Text('启动失败')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Icon(Icons.error_outline, size: 40, color: theme.colorScheme.error),
          const SizedBox(height: 12),
          Text('账本数据没有加载成功', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            '数据不会被覆盖。修复后可以重试；诊断日志已写入应用私有目录。',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          SelectableText(
            message,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
