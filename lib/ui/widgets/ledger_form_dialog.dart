import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction;
import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';

/// 统一表单对话框骨架：标题 + 表单内容 + 取消/确认按钮行。
///
/// 取消固定 pop `null`；确认只回调 [onConfirm]，由调用方决定
/// pop 携带的返回值（与既有各弹层的提交语义一致）。
final class LedgerFormDialog extends StatelessWidget {
  const LedgerFormDialog({
    super.key,
    required this.title,
    required this.confirmLabel,
    this.child,
    this.confirmKey,
    this.onConfirm,
    this.cancelLabel = '取消',
    this.showCancel = true,
    this.destructive = false,
    this.contentWidth,
  });

  final Widget title;

  /// 确认/取消问句本身已表意时可不传内容。
  final Widget? child;

  final String confirmLabel;
  final Key? confirmKey;

  /// 为空时确认按钮禁用（如必填项未选完）。
  final VoidCallback? onConfirm;
  final String cancelLabel;

  /// 纯信息提示弹窗可关掉取消键，只留确认键。
  final bool showCancel;

  /// 破坏性确认（删除、清空）：确认键用错误色标记。
  final bool destructive;

  /// 桌面/宽屏下限制表单内容的最大宽度。
  final double? contentWidth;

  @override
  Widget build(BuildContext context) {
    if (context.ledgerComponents.usesCupertinoControls) {
      // 内容常是 Material 组件（TextField 等），CupertinoAlertDialog 没有
      // Material 祖先会直接渲染成错误块；透明 Material 补上祖先且不改外观。
      return CupertinoAlertDialog(
        title: title,
        // 内容首字段（有值/聚焦时）的浮动标签会向上占约一行高度，
        // 额外留出顶部间距，避免标签压住弹窗标题。
        content: child == null
            ? null
            : Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: contentWidth == null
                      ? child
                      : SizedBox(width: contentWidth, child: child),
                ),
              ),
        // 与 Material 分支保持「取消在左、确认在右」的视觉与读屏顺序。
        actions: [
          if (showCancel)
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(cancelLabel),
            ),
          CupertinoDialogAction(
            key: confirmKey,
            onPressed: onConfirm,
            isDefaultAction: !destructive,
            isDestructiveAction: destructive,
            child: Text(confirmLabel),
          ),
        ],
      );
    }
    return AlertDialog(
      title: title,
      content: contentWidth == null
          ? child
          : SizedBox(width: contentWidth, child: child),
      actions: [
        if (showCancel)
          TextButton(
            key: const ValueKey('ledger-dialog-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(cancelLabel),
          ),
        FilledButton(
          key: confirmKey,
          onPressed: onConfirm,
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}
