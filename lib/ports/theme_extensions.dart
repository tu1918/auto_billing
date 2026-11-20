import 'dart:typed_data';

import '../domain/theme/theme_tokens.dart';

/// 为预览解析主题自带字体；返回注册后的 family，失败时返回 null。
typedef ThemeFontResolver = Future<String?> Function(ThemeEntry? entry);

/// 一份主题包在磁盘或资源里的原始内容与解析结果。
final class ThemeEntry {
  const ThemeEntry({
    required this.source,
    required this.label,
    required this.text,
    this.tokens,
    this.builtin = false,
    this.error,
    this.fontPath,
    this.backgroundPath,
    this.componentImagePaths = const {},
    this.pageBackgroundPaths = const {},
  });

  final String source;
  final String label;
  final String text;
  final ThemeTokens? tokens;
  final bool builtin;
  final String? error;

  /// 导入主题自带字体在私有目录里的绝对路径；没有字体时为 null。
  final String? fontPath;

  /// 导入主题背景图在私有目录里的绝对路径；没有背景图时为 null。
  final String? backgroundPath;

  /// 组件背景图在私有目录里的绝对路径。
  final Map<ThemeComponentKind, String> componentImagePaths;

  /// 页面背景图在私有目录里的绝对路径，键为主页签。
  final Map<ThemePageKind, String> pageBackgroundPaths;

  String? get id => tokens?.id;
}

final class ThemeCatalog {
  const ThemeCatalog({this.entries = const [], this.errors = const []});

  final List<ThemeEntry> entries;
  final List<String> errors;
}

final class ThemeImport {
  const ThemeImport({required this.catalog, this.id, this.error});

  final ThemeCatalog catalog;
  final String? id;
  final String? error;

  bool get ok => error == null;
}

/// 主题包的读取、导入、删除与导出。实现放在 infra（资源 / 私有目录），
/// application 只依赖这个端口，保持边界测试里的分层约束。
abstract interface class ThemeExtensionRepository {
  Future<ThemeCatalog> load();

  /// 导入 JSON 主题；带背景图或组件背景图时传原始图片字节。
  /// 页面背景图按 [ThemePageKind] 传字节，键集必须与 JSON 里
  /// `pages.<页>.background.image` 的声明一一对应。
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  });

  Future<ThemeImport> importText(String text);

  /// 导入主题包：zip（theme.json + 可选字体）或纯 JSON 字节。
  Future<ThemeImport> importPack(Uint8List bytes);

  Future<ThemeCatalog> deleteImported(String id);

  Future<String?> exportFile(String id, String directoryPath);
}
