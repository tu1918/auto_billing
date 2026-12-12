import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 底部弹层的统一骨架：标题区 + 可滚动内容 + 固定操作区。
///
/// 键盘与系统手势区按较大的一边补齐；内容高度按扣除该 inset 后的
/// 比例限制，避免键盘弹出或超长内容把标题、操作按钮挤出屏幕。
final class LedgerModalSheet extends StatelessWidget {
  const LedgerModalSheet({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.trailing,
    this.footer,
    this.scrollable = true,
    this.maxHeightFactor = 0.88,
    this.contentPadding = const EdgeInsets.fromLTRB(20, 4, 20, 0),
  });

  final Widget child;
  final String? title;
  final String? subtitle;

  /// 标题右侧的状态徽标或轻量操作；主要确认/取消放在 [footer]。
  final Widget? trailing;

  /// 固定在底部的操作区，通常是一行取消 / 确认按钮。
  final Widget? footer;

  /// 表单等需要跟随内容高度的对象传 true；列表可自行传 false。
  final bool scrollable;
  final double maxHeightFactor;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomInset = math.max(
      MediaQuery.viewInsetsOf(context).bottom,
      MediaQuery.paddingOf(context).bottom,
    );
    final availableHeight = MediaQuery.sizeOf(context).height - bottomInset;
    final maxHeight = math.max(240.0, availableHeight * maxHeightFactor);
    final titleWidget = title == null ? null : Text(title!);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (titleWidget != null || subtitle != null || trailing != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (titleWidget != null)
                            Semantics(
                              header: true,
                              child: DefaultTextStyle(
                                style:
                                    theme.textTheme.titleLarge ??
                                    theme.textTheme.bodyLarge!,
                                child: titleWidget,
                              ),
                            ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              subtitle!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 12),
                      trailing!,
                    ],
                  ],
                ),
              ),
            Flexible(
              child: scrollable
                  ? SingleChildScrollView(padding: contentPadding, child: child)
                  : child,
            ),
            if (footer != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: footer,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
