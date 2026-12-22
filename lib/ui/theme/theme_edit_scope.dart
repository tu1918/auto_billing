import 'package:flutter/widgets.dart';

import 'theme_edit_session.dart';

/// 编辑会话的入口；不在编辑态时取到 null。
///
/// 组件树里始终保留这一层，只换 notifier：会话开始 / 结束时不会重建它上层的
/// 作用域，避免 Navigator 被重新挂载。
final class ThemeEditScope extends InheritedNotifier<ThemeEditSession> {
  const ThemeEditScope({
    super.key,
    required ThemeEditSession? super.notifier,
    required super.child,
  });

  static ThemeEditSession? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeEditScope>()?.notifier;

  /// 不建立依赖的读取，供手势 / 返回回调使用。
  static ThemeEditSession? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ThemeEditScope>()?.notifier;
}
