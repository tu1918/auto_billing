import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';

import 'glass_effect.dart';

/// 局部液态透镜：把已经画在背后的内容（通常是玻璃托盘 + 图标）
/// 重新折射一次。用于 Kyant0 底栏示例里“选中页签被透镜包裹”的效果。
final class LiquidLens extends StatelessWidget {
  const LiquidLens({
    super.key,
    required this.child,
    this.enabled = true,
    this.radius = 18,
    this.height = 72,
    this.amount = 22,
    this.depth = 1,
    this.chroma = 1.2,
    this.edgeGlow = 0.10,
  });

  /// 通常放一个透明占位；它背后的内容会被采样并折射。
  final Widget child;
  final bool enabled;

  /// 以下长度均为逻辑像素。
  final double radius;
  final double height;
  final double amount;
  final double depth;
  final double chroma;
  final double edgeGlow;

  @override
  Widget build(BuildContext context) {
    if (!enabled || MediaQuery.highContrastOf(context)) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: LiquidGlass.ready,
      builder: (context, _, child) {
        final lensChild = child ?? const SizedBox.shrink();
        if (!LiquidGlass.ready.value) {
          // 外层组件加载 shader 后会广播；这里再兜底一次，单独使用也能加载。
          unawaited(LiquidGlass.ensureLoaded());
          return lensChild;
        }
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final filter = LiquidGlass.filter(
          radiusPx: radius * dpr,
          heightPx: height * dpr,
          amountPx: amount * dpr,
          depth: depth,
          chroma: chroma,
          edgeGlow: edgeGlow,
        );
        if (filter == null) return lensChild;
        return ClipRRect(
          borderRadius: context.ledgerShapes.exact(radius),
          child: BackdropFilter.grouped(
            filter: filter,
            blendMode: BlendMode.src,
            child: lensChild,
          ),
        );
      },
    );
  }
}
