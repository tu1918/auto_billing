// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../domain/model/budget_view.dart';
import '../theme/ledger_theme.dart';
import 'budget_pace_bar.dart';
import 'ledger_glass_card.dart';

/// 卡片进度：只描述「进度是多少、旁边写什么」。
///
/// 摆在卡片的哪一边、画成什么形状由 [LedgerCardProgressLayout] 决定，
/// 卡片内容与业务数据不关心呈现方式。
sealed class LedgerCardProgress {
  const LedgerCardProgress();
}

/// 单条比例进度（攒钱计划、收入目标）。[ratio] 到 1 为满格，超出按满格画。
final class RatioCardProgress extends LedgerCardProgress {
  const RatioCardProgress({required this.ratio, this.label, this.color});

  final double ratio;

  /// 进度条右侧的说明文字（如「已攒 ¥ x / ¥ y」）；空 = 不显示文字。
  final String? label;

  /// 进度色；空 = 主题主色。
  final Color? color;
}

/// 分段进度（支出预算）：沿用预算节奏条的分段与垫付占用着色。
final class BudgetCardProgress extends LedgerCardProgress {
  const BudgetCardProgress(this.envelope);

  final BudgetEnvelope envelope;
}

/// 卡片进度的呈现方式。
///
/// 以后页面主题要换一种显示方式（顶部细条、侧边竖条、环形……），
/// 实现这个接口再通过 [LedgerCardProgressLayoutScope] 注入即可，
/// 卡片骨架和业务数据都不用改。
abstract interface class LedgerCardProgressLayout {
  const LedgerCardProgressLayout();

  /// 把 [progress] 合进卡片内容 [content]，返回卡片里真正渲染的子树。
  Widget present(
    BuildContext context,
    LedgerCardProgress progress,
    Widget content,
  );
}

/// 目前唯一的实现：卡片内容下方、贴卡片底部的一条横向进度条。
final class BottomBarProgressLayout implements LedgerCardProgressLayout {
  const BottomBarProgressLayout();

  @override
  Widget present(
    BuildContext context,
    LedgerCardProgress progress,
    Widget content,
  ) {
    final spacing = context.ledgerSpacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        content,
        Padding(
          padding: EdgeInsets.fromLTRB(
            spacing.cardPadding,
            0,
            spacing.cardPadding,
            spacing.itemGap,
          ),
          child: switch (progress) {
            BudgetCardProgress(:final envelope) => BudgetPaceBar(
              envelope: envelope,
            ),
            RatioCardProgress(:final ratio, :final label, :final color) =>
              _RatioProgressBar(ratio: ratio, label: label, color: color),
          },
        ),
      ],
    );
  }
}

class _RatioProgressBar extends StatelessWidget {
  const _RatioProgressBar({required this.ratio, this.label, this.color});

  final double ratio;
  final String? label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = this.label;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: context.ledgerShapes.circular(2),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              minHeight: 4,
              backgroundColor: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.55),
              color: color ?? theme.colorScheme.primary,
            ),
          ),
        ),
        if (label != null) ...[
          const SizedBox(width: 8),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: context.ledgerType(9),
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

/// 页面主题注入进度呈现方式的入口；不注入时一律用 [BottomBarProgressLayout]。
final class LedgerCardProgressLayoutScope extends InheritedWidget {
  const LedgerCardProgressLayoutScope({
    super.key,
    required this.layout,
    required super.child,
  });

  final LedgerCardProgressLayout layout;

  static LedgerCardProgressLayoutScope? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LedgerCardProgressLayoutScope>();

  @override
  bool updateShouldNotify(LedgerCardProgressLayoutScope oldWidget) =>
      layout != oldWidget.layout;
}

/// 当前上下文的进度呈现方式：页面主题注入了就用它的，否则用底部进度条。
LedgerCardProgressLayout ledgerCardProgressLayoutOf(BuildContext context) =>
    LedgerCardProgressLayoutScope.maybeOf(context)?.layout ??
    const BottomBarProgressLayout();

/// 带进度条的卡片：与普通卡片同一张外壳，只是底部带一条进度显示。
final class LedgerProgressCard extends StatelessWidget {
  const LedgerProgressCard({super.key, required this.child, this.progress});

  /// 卡片内容（进度之外的正文）。
  final Widget child;

  /// 进度数据；空时等同于普通卡片。
  final LedgerCardProgress? progress;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    final body = progress == null
        ? child
        : ledgerCardProgressLayoutOf(context).present(context, progress, child);
    return LedgerGlassCard(child: body);
  }
}
