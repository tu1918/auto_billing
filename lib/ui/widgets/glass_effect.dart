import 'package:flutter/material.dart';

import '../../ports/ui_prefs.dart';

/// 底部托盘的玻璃档位通知：app 根部提供，托盘读取后选择对应材质。
/// 未提供时（单测 / 部分页面）按关闭处理。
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

/// 底部托盘的三档玻璃参数；各档读取自己的强度与透明度。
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
