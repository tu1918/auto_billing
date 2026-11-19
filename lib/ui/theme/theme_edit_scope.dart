import 'package:flutter/widgets.dart';

import 'theme_edit_session.dart';

/// 编辑会话的入口；不在编辑态时取到 null。
final class ThemeEditScope extends InheritedNotifier<ThemeEditSession> {
  const ThemeEditScope({
    super.key,
    required ThemeEditSession super.notifier,
    required super.child,
  });

  static ThemeEditSession? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeEditScope>()?.notifier;
}
