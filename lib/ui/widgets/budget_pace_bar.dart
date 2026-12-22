// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/budget.dart';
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

  /// 垫付占用的灰色段：画在进度条末端，不挤占已用 / 剩余的着色区间。
  Color _occupiedColor(ThemeData theme) =>
      theme.colorScheme.onSurface.withValues(alpha: 0.22);

  Widget _segments(
    BuildContext context,
    List<(int, Color)> segments,
    Color fallback,
  ) {
    final shapes = context.ledgerShapes;
    if (segments.isEmpty) {
      return ClipRRect(
        borderRadius: shapes.chipRadius,
        child: ColoredBox(
          color: fallback,
          child: SizedBox(height: height, width: double.infinity),
        ),
      );
    }
    return ClipRRect(
      borderRadius: shapes.chipRadius,
      child: SizedBox(
        height: height,
        child: Row(
          // 分段要撑满条高：ColoredBox 没有子节点，不拉伸就是 0 高，整条进度会看不见。
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (cents, color) in segments)
              Expanded(
                flex: cents,
                child: ColoredBox(color: color),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final occupied = envelope.advanceOccupiedCents;
    final background = theme.colorScheme.surfaceContainerHighest;
    final occupiedColor = _occupiedColor(theme);
    if (!envelope.hasPace) {
      final spendable = envelope.spendableCents;
      final over = envelope.spendableAvailableCents < 0;
      final actual = envelope.actualCents;
      final used = actual.clamp(0, spendable < 0 ? 0 : spendable);
      final left = spendable > used ? spendable - used : 0;
      final overflow = actual > spendable ? actual - spendable : 0;
      final segments = <(int, Color)>[
        if (used > 0)
          (used, over ? theme.colorScheme.error : theme.colorScheme.primary),
        if (overflow > 0) (overflow, theme.colorScheme.error),
        if (left > 0) (left, background),
        if (occupied > 0) (occupied, occupiedColor),
      ];
      return KeyedSubtree(
        key: occupied > 0
            ? ValueKey('budget-advance-occupied:${envelope.planId}')
            : null,
        child: _segments(context, segments, background),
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
      if (overflow > 0) (overflow, theme.colorScheme.error),
      if (occupied > 0) (occupied, occupiedColor),
    ];
    if (segments.isEmpty) {
      // 一分未花且节奏额度恰好为 0：退回底色。
      return _segments(context, const [], colors.leftFixed);
    }
    return KeyedSubtree(
      key: occupied > 0
          ? ValueKey('budget-advance-occupied:${envelope.planId}')
          : null,
      child: _segments(context, segments, colors.leftFixed),
    );
  }
}

/// 把「本期还剩多少」和「今天还剩多少」分开呈现。两条进度都表示
/// 可用额度占各自预算的比例，而不是把今日额度混进本期指标里。
final class BudgetAvailabilityBars extends StatelessWidget {
  const BudgetAvailabilityBars({super.key, required this.envelope});

  final BudgetEnvelope envelope;

  @override
  Widget build(BuildContext context) {
    final daily = envelope.dailyAvailableCents;
    final periodAvailable = envelope.spendableAvailableCents;
    final periodBudget = envelope.spendableCents;
    final dailyBudget = envelope.todayBudgetCents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (envelope.advanceOccupiedCents > 0) ...[
          Text(
            '原预算 ¥ ${Money(envelope.effectiveAllocatedCents)} '
            '− 垫付 ¥ ${Money(envelope.advanceOccupiedCents)} '
            '= 实际预算 ¥ ${Money(envelope.actualBudgetCents)}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
        ],
        _AvailabilityProgress(
          key: ValueKey('budget-period-availability:${envelope.planId}'),
          periodLabel: _availabilityPeriodLabel(envelope),
          budgetCents: periodBudget,
          availableCents: periodAvailable,
        ),
        if (daily != null && dailyBudget != null) ...[
          const SizedBox(height: 12),
          _AvailabilityProgress(
            key: ValueKey('budget-daily-availability:${envelope.planId}'),
            periodLabel: '今日',
            budgetCents: dailyBudget,
            availableCents: daily,
          ),
        ],
      ],
    );
  }
}

String _availabilityPeriodLabel(BudgetEnvelope envelope) {
  if (envelope.periodInterval != 1) return '本期';
  return switch (envelope.period) {
    BudgetPeriodUnit.day => '今日',
    BudgetPeriodUnit.week => '本周',
    BudgetPeriodUnit.month => '本月',
    BudgetPeriodUnit.quarter => '本季',
    BudgetPeriodUnit.year => '今年',
  };
}

class _AvailabilityProgress extends StatelessWidget {
  const _AvailabilityProgress({
    super.key,
    required this.periodLabel,
    required this.budgetCents,
    required this.availableCents,
  });

  final String periodLabel;
  final int budgetCents;
  final int availableCents;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = availableCents < 0 ? 0 : availableCents;
    final progress = budgetCents <= 0
        ? 0.0
        : (available / budgetCents).clamp(0.0, 1.0);
    final exhausted = availableCents <= 0;
    final amountStyle = theme.textTheme.labelMedium?.copyWith(
      color: exhausted ? theme.colorScheme.error : theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final budgetStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('$periodLabel预算', style: budgetStyle)),
            Text('¥ ${Money(budgetCents)}', style: budgetStyle),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Text('$periodLabel可用', style: amountStyle),
            const Spacer(),
            Text('¥ ${Money(availableCents)}', style: amountStyle),
          ],
        ),
        const SizedBox(height: 7),
        ClipRRect(
          borderRadius: context.ledgerShapes.circular(3),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            color: exhausted
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ),
      ],
    );
  }
}
