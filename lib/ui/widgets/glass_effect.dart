import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../ports/ui_prefs.dart';

/// A/B 开关：可用 --dart-define=PACKAGE_GLASS=false 回到仓库内 shader。
const packageLiquidGlass = bool.fromEnvironment(
  'PACKAGE_GLASS',
  defaultValue: true,
);

/// 玻璃效果档位的全局通知：app 根部提供，表面读取后自绘对应档位。
/// 未提供时（单测 / 部分页面）按关闭处理，不影响原有表现。
final class GlassEffectScope
    extends InheritedNotifier<ValueNotifier<GlassEffectMode>> {
  const GlassEffectScope({
    super.key,
    required ValueNotifier<GlassEffectMode> notifier,
    required super.child,
  }) : super(notifier: notifier);

  static GlassEffectMode maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlassEffectScope>();
    return scope?.notifier?.value ?? GlassEffectMode.off;
  }

  static ValueNotifier<GlassEffectMode>? notifierOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlassEffectScope>();
    return scope?.notifier;
  }
}

/// 三档玻璃参数的全局通知；各档读取自己的强度与透明度。
final class GlassTuningScope
    extends InheritedNotifier<ValueNotifier<GlassTuning>> {
  const GlassTuningScope({
    super.key,
    required ValueNotifier<GlassTuning> notifier,
    required super.child,
  }) : super(notifier: notifier);

  static GlassTuning maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlassTuningScope>();
    return scope?.notifier?.value ?? GlassTuning.defaults;
  }

  static ValueNotifier<GlassTuning>? notifierOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlassTuningScope>();
    return scope?.notifier;
  }
}

/// 当前是否需要把原本的实心表面换成可绘制玻璃表面。
///
/// 关闭档默认不介入主题；只有用户调高关闭档透明度，或选择模糊 /
/// 液态档时才启用。高对比度下继续让原生实心表面兜底。
bool ledgerGlassSurfaceRequested(BuildContext context) {
  if (MediaQuery.highContrastOf(context)) return false;
  return GlassEffectScope.maybeOf(context) != GlassEffectMode.off ||
      GlassTuningScope.maybeOf(context).offTransparency > 0;
}

/// 液态玻璃 shader 滤镜：编译一次程序，每个表面实例化独立 shader
///（uniform 不同，共用实例会互相覆盖）。
abstract final class LiquidGlass {
  static const String _asset = 'shaders/liquid_glass.frag';

  static ui.FragmentProgram? _program;
  static Future<bool>? _loading;

  /// shader 就绪通知：液态玻璃档位的表面监听它，
  /// 后台加载完成后从毛玻璃表现切到折射表现。
  static final ValueNotifier<bool> ready = ValueNotifier(false);

  /// 预编译 shader；失败（资源缺失 / 后端不支持）返回 false，
  /// 液态玻璃档位会退回毛玻璃渲染。
  static Future<bool> ensureLoaded() {
    if (_program != null) return SynchronousFuture<bool>(true);
    return _loading ??= _loadProgram();
  }

  static Future<bool> _loadProgram() async {
    try {
      if (!ui.ImageFilter.isShaderFilterSupported) return false;
      _program = await ui.FragmentProgram.fromAsset(_asset);
      ready.value = _program != null;
      return _program != null;
    } catch (_) {
      _program = null;
      ready.value = false;
      return false;
    }
  }

  /// 构建液态玻璃滤镜；shader 未加载或不支持时返回 null。
  ///
  /// 参数均为物理像素，对应 Kyant0/AndroidLiquidGlass 的 lens 效果：
  /// [heightPx] 折射区宽度（refractionHeight）、[amountPx] 边缘最大
  /// 向内位移（refractionAmount）、[depth] 径向纵深混合 0..1、
  /// [chroma] 色散强度。
  static ui.ImageFilter? filter({
    required double radiusPx,
    required double heightPx,
    required double amountPx,
    required double depth,
    required double chroma,
    required double edgeGlow,
  }) {
    final program = _program;
    if (program == null) return null;
    if (heightPx <= 0 || amountPx <= 0) return null;
    // 负半径 / 越界强度会让 SDF 或色散失真；通用入口先收窄到有效域。
    final shader = program.fragmentShader()
      ..setFloat(2, radiusPx.clamp(0, double.infinity))
      ..setFloat(3, heightPx)
      ..setFloat(4, amountPx)
      ..setFloat(5, depth.clamp(0, 1))
      ..setFloat(6, chroma.clamp(0, double.infinity))
      ..setFloat(7, edgeGlow.clamp(0, 1));
    // 0、1 两个 float 属于引擎填充的纹理尺寸，不允许覆盖。
    return ui.ImageFilter.shader(shader, filterQuality: FilterQuality.low);
  }
}
