import '../../domain/model/ledger_view.dart';
import '../../domain/parser/page_extension.dart';
import '../../domain/parser/payment_page.dart';
import '../../ports/page_extensions.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/diagnostics.dart';
import '../capture/watcher_parsers.dart';
import '../session/ledger_session.dart';
import 'replay_parses.dart';

/// 页面适配文件的运行时入口：启动时加载，导入后立即重放旧原文。
///
/// 解析器版本把「适配文件内容」也算进去（内容变化 → revision 递增），
/// 否则新导入的规则只对新页面生效，旧页面仍是旧解析结果。
final class PageExtensionService {
  PageExtensionService({
    required this.store,
    required this.session,
    required this.diagnostics,
    this.onExtensionsChanged,
  });

  final PageExtensionRepository store;
  final LedgerSession session;
  final Diagnostics diagnostics;

  /// 已启用的文件变化时回调：适配文件声明的包名与 Activity 要重新注入传输层。
  final Future<void> Function(List<PageExtension> extensions)?
  onExtensionsChanged;

  List<PageExtension> _extensions = const [];
  List<String> _errors = const [];
  int _revision = 1;

  List<PageExtension> get extensions => _extensions;
  List<String> get errors => _errors;
  int get parserVersion =>
      paymentPageParserVersion * 1000000000000 + _revision;

  Future<void> load() async {
    final catalog = await store.load();
    _apply(catalog);
    diagnostics.log(LogLevel.info, 'page_extension_loaded', {
      'extensions': _extensions.length,
      'errors': _errors.length,
      'revision': _revision,
    });
    for (final error in _errors) {
      diagnostics.log(LogLevel.warning, 'page_extension_error', {'error': error});
    }
    await _notifyChanged();
  }

  /// 导入一份适配文件并重放旧页面原文。校验失败时不改任何现有规则。
  Future<PageExtensionImport> import(String text) async {
    final result = await store.importText(text);
    _apply(result.catalog);
    diagnostics.log(
      result.error == null ? LogLevel.info : LogLevel.warning,
      'page_extension_imported',
      {'id': result.id, 'error': result.error},
    );
    if (result.error == null) {
      // 先放行新页面，再重放旧原文：新导入的扩展可能带来新的包名或 Activity。
      await _notifyChanged();
      await replay();
    }
    return result;
  }

  /// 页面适配文件变化后，把新的放行规则推回传输层。
  Future<void> _notifyChanged() async {
    final notify = onExtensionsChanged;
    if (notify == null) return;
    await notify(_extensions);
  }

  BillingEventParser get parser =>
      (event) => parsePaymentPageEvent(event, extensions: _extensions);

  Future<int> replay() async {
    final replayed = await ReplayParsedUseCase(
      session: session,
      parsers: {
        TxnSource.page: ReplaySpec(version: parserVersion, parse: parser),
      },
    )();
    diagnostics.log(LogLevel.info, 'page_extension_replayed', {
      'raws': replayed,
      'revision': _revision,
    });
    return replayed;
  }

  void _apply(PageExtensionCatalog catalog) {
    _extensions = catalog.extensions;
    _errors = catalog.errors;
    _revision = catalog.revision;
  }
}
