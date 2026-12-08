import 'dart:typed_data';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/theme_extensions.dart';

/// 主包唯一的默认内置主题。主题 id 为空时始终使用这份主题包。
const defaultThemeId = 'ios';

/// 主题包的运行时入口：启动时加载，设置页只操作内存缓存与仓库。
final class ThemeExtensionService {
  ThemeExtensionService({required this.store});

  final ThemeExtensionRepository store;

  ThemeCatalog _catalog = const ThemeCatalog();

  ThemeCatalog get catalog => _catalog;

  List<ThemeEntry> get entries => _catalog.entries;

  Future<void> load() async {
    _catalog = await store.load();
  }

  ThemeEntry? entryOf(String? id) {
    final resolvedId = id == null || id.isEmpty ? defaultThemeId : id;
    for (final entry in _catalog.entries) {
      if (entry.tokens != null && entry.id == resolvedId) return entry;
    }
    return null;
  }

  ThemeTokens? tokensOf(String? id) => entryOf(id)?.tokens;

  String? backgroundPathOf(String? id) => entryOf(id)?.backgroundPath;

  Map<ThemePageKind, String> pageBackgroundPathsOf(String? id) =>
      entryOf(id)?.pageBackgroundPaths ?? const {};

  Map<ThemeComponentKind, String> componentImagePathsOf(String? id) =>
      entryOf(id)?.componentImagePaths ?? const {};

  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async {
    final result = await store.importTheme(
      text,
      backgroundImage: backgroundImage,
      componentImages: componentImages,
      pageBackgroundImages: pageBackgroundImages,
    );
    _catalog = result.catalog;
    return result;
  }

  Future<ThemeImport> import(String text) => importTheme(text);

  Future<ThemeImport> importPack(Uint8List bytes) async {
    final result = await store.importPack(bytes);
    _catalog = result.catalog;
    return result;
  }

  Future<ThemeCatalog> delete(String id) async {
    _catalog = await store.deleteImported(id);
    return _catalog;
  }

  Future<String?> exportFile(String id, String directoryPath) =>
      store.exportFile(id, directoryPath);
}

/// 已保存的主题 id 只有仍能解析时才生效；主题包被删除或导入文件损坏时
/// 回到内置默认主题，避免启动时拿着一份不存在的主题。
String? resolveThemeId(String? saved, ThemeExtensionService? themes) {
  if (saved == null) return null;
  return themes?.tokensOf(saved) == null ? null : saved;
}
