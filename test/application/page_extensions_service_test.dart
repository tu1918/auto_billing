import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/page_extensions.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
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

  final toggles = <({PageMethod method, List<String> keys, bool enabled})>[];

  @override
  Future<PageExtensionCatalog> setPagesEnabled({
    required PageMethod method,
    required Iterable<String> keys,
    required bool enabled,
  }) async {
    toggles.add((method: method, keys: [...keys], enabled: enabled));
    return catalog;
  }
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

Future<PageExtensionService> _serviceFor(_Repository repository) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _Clock(),
    idGen: _Ids(),
    deviceId: 'dev',
  );
  await session.load();
  final service = PageExtensionService(
    store: repository,
    session: session,
    diagnostics: const _SilentDiagnostics(),
  );
  await service.load();
  return service;
}

PageExtensionEntry _disabledTransferEntry() {
  final extension = PageExtension.fromJsonString(
    File('assets/pages/wechat_transfer_in.json').readAsStringSync(),
  );
  return PageExtensionEntry(
    source: 'wechat_transfer_in.json',
    origin: PageExtensionOrigin.builtin,
    label: extension.name,
    text: '',
    enabled: false,
    active: false,
    extension: extension,
    packageName: extension.match.packageName,
    method: PageMethod.ocr,
  );
}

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
      onExtensionsChanged: (extensions, _, _) async {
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

  test('运行时加载的页面金额正则直接参与解析', () async {
    final extension = PageExtension.fromJsonString(r'''
{
  "schema": 1,
  "id": "demo.amount_regex",
  "name": "金额正则页面",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "amount": {
    "regex": ["实付款\\s*[:：]?\\s*¥?([0-9]+(?:\\.[0-9]{1,2})?)"]
  },
  "account": { "default": "示例余额" }
}
''');
    final service = await _serviceFor(_Repository(_catalog([extension])));

    final result = service.parser(
      CapturedEvent(
        id: 'p-regex',
        kind: CaptureKind.page,
        payload: ['支付成功', '实付款', '¥ 12.00'].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 12),
        meta: const {
          'package': 'com.example.pay',
          'activity': 'com.example.pay.ResultActivity',
        },
      ),
    );

    expect(result.drafts.single.amountCents, 1200);
    expect(result.issues, isEmpty);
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
      onExtensionsChanged: (extensions, _, _) async {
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

  test('加载时把停用集合注入回调，停用页仍留在列表里', () async {
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: const [],
        entries: [_disabledTransferEntry()],
        errors: const [],
        revision: 1,
        disabledOcr: {wechatTransferGroupKey},
      ),
    );
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();
    final received = <({List<String> ids, Set<String> tree, Set<String> ocr})>[];
    final service = PageExtensionService(
      store: repository,
      session: session,
      diagnostics: const _SilentDiagnostics(),
      onExtensionsChanged: (extensions, tree, ocr) async {
        received.add((
          ids: [for (final extension in extensions) extension.id],
          tree: tree,
          ocr: ocr,
        ));
      },
    );
    await service.load();

    expect(received.single.ids, ['wechat.transfer_in']);
    expect(received.single.tree, isEmpty);
    expect(received.single.ocr, {wechatTransferGroupKey});
    expect(service.disabledOcr, {wechatTransferGroupKey});
    expect(service.recognition.ocr.apps.single.pages.single.enabled, isFalse);
  });

  test('按应用批量启停写入仓库并标记重启', () async {
    final repository = _Repository(_catalog([_extension('demo.cashier')]));
    final service = await _serviceFor(repository);
    await service.setPagesEnabled(
      method: PageMethod.tree,
      keys: ['demo.cashier', packagePageKey('com.example.pay')],
      enabled: false,
    );
    expect(repository.toggles.single.method, PageMethod.tree);
    expect(repository.toggles.single.keys, [
      'demo.cashier',
      '@package:com.example.pay',
    ]);
    expect(repository.toggles.single.enabled, isFalse);
    expect(service.needsRestart, isTrue);
  });

  test('转账组停用后页面事件不再生成转账流水', () async {
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: const [],
        entries: [_disabledTransferEntry()],
        errors: const [],
        revision: 1,
        disabledOcr: {wechatTransferGroupKey},
      ),
    );
    final service = await _serviceFor(repository);
    final result = service.parser(
      CapturedEvent(
        id: 'p1',
        kind: CaptureKind.wechatPage,
        payload: [
          '转账给 张三',
          '¥ 100.00',
          '转账时间',
          '2026年11月14日 09:47:46',
        ].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 9, 48),
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
          'ocr': 'true',
        },
      ),
    );
    expect(result.drafts, isEmpty);
    expect(result.wechatTransfer, isNull);
  });

  test('整包应用停用后页面事件不再走通用解析', () async {
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: const [],
        errors: const [],
        revision: 1,
        disabledTree: {packagePageKey('com.sankuai.meituan')},
      ),
    );
    final service = await _serviceFor(repository);
    final result = service.parser(
      CapturedEvent(
        id: 'p2',
        kind: CaptureKind.page,
        payload: ['支付成功', '¥ 12.00'].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 12),
        meta: const {
          'package': 'com.sankuai.meituan',
          'activity': 'com.sankuai.meituan.MainActivity',
        },
      ),
    );
    expect(result.drafts, isEmpty);
  });

  test('同一 Activity 下停用一页不影响按文字命中的另一页', () async {
    PageExtension page(String id, String word) =>
        PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "$id",
  "name": "$id",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["$word"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    PageExtensionEntry entry(PageExtension extension, bool enabled) =>
        PageExtensionEntry(
          source: extension.id,
          origin: PageExtensionOrigin.imported,
          label: extension.name,
          text: '',
          enabled: enabled,
          active: enabled,
          extension: extension,
          packageName: extension.match.packageName,
          method: PageMethod.tree,
        );

    final keep = page('demo.keep', '买咖啡');
    final drop = page('demo.drop', '打车');
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: [keep],
        entries: [entry(keep, true), entry(drop, false)],
        errors: const [],
        revision: 1,
        disabledTree: {'demo.drop'},
      ),
    );
    final service = await _serviceFor(repository);
    CapturedEvent event(String text) => CapturedEvent(
      id: 'p-$text',
      kind: CaptureKind.page,
      payload: [text, '支付成功', '¥ 12.00'].join('\n'),
      occurredAt: DateTime(2026, 11, 14, 12),
      meta: const {
        'package': 'com.example.pay',
        'activity': 'com.example.pay.ResultActivity',
      },
    );

    expect(service.parser(event('打车')).drafts, isEmpty);
    expect(service.parser(event('买咖啡')).drafts, hasLength(1));
  });

  test('停用规则不跨包命中，其它包的页面仍走通用解析', () async {
    final other = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.other",
  "name": "其它包",
  "priority": 100,
  "match": { "package": "com.other.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: const [],
        entries: [
          PageExtensionEntry(
            source: 'demo.other',
            origin: PageExtensionOrigin.imported,
            label: '其它包',
            text: '',
            enabled: false,
            active: false,
            extension: other,
            packageName: 'com.other.pay',
            method: PageMethod.tree,
          ),
        ],
        errors: const [],
        revision: 1,
        disabledTree: {'demo.other'},
      ),
    );
    final service = await _serviceFor(repository);
    final result = service.parser(
      CapturedEvent(
        id: 'p3',
        kind: CaptureKind.page,
        payload: ['支付成功', '¥ 12.00'].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 12),
        meta: const {
          'package': 'com.sankuai.meituan',
          'activity': 'com.sankuai.meituan.MainActivity',
        },
      ),
    );
    expect(result.drafts, hasLength(1));
  });

  test('停用 OCR 页按归一后的文字命中，不落通用解析', () async {
    final ocr = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.ocr",
  "name": "示例 OCR",
  "priority": 100,
  "match": {
    "package": "com.tencent.mm",
    "activityContains": ["BlankTreeActivity"],
    "ocrActivityContains": ["BlankTreeActivity"],
    "anyLineContains": ["商户全称"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "零钱" }
}
''');
    final repository = _Repository(
      PageExtensionCatalog(
        extensions: const [],
        entries: [
          PageExtensionEntry(
            source: 'demo.ocr',
            origin: PageExtensionOrigin.imported,
            label: '示例 OCR',
            text: '',
            enabled: false,
            active: false,
            extension: ocr,
            packageName: 'com.tencent.mm',
            method: PageMethod.ocr,
          ),
        ],
        errors: const [],
        revision: 1,
        disabledOcr: {'demo.ocr'},
      ),
    );
    final service = await _serviceFor(repository);
    final result = service.parser(
      CapturedEvent(
        id: 'p5',
        kind: CaptureKind.wechatPage,
        payload: ['支付成功', '商戶全称 便利店', '¥ 12.00'].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 12),
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.BlankTreeActivity',
          'ocr': 'true',
        },
      ),
    );
    expect(result.drafts, isEmpty);
    expect(result.issues, isEmpty);
  });

  test('启停只更新视图，解析在重启前仍用旧规则', () async {
    final extension = _extension('demo.a');
    final disabledCatalog = PageExtensionCatalog(
      extensions: const [],
      entries: [
        PageExtensionEntry(
          source: 'demo.a',
          origin: PageExtensionOrigin.builtin,
          label: extension.name,
          text: '',
          enabled: false,
          active: false,
          extension: extension,
          packageName: extension.match.packageName,
          method: PageMethod.tree,
        ),
      ],
      errors: const [],
      revision: 2,
      disabledTree: {'demo.a'},
    );
    final repository = _Repository(disabledCatalog);
    final service = await _serviceFor(repository);
    CapturedEvent event() => CapturedEvent(
      id: 'p4',
      kind: CaptureKind.page,
      payload: ['支付成功', '¥ 12.00'].join('\n'),
      occurredAt: DateTime(2026, 11, 14, 12),
      meta: const {
        'package': 'com.example.pay',
        'activity': 'com.example.pay.ResultActivity',
      },
    );
    expect(service.parser(event()).drafts, isEmpty);
    expect(service.parser(event()).issues, isEmpty);

    repository.catalog = _catalog([extension], revision: 2);
    await service.setPagesEnabled(
      method: PageMethod.tree,
      keys: ['demo.a'],
      enabled: true,
    );
    expect(
      service.recognition.tree.apps
          .singleWhere((app) => app.packageName == 'com.example.pay')
          .pages
          .single
          .enabled,
      isTrue,
    );
    final beforeRestart = service.parser(event());
    expect(beforeRestart.drafts, isEmpty, reason: '重启前仍用旧规则');
    expect(beforeRestart.issues, isEmpty);
  });
}
