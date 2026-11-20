import 'package:flutter/widgets.dart';

import '../../domain/theme/theme_tokens.dart';

/// 长按可编辑组件 / 空白处时回调，由宿主创建编辑会话。
/// [kind] 为 null 表示页面背景，[anchor] 是触发长按的组件，用于滚动到可见。
typedef ThemeCustomizeStart =
    void Function(ThemeComponentKind? kind, BuildContext anchor);

/// 长按进入外观编辑的入口；不在可编辑状态时取到 null。
final class ThemeCustomizeScope extends InheritedWidget {
  const ThemeCustomizeScope({
    super.key,
    required this.enabled,
    required this.onStart,
    required super.child,
  });

  final bool enabled;
  final ThemeCustomizeStart onStart;

  static ThemeCustomizeScope? maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<ThemeCustomizeScope>();
    if (scope == null || !scope.enabled) return null;
    return scope;
  }

  @override
  bool updateShouldNotify(ThemeCustomizeScope oldWidget) =>
      enabled != oldWidget.enabled || onStart != oldWidget.onStart;
}
