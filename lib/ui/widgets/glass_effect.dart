import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../ports/ui_prefs.dart';

/// 玻璃效果档位的全局通知：app 根部提供，表面读取后自绘对应档位。
/// 未提供时（单测 / 部分页面）按关闭处理，不影响原有表现。
final class GlassEffectScope extends InheritedNotifier<ValueNotifier<GlassEffectMode>> {
  const GlassEffectScope({
    super.key,
    required ValueNotifier<GlassEffectMode> notifier,
    required super.child,
  }) : super(notifier: notifier);

  static GlassEffectMode maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<GlassEffectScope>();
    return scope?.notifier?.value ?? GlassEffectMode.off;
  }

  static ValueNotifier<GlassEffectMode>? notifierOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<GlassEffectScope>();
    return scope?.notifier;
  }
}

/// 液态玻璃 shader 滤镜：编译一次程序，每个表面实例化独立 shader
///（uniform 不同，共用实例会互相覆盖）。
abstract final class LiquidGlass {
  /// 玻璃档位打开时的默认毛玻璃模糊强度（逻辑像素）。
  static const double defaultBlurSigma = 20;

  /// 玻璃档位下表面底色的最大不透明度，按档位分级：
  /// 液态玻璃要透出折射就得很透，毛玻璃次之，色块只要求看得出是半透明。
  /// 高于档位上限的主题值会被压下来，保证玻璃效果可见。
  static double maxSurfaceOpacity(GlassEffectMode mode) => switch (mode) {
    GlassEffectMode.liquid => 0.35,
    GlassEffectMode.frosted => 0.5,
    _ => 0.7,
  };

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
  /// [radiusPx]/[refractPx]/[zonePx] 均为物理像素。
  static ui.ImageFilter? filter({
    required double radiusPx,
    required double refractPx,
    required double chroma,
    required double zonePx,
    required double edgeGlow,
  }) {
    final program = _program;
    if (program == null) return null;
    final shader = program.fragmentShader()
      ..setFloat(2, radiusPx)
      ..setFloat(3, refractPx)
      ..setFloat(4, chroma)
      ..setFloat(5, zonePx)
      ..setFloat(6, edgeGlow);
    // 0、1 两个 float 属于引擎填充的纹理尺寸，不允许覆盖。
    return ui.ImageFilter.shader(shader, filterQuality: FilterQuality.low);
  }
}
