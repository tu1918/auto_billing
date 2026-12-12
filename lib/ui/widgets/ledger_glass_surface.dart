import 'dart:developer' as developer;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_scope.dart';
import '../theme/theme_edit_session.dart';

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
    this.imageKind,
    this.sheen = false,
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

  /// 编辑态用于匹配实时裁切预览的组件类别。
  final ThemeComponentKind? imageKind;

  /// 液态玻璃高光：沿表面顶部画一条弱高光渐变，给托盘这类
  /// 常驻表面体积感。颜色走 surfaceBright，明暗主题都成立。
  final bool sheen;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final kind = imageKind;
    final session = kind == null ? null : ThemeEditScope.maybeOf(context);
    if (session == null) {
      return _buildSurface(context, null);
    }
    return ValueListenableBuilder<ThemeComponentPreview?>(
      valueListenable: session.rawComponentPreview,
      builder: (context, preview, _) {
        final active = preview != null && preview.kind == kind ? preview : null;
        return _buildSurface(context, active);
      },
    );
  }

  Widget _buildSurface(BuildContext context, ThemeComponentPreview? preview) {
    final effects = context.ledgerEffects;
    // Flutter 读不到系统「减弱透明度」开关，用「增强对比度」作代理信号：
    // 高对比度时玻璃退化为不透明纯色，保证内容可读。
    final reduceEffects = MediaQuery.highContrastOf(context);
    final effectiveOpacity = reduceEffects
        ? 1.0
        : opacity ??
              (navigation
                  ? effects.navigationSurfaceOpacity
                  : effects.surfaceOpacity);
    final effectiveBlur = reduceEffects
        ? 0.0
        : blurSigma ??
              (navigation ? effects.navigationBlurSigma : effects.blurSigma);
    final borderRadius = BorderRadius.circular(radius);
    final paddedChild = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    final layeredChild = preview == null
        ? paddedChild
        : Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: effectiveOpacity.clamp(0, 1),
                    child: ClipRRect(
                      borderRadius: borderRadius,
                      child: CustomPaint(
                        key: ValueKey(
                          'ledger-component-preview-${preview.kind.name}',
                        ),
                        painter: _ComponentCropPainter(
                          image: preview.image,
                          source: preview.source,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              paddedChild,
            ],
          );
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: effects.surfaceWith(color, effectiveOpacity),
        image: preview != null || image == null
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
      child: sheen
          ? DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Theme.of(context).colorScheme.surfaceBright
                        .withValues(alpha: 0.14),
                    Theme.of(context).colorScheme.surfaceBright
                        .withValues(alpha: 0),
                  ],
                  stops: const [0, 0.5],
                ),
              ),
              child: layeredChild,
            )
          : layeredChild,
    );
    if (effectiveBlur <= 0) return content;
    final blurFilter = ui.ImageFilter.blur(
      sigmaX: effectiveBlur,
      sigmaY: effectiveBlur,
    );
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter.grouped(
        filter: blurFilter,
        // Android 顶部拉伸会把滚动内容放进 shader 离屏层；默认 srcOver
        // 在该层里会丢掉整块背景模糊与半透明底色。
        blendMode: BlendMode.src,
        child: content,
      ),
    );
  }
}

final class _ComponentCropPainter extends CustomPainter {
  static const _probeEnabled = bool.fromEnvironment('CROP_PROBE');

  const _ComponentCropPainter({required this.image, required this.source});

  final ui.Image image;
  final Rect source;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || source.isEmpty) return;
    if (_probeEnabled) {
      final message =
          '[crop-probe] ${DateTime.now().microsecondsSinceEpoch} painter '
          'size=$size source=$source image=${image.width}x${image.height}';
      developer.log(message, name: 'crop-probe');
      // ignore: avoid_print
      print(message);
    }
    final fitted = applyBoxFit(BoxFit.cover, source.size, size);
    final sourceRect = Alignment.center.inscribe(fitted.source, source);
    final dest = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      image,
      sourceRect,
      dest,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _ComponentCropPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.source != source;
}
