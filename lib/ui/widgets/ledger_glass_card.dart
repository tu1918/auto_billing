import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_surface.dart';
import 'theme_edit_target.dart';

/// 页面卡片的统一入口。默认效果关闭时仍然渲染原生 [Card]，
/// 主题打开透明度 / 阴影 / 毛玻璃 / 组件图后才换成可模糊的表面。
final class LedgerGlassCard extends EditableComponent {
  const LedgerGlassCard({
    super.key,
    this.child,
    this.color,
    this.margin,
    this.clipBehavior,
    this.pill = false,
    super.kind = ThemeComponentKind.card,
  });

  final Widget? child;
  final Color? color;
  final EdgeInsetsGeometry? margin;
  final Clip? clipBehavior;

  /// 单行设置入口使用药丸几何；分组卡仍使用主题包的卡片圆角。
  final bool pill;

  @override
  Widget buildContent(BuildContext context) {
    final effects = context.ledgerEffects;
    final spacing = context.ledgerSpacing;
    final style = context.ledgerComponentStyle(kind);
    final image = context.ledgerComponentImage(kind);
    final wantsGlass =
        image != null ||
        (style != null && (style.opacity != null || style.blur != null));
    final Widget card;
    if (!wantsGlass &&
        !effects.hasBlur &&
        !effects.hasShadow &&
        effects.surfaceOpacity >= 1) {
      card = Card(
        color: color,
        margin: margin,
        clipBehavior: clipBehavior,
        shape: pill ? const StadiumBorder() : null,
        child: _withForeground(style, child),
      );
    } else {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final shapes = context.ledgerShapes;
      final resolved =
          color ??
          (style?.background != null
              ? Color(style!.background!)
              : theme.brightness == Brightness.dark
              ? colors.surfaceContainerLow
              : colors.surfaceContainerLowest);
      final radius = pill
          ? 999.0
          : style?.radius == null
          ? shapes.card
          : style!.radius! * shapes.scale;
      final side = style?.border == null && style?.borderWidth == null
          ? null
          : Border.all(
              color: style?.border == null
                  ? colors.outlineVariant
                  : Color(style!.border!),
              width: style?.borderWidth ?? 1,
            );
      card = Padding(
        padding: margin ?? theme.cardTheme.margin ?? EdgeInsets.zero,
        child: LedgerGlassSurface(
          color: resolved,
          radius: radius,
          squircle: !pill,
          opacity: style?.opacity,
          blurSigma: style?.blur,
          image: image,
          imageKind: kind,
          border: side,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: clipBehavior ?? Clip.antiAlias,
            shape: pill
                ? null
                : RoundedSuperellipseBorder(borderRadius: shapes.exact(radius)),
            borderRadius: pill ? shapes.exact(radius) : null,
            child: _withForeground(style, child),
          ),
        ),
      );
    }
    final bounded = spacing.cardMaxWidth <= 0
        ? card
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: spacing.cardMaxWidth),
              child: card,
            ),
          );
    return bounded;
  }

  Widget _withForeground(ThemeComponentStyle? style, Widget? child) {
    if (style?.foreground == null || child == null) {
      return child ?? const SizedBox.shrink();
    }
    final color = Color(style!.foreground!);
    return DefaultTextStyle.merge(
      style: TextStyle(color: color),
      child: IconTheme.merge(
        data: IconThemeData(color: color),
        child: child,
      ),
    );
  }
}
