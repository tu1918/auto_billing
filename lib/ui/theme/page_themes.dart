import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import 'ledger_theme.dart';

/// 四个主页签的页面级主题缓存：按页取「页面覆盖合并全局」后的 token
/// 构建独立的 [ThemeData]；同一实例内相同页与亮度的构建结果复用。
final class LedgerPageThemes {
  LedgerPageThemes({
    this.tokens,
    this.fontFamily,
    this.backgroundImagePath,
    this.backgroundImageBytes,
    this.componentImagePaths = const {},
    this.componentImageBytes = const {},
    this.pageBackgroundPaths = const {},
    this.pageBackgroundBytes = const {},
  });

  final ThemeTokens? tokens;
  final String? fontFamily;
  final String? backgroundImagePath;
  final Uint8List? backgroundImageBytes;
  final Map<ThemeComponentKind, String> componentImagePaths;
  final Map<ThemeComponentKind, Uint8List> componentImageBytes;

  /// 页面声明了自己的背景图时，从这里取磁盘路径 / 编辑态字节。
  final Map<ThemePageKind, String> pageBackgroundPaths;
  final Map<ThemePageKind, Uint8List> pageBackgroundBytes;

  final Map<String, ThemeData> _cache = {};

  ThemeData themeFor(ThemePageKind page, Brightness brightness) {
    final key = '${page.name}-${brightness.name}';
    return _cache.putIfAbsent(key, () => _build(page, brightness));
  }

  ThemeData _build(ThemePageKind page, Brightness brightness) {
    final tokens = this.tokens;
    if (tokens == null) {
      return buildLedgerThemeWithBackground(brightness, null, fontFamily);
    }
    final declaresOwnBackground = tokens.pages[page]?.background?.image != null;
    return buildLedgerThemeWithBackground(
      brightness,
      tokens.resolveForPage(page),
      fontFamily,
      backgroundImagePath: declaresOwnBackground
          ? pageBackgroundPaths[page]
          : backgroundImagePath,
      backgroundImageBytes: declaresOwnBackground
          ? pageBackgroundBytes[page]
          : backgroundImageBytes,
      componentImagePaths: componentImagePaths,
      componentImageBytes: componentImageBytes,
    );
  }
}

/// 页面作用域：标记一个子树属于哪个主页签，弹窗/弹层据此取页面主题。
final class LedgerPageThemeScope extends InheritedWidget {
  const LedgerPageThemeScope({
    super.key,
    required this.kind,
    required this.themes,
    required super.child,
  });

  final ThemePageKind kind;
  final LedgerPageThemes themes;

  static LedgerPageThemeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LedgerPageThemeScope>();

  @override
  bool updateShouldNotify(LedgerPageThemeScope oldWidget) => false;
}

/// 所在页面作用域内的合并主题；不在页面作用域（二级路由等）时返回 null。
ThemeData? _pageThemeOf(BuildContext context) {
  final scope = LedgerPageThemeScope.maybeOf(context);
  if (scope == null) return null;
  return scope.themes.themeFor(scope.kind, Theme.of(context).brightness);
}

/// 二级页面沿用来源主页签的页面主题。
ThemeData? ledgerPageThemeOf(BuildContext context) => _pageThemeOf(context);

Widget Function(BuildContext) _wrapPageTheme(
  BuildContext context,
  Widget Function(BuildContext) builder,
) {
  final theme = _pageThemeOf(context);
  if (theme == null) return builder;
  // 用 Theme 内部的 Builder 重新发上下文：用户的 builder 拿到的
  // context 必须在页面 Theme 之内，Theme.of 才能取到页面配色。
  return (routeContext) => Theme(
    data: theme,
    child: Builder(builder: builder),
  );
}

/// 页面感知的对话框：四个主页签内容里弹出时用所在页配色，
/// 应用层与二级路由没有页面作用域，等价普通 [showDialog]。
Future<T?> showLedgerDialog<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) => showDialog<T>(
  context: context,
  builder: _wrapPageTheme(context, builder),
  barrierDismissible: barrierDismissible,
  barrierColor: barrierColor,
  barrierLabel: barrierLabel,
  useSafeArea: useSafeArea,
  useRootNavigator: useRootNavigator,
  routeSettings: routeSettings,
);

/// 页面感知的底部弹层：作用域内用所在页配色，作用域外等价
/// 普通 [showModalBottomSheet]。
Future<T?> showLedgerModalBottomSheet<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
  bool isScrollControlled = false,
  bool showDragHandle = false,
  bool useSafeArea = false,
  Color? backgroundColor,
  ShapeBorder? shape,
  bool isDismissible = true,
  bool enableDrag = true,
  Color? barrierColor,
}) => showModalBottomSheet<T>(
  context: context,
  builder: _wrapPageTheme(context, builder),
  isScrollControlled: isScrollControlled,
  showDragHandle: showDragHandle,
  useSafeArea: useSafeArea,
  backgroundColor: backgroundColor,
  shape: shape,
  isDismissible: isDismissible,
  enableDrag: enableDrag,
  barrierColor: barrierColor,
);
