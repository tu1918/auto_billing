import '../../domain/model/ledger_view.dart';
import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_recognition.dart';
import '../../domain/parser/payment_page.dart';
import '../../ports/page_extensions.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/diagnostics.dart';
import '../capture/watcher_parsers.dart';
import '../session/ledger_session.dart';
import '../views/page_recognition.dart';
import 'replay_parses.dart';

/// 页面适配文件的运行时入口：启动时加载并注入，管理页的改动只落盘，
/// 重启应用后才替换当前生效规则。
///
/// 导入与编辑只影响之后采集的页面，不重放历史原文，避免新规则改写旧流水；
/// 只有内置适配文件内容变化（随 App 升级）才会推进 revision 并重放。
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

  /// 页面有效规则变化时回调：包名、Activity 与停用集合要重新注入传输层。
  final Future<void> Function(
    List<PageExtension> extensions,
    Set<String> disabledTree,
    Set<String> disabledOcr,
  )?
  onExtensionsChanged;

  List<PageExtension> _extensions = const [];
  List<PageExtensionEntry> _entries = const [];
  List<PageExtensionEntry> _appliedEntries = const [];
  List<String> _errors = const [];
  Set<String> _disabledTree = const {};
  Set<String> _disabledOcr = const {};
  Set<String> _appliedDisabledTree = const {};
  Set<String> _appliedDisabledOcr = const {};
  int _revision = 1;
  bool _needsRestart = false;

  /// 当前真正参与解析的规则；管理页改动后仍保持旧值，直到重启。
  List<PageExtension> get extensions => _extensions;

  /// 磁盘上的全部页面适配文件，供管理页展示与操作。
  List<PageExtensionEntry> get entries => _entries;

  List<String> get errors => _errors;

  Set<String> get disabledTree => _disabledTree;

  Set<String> get disabledOcr => _disabledOcr;

  /// 管理页按方式与应用分组的只读视图。
  PageRecognitionView get recognition => buildPageRecognition(
    entries: _entries,
    disabledTree: _disabledTree,
    disabledOcr: _disabledOcr,
  );

  /// 有已保存但尚未加载的改动时，界面显示「重启应用」。
  bool get needsRestart => _needsRestart;

  int get parserVersion => paymentPageParserVersion * 1000000000000 + _revision;

  Future<void> load() async {
    final catalog = await store.load();
    _apply(catalog);
    _needsRestart = false;
    diagnostics.log(LogLevel.info, 'page_extension_loaded', {
      'extensions': _extensions.length,
      'entries': _entries.length,
      'errors': _errors.length,
      'revision': _revision,
    });
    for (final error in _errors) {
      diagnostics.log(LogLevel.warning, 'page_extension_error', {
        'error': error,
      });
    }
    await _notifyChanged();
  }

  /// 导入一份适配文件。已有规则处理同一页面时返回待确认结果，界面确认后
  /// 带 [confirmDuplicate] 再调用一次。校验失败时不改任何现有规则。
  Future<PageExtensionImport> import(
    String text, {
    bool confirmDuplicate = false,
  }) async {
    final result = await store.importText(
      text,
      confirmDuplicate: confirmDuplicate,
    );
    _observe(result.catalog);
    if (result.requiresRestart) _needsRestart = true;
    diagnostics.log(
      result.error == null && !result.needsConfirmation
          ? LogLevel.info
          : LogLevel.warning,
      'page_extension_imported',
      {
        'id': result.id,
        'error': result.error,
        'duplicates': result.duplicates.length,
        'restart': result.requiresRestart,
      },
    );
    return result;
  }

  /// 编辑一份导入文件；校验通过才写盘，重启后生效。
  Future<PageExtensionImport> updateImported(String source, String text) async {
    final result = await store.updateImported(source, text);
    _observe(result.catalog);
    if (result.requiresRestart) _needsRestart = true;
    diagnostics.log(
      result.error == null ? LogLevel.info : LogLevel.warning,
      'page_extension_updated',
      {'error': result.error, 'restart': result.requiresRestart},
    );
    return result;
  }

  /// 删除一份导入文件；重启后不再加载。
  Future<void> deleteImported(String source) async {
    final catalog = await store.deleteImported(source);
    _observe(catalog);
    _needsRestart = true;
    diagnostics.log(LogLevel.info, 'page_extension_deleted', {
      'entries': catalog.entries.length,
    });
  }

  /// 按识别方式批量启停页面；重启后生效。
  Future<void> setPagesEnabled({
    required PageMethod method,
    required Iterable<String> keys,
    required bool enabled,
  }) async {
    final list = [...keys];
    final catalog = await store.setPagesEnabled(
      method: method,
      keys: list,
      enabled: enabled,
    );
    _observe(catalog);
    _needsRestart = true;
    diagnostics.log(LogLevel.info, 'page_extension_toggled', {
      'method': method.name,
      'count': list.length,
      'enabled': enabled,
    });
  }

  /// 页面适配文件变化后，把新的放行规则与停用集合推回传输层。
  Future<void> _notifyChanged() async {
    final notify = onExtensionsChanged;
    if (notify == null) return;
    await notify(_validExtensions, _disabledTree, _disabledOcr);
  }

  List<PageExtension> get _validExtensions => [
    for (final entry in _entries)
      if (entry.extension != null && entry.error == null) entry.extension!,
  ];

  List<PageExtension> get _disabledExtensions => [
    for (final entry in _appliedEntries)
      if (entry.extension != null &&
          entry.error == null &&
          _entryDisabled(
            entry,
            tree: _appliedDisabledTree,
            ocr: _appliedDisabledOcr,
          ))
        entry.extension!,
  ];

  bool _entryDisabled(
    PageExtensionEntry entry, {
    required Set<String> tree,
    required Set<String> ocr,
  }) {
    final extension = entry.extension!;
    final disabled = pageMethodOf(extension) == PageMethod.ocr ? ocr : tree;
    return disabled.contains(pageKeyOf(extension));
  }

  BillingEventParser get parser => (event) => parsePaymentPageEvent(
    event,
    extensions: _extensions,
    disabledExtensions: _disabledExtensions,
    packageTreeDisabled: _appliedDisabledTree.contains(
      packagePageKey(event.meta['package'] ?? ''),
    ),
  );

  /// 显式重放旧页面原文；导入流程不会自动调用。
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
    _entries = _entriesOf(catalog);
    _appliedEntries = _entries;
    _errors = catalog.errors;
    _disabledTree = catalog.disabledTree;
    _disabledOcr = catalog.disabledOcr;
    _appliedDisabledTree = catalog.disabledTree;
    _appliedDisabledOcr = catalog.disabledOcr;
    _revision = catalog.revision;
  }

  /// 管理操作只刷新磁盘视图，不替换 [_extensions]，也不重新注入传输层。
  void _observe(PageExtensionCatalog catalog) {
    _entries = _entriesOf(catalog);
    _errors = catalog.errors;
    _disabledTree = catalog.disabledTree;
    _disabledOcr = catalog.disabledOcr;
  }

  List<PageExtensionEntry> _entriesOf(PageExtensionCatalog catalog) {
    if (catalog.entries.isNotEmpty) return catalog.entries;
    return [
      for (final extension in catalog.extensions)
        PageExtensionEntry(
          source: extension.id,
          origin: PageExtensionOrigin.builtin,
          label: extension.name,
          text: '',
          active: true,
          extension: extension,
          packageName: extension.match.packageName,
          method: pageMethodOf(extension),
        ),
    ];
  }
}
