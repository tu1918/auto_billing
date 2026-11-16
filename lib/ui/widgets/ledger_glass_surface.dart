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
    required this.child,
  });

  final Color color;

  /// 已经乘过主题缩放系数的有效半径。
  final double radius;
  final EdgeInsetsGeometry? padding;
  final BoxBorder? border;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final effects = context.ledgerEffects;
    final borderRadius = BorderRadius.circular(radius);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: effects.surface(color),
        borderRadius: borderRadius,
        border: border,
        boxShadow: effects.shadows(Theme.of(context).colorScheme.shadow),
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    if (!effects.hasBlur) return content;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: effects.blurSigma,
          sigmaY: effects.blurSigma,
        ),
        child: content,
      ),
    );
  }
}
