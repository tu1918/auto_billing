import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/page_extensions.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/page_extensions.dart';

final class _Clock implements Clock {
  @override
  DateTime now() => DateTime(2026, 11, 14, 12);
}

final class _Ids implements IdGen {
  int _next = 0;

  @override
  String newId() => 'test-${_next++}';
}

final class _SilentDiagnostics implements Diagnostics {
  const _SilentDiagnostics();

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/none');
}

final class _Repository implements PageExtensionRepository {
  _Repository(this.catalog);

  PageExtensionCatalog catalog;
  PageExtensionImport? nextImport;

  @override
  Future<PageExtensionCatalog> load() async => catalog;

  @override
  Future<PageExtensionImport> importText(
    String text, {
    bool confirmDuplicate = false,
  }) async => nextImport ?? PageExtensionImport(catalog: catalog);

  @override
  Future<PageExtensionImport> updateImported(String source, String text) async =>
      nextImport ?? PageExtensionImport(catalog: catalog);

  @override
  Future<PageExtensionCatalog> deleteImported(String source) async => catalog;

  @override
  Future<PageExtensionCatalog> setBuiltinEnabled(
    String id,
    bool enabled,
  ) async => catalog;
}

PageExtension _extension(String id) => PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "$id",
  "name": "示例 $id",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');

PageExtensionCatalog _catalog(
  List<PageExtension> extensions, {
  int revision = 1,
}) => PageExtensionCatalog(
  extensions: extensions,
  errors: const [],
  revision: revision,
);

void main() {
  test('加载会注入，导入后要重启才生效', () async {
    final repository = _Repository(_catalog([_extension('demo.cashier')]));
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();

    final injected = <List<String>>[];
    final service = PageExtensionService(
      store: repository,
      session: session,
      diagnostics: const _SilentDiagnostics(),
      onExtensionsChanged: (extensions) async {
        injected.add([for (final extension in extensions) extension.id]);
      },
    );

    await service.load();
    expect(injected.single, ['demo.cashier']);
    expect(service.needsRestart, isFalse);

    repository.nextImport = PageExtensionImport(
      catalog: _catalog([
        _extension('demo.cashier'),
        _extension('demo.other'),
      ], revision: 2),
      id: 'demo.other',
      requiresRestart: true,
    );
    final imported = await service.import('{"schema":1}');
    expect(imported.requiresRestart, isTrue);
    expect(service.needsRestart, isTrue);
    expect(
      [for (final extension in service.extensions) extension.id],
      ['demo.cashier'],
      reason: '导入后不替换当前生效规则，重启时再加载',
    );
    expect(
      [for (final entry in service.entries) entry.id],
      ['demo.cashier', 'demo.other'],
      reason: '管理列表立即显示新文件',
    );
    expect(injected, hasLength(1), reason: '不重新注入传输层');

    // 导入失败不改现有规则，也不要求重启。
    final before = injected.length;
    repository.nextImport = PageExtensionImport(
      catalog: repository.catalog,
      error: '缺少字符串字段 id',
    );
    await service.import('{"schema":1}');
    expect(injected.length, before);
    expect(service.needsRestart, isTrue, reason: '失败不覆盖已有待重启状态');
  });

  test('管理改动只更新列表，不替换当前生效规则', () async {
    final repository = _Repository(_catalog([_extension('demo.cashier')]));
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();

    final injected = <List<String>>[];
    final service = PageExtensionService(
      store: repository,
      session: session,
      diagnostics: const _SilentDiagnostics(),
      onExtensionsChanged: (extensions) async {
        injected.add([for (final extension in extensions) extension.id]);
      },
    );
    await service.load();

    repository.catalog = _catalog([_extension('demo.other')], revision: 2);
    await service.deleteImported('demo.cashier.json');

    expect(service.needsRestart, isTrue);
    expect(service.extensions.single.id, 'demo.cashier');
    expect(service.entries.single.id, 'demo.other');
    expect(injected, hasLength(1));
  });

  test('导入适配文件不重放历史页面原文', () async {
    final ledgerStore = MemoryStore();
    await ledgerStore.append([
      RawCaptured(
        id: 'raw:page',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 14, 10),
        source: CaptureKind.page,
        payload: '支付成功\n实付款 12.00',
        occurredAt: DateTime(2026, 11, 14, 10),
        meta: const {
          'package': 'com.example.pay',
          'activity': 'com.example.pay.ResultActivity',
        },
      ),
      Parsed(
        id: 'parsed:page',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 14, 10),
        rawId: 'raw:page',
        parserVersion: 1,
        drafts: const [],
        issues: const [],
      ),
    ], base: 0);

    final session = LedgerSession(
      store: ledgerStore,
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();
    final repository = _Repository(_catalog([_extension('demo.cashier')]));
    final service = PageExtensionService(
      store: repository,
      session: session,
      diagnostics: const _SilentDiagnostics(),
    );
    await service.load();
    final seen = session.evidence.seen.length;

    repository.nextImport = PageExtensionImport(
      catalog: _catalog([_extension('demo.cashier')], revision: 2),
      id: 'demo.cashier',
    );
    await service.import('{"schema":1}');

    expect(session.evidence.seen.length, seen);
    expect(session.evidence.parsedByRaw['raw:page']!.parserVersion, 1);
  });
}
