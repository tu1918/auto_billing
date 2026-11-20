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
    final declaresOwnBackground =
        tokens.pages[page]?.background?.image != null;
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
