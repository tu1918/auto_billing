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
    required this.child,
    this.confirmKey,
    this.onConfirm,
    this.cancelLabel = '取消',
    this.contentWidth,
  });

  final Widget title;
  final Widget child;

  final String confirmLabel;
  final Key? confirmKey;

  /// 为空时确认按钮禁用（如必填项未选完）。
  final VoidCallback? onConfirm;
  final String cancelLabel;

  /// 桌面/宽屏下限制表单内容的最大宽度。
  final double? contentWidth;

  @override
  Widget build(BuildContext context) {
    if (context.ledgerComponents.usesCupertinoControls) {
      return CupertinoAlertDialog(
        title: title,
        content: contentWidth == null
            ? child
            : SizedBox(width: contentWidth, child: child),
        actions: [
          CupertinoDialogAction(
            onPressed: onConfirm,
            isDefaultAction: true,
            child: Text(confirmLabel),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(cancelLabel),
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
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(cancelLabel),
        ),
        FilledButton(
          key: confirmKey,
          onPressed: onConfirm,
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}
