import 'package:flutter/widgets.dart';

/// 启动时冻结的“是否追踪账户”能力。
///
/// 首页会把能力显式传给主要子视图；需要从任意已打开的页面、弹层或后续
/// 路由读取时，统一从这里拿，避免某个入口忘记透传后重新露出账户字段。
final class AccountTrackingScope extends InheritedWidget {
  const AccountTrackingScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static AccountTrackingScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AccountTrackingScope>();

  static bool enabledOf(BuildContext context, {bool fallback = true}) =>
      maybeOf(context)?.enabled ?? fallback;

  @override
  bool updateShouldNotify(AccountTrackingScope oldWidget) =>
      enabled != oldWidget.enabled;
}
