import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';
import 'package:flowledger/infra/parser/page_extension_store.dart';

final class _MemoryBundle extends CachingAssetBundle {
  _MemoryBundle(this.assets);

  final Map<String, String> assets;

  @override
  Future<ByteData> load(String key) async {
    final text = assets[key];
    if (text == null) throw StateError('missing asset $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }
}

Map<String, Object?> extensionJson({
  required String id,
  String name = '示例页面',
  int priority = 100,
  String package = 'com.example.pay',
  String activity = '.cashier.',
  String prompt = '支付成功',
}) => {
  'schema': 1,
  'id': id,
  'name': name,
  'priority': priority,
  'match': {
    'package': package,
    'activityContains': [activity],
    'anyLineContains': [prompt],
  },
  'successWords': [prompt],
  'amount': {
    'labels': ['实付款'],
  },
  'direction': {'fixed': 'outflow'},
  'account': {'default': '示例余额'},
  'counterparty': {
    'labels': ['商户全称'],
  },
  'description': {'fallback': '示例页面'},
  'time': {
    'labels': ['支付时间'],
  },
  'orderId': {
    'labels': ['订单号'],
  },
  'flow': {'transferWhenAny': <String>[]},
  'output': {'layer': 'payment'},
};

void main() {
  late Directory directory;
  late PageExtensionStore store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('page_extensions_test');
    store = PageExtensionStore(directory: directory, builtinAssets: const []);
  });

  tearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('S-01 导入写盘并在下次加载时生效', () async {
    final first = await store.load();
    final result = await store.importText(
      jsonEncode(extensionJson(id: 'demo.cashier')),
    );

    expect(result.error, isNull);
    expect(result.id, 'demo.cashier');
    expect(
      File('${directory.path}${Platform.pathSeparator}demo.cashier.json')
          .existsSync(),
      isTrue,
    );
    expect(result.catalog.extensions.single.id, 'demo.cashier');
    // 导入文件不推进重放版本，避免改写历史流水。
    expect(result.catalog.revision, first.revision);

    final again = await store.load();
    expect(again.extensions.single.id, 'demo.cashier');
    expect(again.errors, isEmpty);
  });

  test('S-02 非法文件只报错，不影响其它扩展', () async {
    File('${directory.path}${Platform.pathSeparator}broken.json')
        .writeAsStringSync('{"schema": 1,');
    await store.importText(jsonEncode(extensionJson(id: 'demo.ok')));

    final catalog = await store.load();
    expect(catalog.extensions.single.id, 'demo.ok');
    expect(catalog.errors.single, contains('导入的适配文件'));
    expect(catalog.errors.single, contains('JSON'));
  });

  test('S-03 导入非法 JSON 不写盘', () async {
    final result = await store.importText('not json');
    expect(result.error, contains('JSON'));
    final written = directory.listSync().whereType<File>().where(
      (file) => !file.path.endsWith('state.json'),
    );
    expect(written, isEmpty);
  });

  test('S-04 同 id 的文件都标为未启用并报错', () async {
    final text = jsonEncode(extensionJson(id: 'demo.dup'));
    File('${directory.path}${Platform.pathSeparator}a.json')
        .writeAsStringSync(text);
    File('${directory.path}${Platform.pathSeparator}b.json')
        .writeAsStringSync(text);

    final catalog = await store.load();
    expect(catalog.extensions, isEmpty);
    expect(catalog.entries, hasLength(2));
    expect(catalog.errors, hasLength(2));
    for (final error in catalog.errors) {
      expect(error, contains('同一个 id'));
    }
  });

  test('S-05 匹配条件完全相同的扩展整组停用', () async {
    File('${directory.path}${Platform.pathSeparator}a.json')
        .writeAsStringSync(jsonEncode(extensionJson(id: 'demo.a')));
    File('${directory.path}${Platform.pathSeparator}b.json')
        .writeAsStringSync(jsonEncode(extensionJson(id: 'demo.b')));

    final catalog = await store.load();
    expect(catalog.extensions, isEmpty);
    expect(catalog.errors.single, contains('已停用'));
  });

