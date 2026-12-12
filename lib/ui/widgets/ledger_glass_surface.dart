import 'dart:developer' as developer;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/ui_prefs.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_scope.dart';
import '../theme/theme_edit_session.dart';
import 'glass_effect.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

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
    // 玻璃档位三选一，默认关闭；高对比度时一律维持关闭表现。
    final glassMode = reduceEffects
        ? GlassEffectMode.off
        : GlassEffectScope.maybeOf(context);
    final baseOpacity = reduceEffects
        ? 1.0
        : opacity ??
              (navigation
                  ? effects.navigationSurfaceOpacity
                  : effects.surfaceOpacity);
    var effectiveOpacity = baseOpacity;
    var effectiveBlur = reduceEffects
        ? 0.0
        : blurSigma ??
              (navigation ? effects.navigationBlurSigma : effects.blurSigma);
    if (glassMode != GlassEffectMode.off) {
      // 玻璃档位下底色要比主题默认更透，否则看不到玻璃效果；
      // 模糊 / 液态共用同一条透明度链路，切换档位不会改变控件几何，
      // 默认参数下也不会突然变得一厚一薄。
      final tuning = GlassTuningScope.maybeOf(context);
      effectiveOpacity = tuning.surfaceOpacity(glassMode);
      // 参数滑杆是档位的权威输入：模糊 / 液态都由它控制，
      // 不再叠加主题默认模糊，避免滑杆看起来无效。
      effectiveBlur = switch (glassMode) {
        GlassEffectMode.frosted => ui.lerpDouble(4, 28, tuning.blurStrength)!,
        GlassEffectMode.liquid => ui.lerpDouble(2, 7, tuning.liquidStrength)!,
        GlassEffectMode.off => effectiveBlur,
      };
    } else if (!reduceEffects) {
      // 关闭档不加模糊或折射，但允许在主题已有透明度上继续调低；
      // 默认值为 0，现有主题的外观保持不变。
      final tuning = GlassTuningScope.maybeOf(context);
      effectiveOpacity *= tuning.surfaceOpacity(GlassEffectMode.off);
    }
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
    if (glassMode == GlassEffectMode.liquid) {
      // 液态档由包完整绘制底色、折射、边缘光和阴影；内容层不能再铺
      // 不透明底色，否则会把玻璃材质整个盖住。
      final glassForeground = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(borderRadius: borderRadius, border: border),
        child: layeredChild,
      );
      return GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.premium,
        clipBehavior: Clip.antiAlias,
        shape: LiquidRoundedRectangle(borderRadius: radius),
        settings: _packageSettings(
          context,
          color: color,
          opacity: effectiveOpacity,
        ),
        child: glassForeground,
      );
    }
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

  LiquidGlassSettings _packageSettings(
    BuildContext context, {
    required Color color,
    required double opacity,
  }) {
    final tuning = GlassTuningScope.maybeOf(context);
    final strength = tuning.liquidStrength;
    final base = LiquidGlassSettings.ios27(context);
    return base.copyWith(
      glassColor: color.withValues(alpha: opacity.clamp(0.08, 0.72)),
      thickness: ui.lerpDouble(base.thickness, 42, strength),
      blur: ui.lerpDouble(base.blur, 2.4, strength),
      frost: ui.lerpDouble(4, 12, strength),
      refractiveIndex: ui.lerpDouble(1.14, 1.36, strength),
      chromaticAberration: ui.lerpDouble(0.02, 0.14, strength),
      lightIntensity: ui.lerpDouble(0.18, 0.75, strength),
      rimLight: ui.lerpDouble(0.75, 1.2, strength),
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
