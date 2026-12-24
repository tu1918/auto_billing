import 'package:flutter/material.dart';

/// 分组标题：卡片外的「小号灰字 + 右侧操作」。
///
/// 卡片里不再另起一行标题；操作（如「新建」「查看更多」「新增子计划」）和标题
/// 同一行，统一用 [TextButton] / `TextButton.icon`，与「周期支出规则」等列表页
/// 保持同一种视觉。
final class LedgerSectionHeader extends StatelessWidget {
  const LedgerSectionHeader(
    this.title, {
    super.key,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(4, 18, 0, 8),
  });

  final String title;

  /// 右侧操作：按声明顺序排在标题右边。
  final List<Widget> actions;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