  test('S-05b 条件相同但优先级更高时保留高优先级那份', () async {
    File('${directory.path}${Platform.pathSeparator}a.json').writeAsStringSync(
      jsonEncode(extensionJson(id: 'demo.base', priority: 100)),
    );
    File('${directory.path}${Platform.pathSeparator}b.json').writeAsStringSync(
      jsonEncode(extensionJson(id: 'demo.override', priority: 200)),
    );

    final catalog = await store.load();
    expect(catalog.extensions.single.id, 'demo.override');
    expect(catalog.errors, isEmpty);
  });

  test('S-06 超过 64KB 的文件拒绝加载', () async {
    File('${directory.path}${Platform.pathSeparator}big.json')
        .writeAsStringSync('x' * (64 * 1024 + 1));

    final catalog = await store.load();
    expect(catalog.extensions, isEmpty);
    expect(catalog.errors.single, contains('64KB'));
  });

  test('S-07 内置适配文件已打进资源包', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final catalog = await PageExtensionStore(directory: directory).load();

    expect(catalog.extensions, hasLength(10));
    expect(catalog.errors, isEmpty);
  });

  test('S-08 同页规则需要确认，确认后才写盘', () async {
    final first = await store.importText(
      jsonEncode(extensionJson(id: 'demo.first')),
    );
    expect(first.error, isNull);

    final pending = await store.importText(
      jsonEncode(extensionJson(id: 'demo.second')),
    );
    expect(pending.needsConfirmation, isTrue);
    expect(pending.duplicates.single, contains('示例页面'));
    expect(
      File('${directory.path}${Platform.pathSeparator}demo.second.json')
          .existsSync(),
      isFalse,
    );

    final confirmed = await store.importText(
      jsonEncode(extensionJson(id: 'demo.second', priority: 200)),
      confirmDuplicate: true,
    );
    expect(confirmed.error, isNull);
    expect(confirmed.warning, contains('appName'));
    expect(confirmed.warning, isNot(contains('不会生效')));
    expect(
      confirmed.catalog.extensions.single.id,
      'demo.second',
      reason: '同一页面由更高的优先级接管',
    );
  });

  test('S-09 是否重复按匹配页面判断，不看文件名', () async {
    final sameName = '${directory.path}${Platform.pathSeparator}demo.a.json';
    File(sameName).writeAsStringSync(
      jsonEncode(extensionJson(id: 'demo.a', activity: '.cashier.')),
    );

    // 文件名与 id 都相同，但处理的是另一页：不算重复。
    final otherPage = await store.importText(
      jsonEncode(extensionJson(id: 'demo.a', activity: '.refund.')),
    );
    expect(otherPage.needsConfirmation, isFalse);
    expect(otherPage.error, isNull);

    // id 与文件名不同，但匹配的是同一页：算重复。
    File('${directory.path}${Platform.pathSeparator}first.json')
        .writeAsStringSync(
          jsonEncode(extensionJson(id: 'demo.first', activity: '.charge.')),
        );
    final samePage = await store.importText(
      jsonEncode(extensionJson(id: 'demo.second', activity: '.charge.')),
    );
    expect(samePage.needsConfirmation, isTrue);
    expect(samePage.duplicates.single, contains('示例页面'));
  });

  test('S-10 旧版指纹迁移不推进重放版本', () async {
    final file = File(
      '${directory.path}${Platform.pathSeparator}demo.cashier.json',
    );
    final text = jsonEncode(extensionJson(id: 'demo.cashier'));
    file.writeAsStringSync(text);
    final legacyFingerprint = sha256
        .convert(utf8.encode('${file.path}\n$text'))
        .toString();
    File('${directory.path}${Platform.pathSeparator}state.json')
        .writeAsStringSync(
          jsonEncode({'revision': 42, 'fingerprint': legacyFingerprint}),
        );

    final catalog = await store.load();
    expect(catalog.revision, 42);
    final migrated = jsonDecode(
      File('${directory.path}${Platform.pathSeparator}state.json')
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(migrated['revision'], 42);
    expect(migrated['fingerprint'], isNot(legacyFingerprint));
  });

  test('S-11 导入 id 与内置规则重复时拒绝写盘', () async {
    final bundle = _MemoryBundle({
      'builtin.json': jsonEncode(
        extensionJson(id: 'demo.builtin', name: '内置规则'),
      ),
    });
    final builtinStore = PageExtensionStore(
      directory: directory,
      bundle: bundle,
      builtinAssets: const ['builtin.json'],
    );
    await builtinStore.load();

    final result = await builtinStore.importText(
      jsonEncode(extensionJson(id: 'demo.builtin')),
    );

    expect(result.error, contains('内置规则'));
    expect(result.requiresRestart, isFalse);
    expect(
      File(
        '${directory.path}${Platform.pathSeparator}demo.builtin.json',
      ).existsSync(),
      isFalse,
    );
    final after = await builtinStore.load();
    expect(after.errors, isEmpty);
    expect(
      after.entries.where(
        (entry) => entry.origin == PageExtensionOrigin.imported,
      ),
      isEmpty,
    );
  });

  test('S-12 内置规则可停用，管理列表仍保留', () async {
    final bundle = _MemoryBundle({
      'builtin.json': jsonEncode(
        extensionJson(id: 'demo.builtin', name: '内置规则'),
      ),
    });
    final builtinStore = PageExtensionStore(
      directory: directory,
      bundle: bundle,
      builtinAssets: const ['builtin.json'],
    );

    final before = await builtinStore.load();
    expect(before.extensions.single.id, 'demo.builtin');
    expect(before.entries.single.origin, PageExtensionOrigin.builtin);

    final disabled = await builtinStore.setPagesEnabled(
      method: PageMethod.tree,
      keys: ['demo.builtin'],
      enabled: false,
    );
    expect(disabled.extensions, isEmpty);
    expect(disabled.entries.single.label, '内置规则');
    expect(disabled.entries.single.enabled, isFalse);
    expect(disabled.disabledTree, contains('demo.builtin'));
    expect(disabled.disabledOcr, isEmpty);
    expect(disabled.errors, isEmpty);

    final reloaded = await builtinStore.load();
    expect(reloaded.extensions, isEmpty);
    expect(reloaded.entries.single.enabled, isFalse);

    final enabled = await builtinStore.setPagesEnabled(
      method: PageMethod.tree,
      keys: ['demo.builtin'],
      enabled: true,
    );
    expect(enabled.extensions.single.id, 'demo.builtin');
  });

  test('S-13 导入文件可编辑改名，也可删除', () async {
    final imported = await store.importText(
      jsonEncode(extensionJson(id: 'demo.cashier')),
    );
    final entry = imported.catalog.entries.single;
    expect(entry.editable, isTrue);

    final updated = await store.updateImported(
      entry.source,
      jsonEncode(extensionJson(id: 'demo.rename', name: '改名规则')),
    );
    expect(updated.error, isNull);
    expect(
      File(
        '${directory.path}${Platform.pathSeparator}demo.cashier.json',
      ).existsSync(),
      isFalse,
    );
    expect(
      File(
        '${directory.path}${Platform.pathSeparator}demo.rename.json',
      ).existsSync(),
      isTrue,
    );
    expect(updated.catalog.entries.single.label, '改名规则');

    final deleted = await store.deleteImported(
      updated.catalog.entries.single.source,
    );
    expect(deleted.entries, isEmpty);
    expect(deleted.extensions, isEmpty);
  });

  test('S-14 编辑校验失败不覆盖原文件', () async {
    final imported = await store.importText(
      jsonEncode(extensionJson(id: 'demo.cashier')),
    );
    final before = File(imported.catalog.entries.single.source).readAsStringSync();

    final updated = await store.updateImported(
      imported.catalog.entries.single.source,
      '{"schema":1}',
    );

    expect(updated.error, isNotNull);
    expect(
      File(imported.catalog.entries.single.source).readAsStringSync(),
      before,
    );
  });

  test('S-15 同 id 的导入文件出现在管理列表，删除后错误消失', () async {
    final bundle = _MemoryBundle({
      'builtin.json': jsonEncode(
        extensionJson(id: 'demo.builtin', name: '内置规则'),
      ),
    });
    final builtinStore = PageExtensionStore(
      directory: directory,
      bundle: bundle,
      builtinAssets: const ['builtin.json'],
    );
    File('${directory.path}${Platform.pathSeparator}duplicate.json')
        .writeAsStringSync(jsonEncode(extensionJson(id: 'demo.builtin')));

    final catalog = await builtinStore.load();
    expect(catalog.errors, isNotEmpty);
    expect(catalog.entries, hasLength(2));
    final duplicate = catalog.entries.singleWhere(
      (entry) => entry.origin == PageExtensionOrigin.imported,
    );
    expect(duplicate.error, isNotNull);

    final deleted = await builtinStore.deleteImported(duplicate.source);
    expect(deleted.errors, isEmpty);
    expect(deleted.entries, hasLength(1));
    expect(deleted.extensions.single.id, 'demo.builtin');
  });

  test('S-16 旧 disabledBuiltins 迁移成两种方式都停用', () async {
    File('${directory.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync(
          '{"disabledBuiltins":["demo.builtin","wechat.transfer_out"]}',
        );
    final bundle = _MemoryBundle({
      'builtin.json': jsonEncode(extensionJson(id: 'demo.builtin')),
    });
    final builtinStore = PageExtensionStore(
      directory: directory,
      bundle: bundle,
      builtinAssets: const ['builtin.json'],
    );
    final catalog = await builtinStore.load();
    expect(catalog.extensions, isEmpty);
    expect(catalog.disabledTree, contains('demo.builtin'));
    expect(catalog.disabledOcr, contains('demo.builtin'));
    expect(catalog.disabledTree, contains(wechatTransferGroupKey));
    expect(catalog.disabledOcr, contains(wechatTransferGroupKey));
  });

  test('S-17 OCR 页停用写入 disabledOcr，不影响页面文字', () async {
    final result = await store.importText(
      jsonEncode({
        ...extensionJson(id: 'demo.ocr'),
        'match': {
          'package': 'com.example.pay',
          'activityContains': ['ResultActivity'],
          'ocrActivityContains': ['BlankTreeActivity'],
        },
      }),
    );
    expect(result.catalog.extensions, hasLength(1));

    final disabled = await store.setPagesEnabled(
      method: PageMethod.ocr,
      keys: ['demo.ocr'],
      enabled: false,
    );
    expect(disabled.disabledOcr, contains('demo.ocr'));
    expect(disabled.disabledTree, isEmpty);
    expect(disabled.extensions, isEmpty);

    final reloaded = await store.load();
    expect(reloaded.entries.single.enabled, isFalse);
    expect(reloaded.entries.single.method, PageMethod.ocr);
  });

  test('S-18 导入或编辑后重新启用停用的导入页', () async {
    await store.importText(jsonEncode(extensionJson(id: 'demo.cashier')));
    await store.setPagesEnabled(
      method: PageMethod.tree,
      keys: ['demo.cashier'],
      enabled: false,
    );
    expect((await store.load()).extensions, isEmpty);

    final again = await store.importText(
      jsonEncode(extensionJson(id: 'demo.cashier')),
    );
    expect(again.catalog.disabledTree, isNot(contains('demo.cashier')));
    expect(again.catalog.extensions, hasLength(1));
  });

  test('S-19 导入未登记包且没写 appName 时提示按包名显示', () async {
    final result = await store.importText(
      jsonEncode(extensionJson(id: 'demo.noapp')),
    );
    expect(result.warning, contains('appName'));
  });
}
