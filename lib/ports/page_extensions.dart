import '../domain/parser/page_extension.dart';

/// 页面适配文件的读取与导入。实现放在 infra（资源 / 私有目录），
/// application 只依赖这个端口，保持边界测试里的分层约束。
abstract interface class PageExtensionRepository {
  Future<PageExtensionCatalog> load();

  Future<PageExtensionImport> importText(
    String text, {
    bool confirmDuplicate = false,
  });

  /// 编辑一份已导入的文件。校验失败时不覆盖原文件；id 变化时同步改名。
  Future<PageExtensionImport> updateImported(String source, String text);

  Future<PageExtensionCatalog> deleteImported(String source);

  /// 按识别方式批量启停页面；内置与导入文件都走这里，状态落在私有目录，
  /// 重启后生效。
  Future<PageExtensionCatalog> setPagesEnabled({
    required PageMethod method,
    required Iterable<String> keys,
    required bool enabled,
  });
}
