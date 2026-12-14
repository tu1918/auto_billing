// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../domain/model/budget_view.dart';
import '../theme/ledger_theme.dart';

/// 预算进度条。未启用节奏时是原来的单色条；启用节奏后按
/// 固定已用 / 固定剩余 / 占用缓冲 / 缓冲剩余 四段着色，
/// 超支时再追加一段 error 色的溢出段。颜色取自主题
/// `budgetBar` 配置（LedgerBudgetBarColors），不在代码里写死。
final class BudgetPaceBar extends StatelessWidget {
  const BudgetPaceBar({super.key, required this.envelope, this.height = 6});

  final BudgetEnvelope envelope;
  final double height;

  @override
  Widget build(BuildContext context) {
    final shapes = context.ledgerShapes;
    if (!envelope.hasPace) {
      final over = envelope.availableCents < 0;
      return ClipRRect(
        borderRadius: shapes.chipRadius,
        child: LinearProgressIndicator(
          minHeight: height,
          value: envelope.progress.clamp(0, 1).toDouble(),
          color: over
              ? Theme.of(context).colorScheme.error
              : Theme.of(context).colorScheme.primary,
          backgroundColor: Theme.of(
            context,
          ).colorScheme.surfaceContainerHighest,
        ),
      );
    }

    final colors = context.ledgerBudgetBarColors;
    final spendable = envelope.spendableCents;
    final fixed = envelope.fixedBudgetCents < spendable
        ? envelope.fixedBudgetCents
        : spendable;
    final buffer = spendable - fixed;
    final actual = envelope.actualCents;

    final spentFixed = actual < fixed ? actual : fixed;
    final leftFixed = fixed - spentFixed;
    final bufferUsed = actual - fixed;
    final spentBuffer = bufferUsed < 0
        ? 0
        : (bufferUsed > buffer ? buffer : bufferUsed);
    final leftBuffer = buffer - spentBuffer;
    final overflow = actual > spendable ? actual - spendable : 0;

    final segments = <(int, Color)>[
      if (spentFixed > 0) (spentFixed, colors.spentFixed),
      if (leftFixed > 0) (leftFixed, colors.leftFixed),
      if (spentBuffer > 0) (spentBuffer, colors.spentBuffer),
      if (leftBuffer > 0) (leftBuffer, colors.leftBuffer),
      if (overflow > 0) (overflow, Theme.of(context).colorScheme.error),
    ];
    if (segments.isEmpty) {
      // 一分未花且节奏额度恰好为 0：退回底色。
      return ClipRRect(
        borderRadius: shapes.chipRadius,
        child: ColoredBox(
          color: colors.leftFixed,
          child: SizedBox(height: height, width: double.infinity),
        ),
      );
    }
    return ClipRRect(
      borderRadius: shapes.chipRadius,
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (final (cents, color) in segments)
              Expanded(flex: cents, child: ColoredBox(color: color)),
          ],
        ),
      ),
    );
  }
}
