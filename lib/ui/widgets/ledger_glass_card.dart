import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import 'ledger_glass_surface.dart';

/// 页面卡片的统一入口。默认效果关闭时仍然渲染原生 [Card]，
/// 主题打开透明度 / 阴影 / 毛玻璃后才换成可模糊的表面。
final class LedgerGlassCard extends StatelessWidget {
  const LedgerGlassCard({
    super.key,
    this.child,
    this.color,
    this.margin,
    this.clipBehavior,
  });

  final Widget? child;
  final Color? color;
  final EdgeInsetsGeometry? margin;
  final Clip? clipBehavior;

  @override
  Widget build(BuildContext context) {
    final effects = context.ledgerEffects;
    final spacing = context.ledgerSpacing;
    final Widget card;
    if (!effects.hasBlur && !effects.hasShadow && effects.surfaceOpacity >= 1) {
      card = Card(
        color: color,
        margin: margin,
        clipBehavior: clipBehavior,
        child: child,
      );
    } else {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final shapes = context.ledgerShapes;
      final resolved =
          color ??
          (theme.brightness == Brightness.dark
              ? colors.surfaceContainerLow
              : colors.surfaceContainerLowest);
      card = Padding(
        padding: margin ?? theme.cardTheme.margin ?? EdgeInsets.zero,
        child: LedgerGlassSurface(
          color: resolved,
          radius: shapes.card,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: clipBehavior ?? Clip.antiAlias,
            borderRadius: shapes.cardRadius,
            child: child,
          ),
        ),
      );
    }
    if (spacing.cardMaxWidth <= 0) return card;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: spacing.cardMaxWidth),
        child: card,
      ),
    );
  }
}
