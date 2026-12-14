import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';

/// 可撤销操作统一保留的操作时间。
const ledgerUndoDuration = Duration(seconds: 6);

/// 显示一条会自动收起的撤销通知。倒计时条与实际的 SnackBar 展示时间一致，
/// 用户既能看清还剩多久，也不会被需要永久停留的通知挡住后续操作。
void showLedgerUndoSnackBar(
  BuildContext context, {
  required String message,
  required VoidCallback onUndo,
  Duration duration = ledgerUndoDuration,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final colors = Theme.of(context).colorScheme;
  final shapes = context.ledgerShapes;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: duration,
        // 带 action 时 Flutter 默认会把 SnackBar 设为持久通知；撤销有明确
        // 倒计时，必须显式关闭持久模式，超时后自动让出页面操作区。
        persist: false,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 1, end: 0),
              duration: duration,
              curve: Curves.linear,
              builder: (context, value, _) => LinearProgressIndicator(
                key: const ValueKey('ledger-undo-progress'),
                value: value,
                minHeight: 2,
                borderRadius: shapes.snackbarRadius,
                color: colors.inversePrimary,
                backgroundColor: colors.onInverseSurface.withValues(
                  alpha: 0.18,
                ),
              ),
            ),
          ],
        ),
        action: SnackBarAction(label: '撤销', onPressed: onUndo),
      ),
    );
}
