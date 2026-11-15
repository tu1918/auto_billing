import '../domain/parser/page_extension.dart';

/// 页面适配文件的读取与导入。实现放在 infra（资源 / 私有目录），
/// application 只依赖这个端口，保持边界测试里的分层约束。
abstract interface class PageExtensionRepository {
  Future<PageExtensionCatalog> load();

  Future<PageExtensionImport> importText(
    String text, {
    bool confirmDuplicate = false,
  });
}
