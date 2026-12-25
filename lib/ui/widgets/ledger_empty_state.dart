import 'package:flutter/material.dart';

/// 列表空态的单行说明：不套卡片，只讲这块内容的作用与数据从哪来，
/// 也不写「还没有 xxx」这种一眼就能看出来的废话。
/// 版式与周期规则详情页的空态一致。
final class LedgerEmptyHint extends StatelessWidget {
  const LedgerEmptyHint(
    this.text, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(4, 0, 4, 8),
  });

  final String text;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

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
