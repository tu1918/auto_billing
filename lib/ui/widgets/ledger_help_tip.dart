import 'package:flutter/material.dart';

/// 字段 / 标题旁的问号说明：语义已清晰时，补充解释收进 tooltip，
/// 不再占用版面（点按显示，移动端友好）。
final class LedgerHelpTip extends StatelessWidget {
  const LedgerHelpTip({super.key, required this.message, this.iconSize = 18});

  final String message;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      key: key,
      message: message,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 6),
      margin: const EdgeInsets.symmetric(horizontal: 40),
      child: SizedBox(
        width: 32,
        height: 32,
        child: Icon(
          Icons.help_outline,
          size: iconSize,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
