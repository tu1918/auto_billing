import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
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
    final cardStyle = context.ledgerComponentStyle(ThemeComponentKind.card);
    final hasOverride = cardStyle != null && !cardStyle.isEmpty;
    final wantsGlass =
        hasOverride && (cardStyle.opacity != null || cardStyle.blur != null);
    final Widget card;
    if (!wantsGlass &&
        !effects.hasBlur &&
        !effects.hasShadow &&
        effects.surfaceOpacity >= 1) {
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
          (cardStyle?.background != null
              ? Color(cardStyle!.background!)
              : theme.brightness == Brightness.dark
              ? colors.surfaceContainerLow
              : colors.surfaceContainerLowest);
      final radius = cardStyle?.radius == null
          ? shapes.card
          : cardStyle!.radius! * shapes.scale;
      final side = cardStyle?.border == null && cardStyle?.borderWidth == null
          ? null
          : Border.all(
              color: cardStyle?.border == null
                  ? colors.outlineVariant
                  : Color(cardStyle!.border!),
              width: cardStyle?.borderWidth ?? 1,
            );
      card = Padding(
        padding: margin ?? theme.cardTheme.margin ?? EdgeInsets.zero,
        child: LedgerGlassSurface(
          color: resolved,
          radius: radius,
          opacity: cardStyle?.opacity,
          blurSigma: cardStyle?.blur,
          border: side,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: clipBehavior ?? Clip.antiAlias,
            borderRadius: BorderRadius.circular(radius),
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
