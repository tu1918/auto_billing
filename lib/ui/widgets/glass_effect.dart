import 'package:flutter/material.dart';

import '../../ports/ui_prefs.dart';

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
