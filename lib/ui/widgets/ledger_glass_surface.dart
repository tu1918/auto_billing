import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';

/// 可跟随主题效果变化的表面：默认就是普通纯色容器；
/// 主题打开透明度 / 阴影 / 毛玻璃后才出现额外效果。
final class LedgerGlassSurface extends StatelessWidget {
  const LedgerGlassSurface({
    super.key,
    required this.color,
    required this.radius,
    this.padding,
    this.border,
    this.navigation = false,
    this.opacity,
    this.blurSigma,
    this.image,
    required this.child,
  });

  final Color color;

  /// 已经乘过主题缩放系数的有效半径。
  final double radius;
  final EdgeInsetsGeometry? padding;
  final BoxBorder? border;

  /// 底部导航栏使用独立的效果 token，其余表面用全局效果。
  final bool navigation;

  /// 组件级覆盖；为空时沿用全局效果。
  final double? opacity;
  final double? blurSigma;
  final ImageProvider? image;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final effects = context.ledgerEffects;
    final effectiveOpacity =
        opacity ??
        (navigation
            ? effects.navigationSurfaceOpacity
            : effects.surfaceOpacity);
    final effectiveBlur =
        blurSigma ??
        (navigation ? effects.navigationBlurSigma : effects.blurSigma);
    final borderRadius = BorderRadius.circular(radius);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: effects.surfaceWith(color, effectiveOpacity),
        image: image == null
            ? null
            : DecorationImage(
                image: image!,
                fit: BoxFit.cover,
                opacity: effectiveOpacity.clamp(0, 1),
              ),
        borderRadius: borderRadius,
        border: border,
        boxShadow: effects.shadows(Theme.of(context).colorScheme.shadow),
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    if (effectiveBlur <= 0) return content;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: effectiveBlur, sigmaY: effectiveBlur),
        child: content,
      ),
    );
  }
}
