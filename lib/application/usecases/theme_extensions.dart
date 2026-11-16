import '../../domain/theme/theme_tokens.dart';
import '../../ports/theme_extensions.dart';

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
    if (id == null || id.isEmpty) return null;
    for (final entry in _catalog.entries) {
      if (entry.tokens != null && entry.id == id) return entry;
    }
    return null;
  }

  ThemeTokens? tokensOf(String? id) => entryOf(id)?.tokens;

  Future<ThemeImport> import(String text) async {
    final result = await store.importText(text);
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
