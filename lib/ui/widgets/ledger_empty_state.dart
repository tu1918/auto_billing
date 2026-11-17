import 'package:flutter/material.dart';

/// 空状态统一排版：图标、标题、一句说明与操作。
/// 列表页、账户页和详情页共用，避免同一个产品里出现两套空状态。
final class LedgerEmptyState extends StatelessWidget {
  const LedgerEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
    this.compact = false,
    this.padding = const EdgeInsets.all(32),
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;
  final bool compact;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: compact ? 36 : 48, color: colors.onSurfaceVariant),
          SizedBox(height: compact ? 12 : 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (actions.isNotEmpty) ...[
            SizedBox(height: compact ? 16 : 20),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}
