import 'package:flutter/material.dart';

import '../../ports/ui_prefs.dart';

/// 底部托盘的玻璃档位通知：app 根部提供，托盘读取后选择对应材质。
/// 未提供时（单测 / 部分页面）按常规材质处理。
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
    return scope?.notifier?.value ?? GlassEffectMode.regular;
  }

  static ValueNotifier<GlassEffectMode>? notifierOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlassEffectScope>();
    return scope?.notifier;
  }
}

/// 液态玻璃预设通知；具体光学参数由主题 JSON 提供。
final class LiquidGlassPresetScope
    extends InheritedNotifier<ValueNotifier<LiquidGlassPreset>> {
  const LiquidGlassPresetScope({
    super.key,
    required ValueNotifier<LiquidGlassPreset> notifier,
    required super.child,
  }) : super(notifier: notifier);

  static LiquidGlassPreset maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<LiquidGlassPresetScope>();
    return scope?.notifier?.value ?? LiquidGlassPreset.standard;
  }

  static ValueNotifier<LiquidGlassPreset>? notifierOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<LiquidGlassPresetScope>();
    return scope?.notifier;
  }
}

/// 旧版参数通知仅保留给旧代码 / 测试兼容；设置页不再编辑。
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
