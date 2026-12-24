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

  /// 进度条右侧的说明文字（如「¥ x / ¥ y」）；空 = 不显示文字。
  final String? label;

  /// 进度色；空 = 主题主色。
  final Color? color;
}

/// 分段进度（支出预算）：沿用预算节奏条的分段与垫付占用着色。
final class BudgetCardProgress extends LedgerCardProgress {
  const BudgetCardProgress(this.envelope, {this.label});

  final BudgetEnvelope envelope;

  /// 进度条右侧的说明文字（如「¥ x / ¥ y」）；空 = 不显示文字。
  final String? label;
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
/// 进度条在左、说明文字在右，父子计划统一用这一种排法。
final class BottomBarProgressLayout implements LedgerCardProgressLayout {
  const BottomBarProgressLayout();

  @override
  Widget present(
    BuildContext context,
    LedgerCardProgress progress,
    Widget content,
  ) {
    final spacing = context.ledgerSpacing;
    final label = switch (progress) {
      BudgetCardProgress(:final label) => label,
      RatioCardProgress(:final label) => label,
    };
    final bar = switch (progress) {
      BudgetCardProgress(:final envelope) => BudgetPaceBar(
        envelope: envelope,
        height: _barHeight,
      ),
      RatioCardProgress(:final ratio, :final color) => LedgerRatioBar(
        ratio: ratio,
        color: color,
      ),
    };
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
          child: LedgerProgressRow(label: label, child: bar),
        ),
      ],
    );
  }
}

/// 所有卡片进度条同高。
const double _barHeight = 4;

/// 进度行：进度条在左、说明文字在右，收支、攒钱、预算各行一致。
/// [onLabelTap] 不为空时说明文字可点（如跳到对应流水）。
class LedgerProgressRow extends StatelessWidget {
  const LedgerProgressRow({
    super.key,
    required this.child,
    this.label,
    this.onLabelTap,
  });

  /// 进度条本体（[LedgerRatioBar] 或 [BudgetPaceBar]）。
  final Widget child;

  /// 进度条右侧的说明文字；空 = 不显示文字。
  final String? label;

  /// 说明文字的点击回调；空 = 纯展示。
  final VoidCallback? onLabelTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = this.label;
    final onLabelTap = this.onLabelTap;
    return Row(
      children: [
        Expanded(child: child),
        if (label != null) ...[
          const SizedBox(width: 8),
          if (onLabelTap == null)
            _text(context, label, theme.colorScheme.onSurfaceVariant)
          else
            InkWell(
              onTap: onLabelTap,
              borderRadius: context.ledgerShapes.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: _text(context, label, theme.colorScheme.primary),
              ),
            ),
        ],
      ],
    );
  }

  Widget _text(BuildContext context, String text, Color color) => Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: context.ledgerType(9),
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// 单条比例进度条本体（不含说明文字）；[ratio] 到 1 为满格，超出按满格画。
class LedgerRatioBar extends StatelessWidget {
  const LedgerRatioBar({super.key, required this.ratio, this.color});

  final double ratio;

  /// 进度色；空 = 主题主色。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: context.ledgerShapes.circular(2),
      child: LinearProgressIndicator(
        value: ratio.clamp(0.0, 1.0),
        minHeight: _barHeight,
        backgroundColor: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        color: color ?? theme.colorScheme.primary,
      ),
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
