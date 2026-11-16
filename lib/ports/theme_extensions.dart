import '../domain/theme/theme_tokens.dart';

/// 一份主题包在磁盘或资源里的原始内容与解析结果。
final class ThemeEntry {
  const ThemeEntry({
    required this.source,
    required this.label,
    required this.text,
    this.tokens,
    this.builtin = false,
    this.error,
  });

  final String source;
  final String label;
  final String text;
  final ThemeTokens? tokens;
  final bool builtin;
  final String? error;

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

  Future<ThemeImport> importText(String text);

  Future<ThemeCatalog> deleteImported(String id);

  Future<String?> exportFile(String id, String directoryPath);
}
