import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/infra/parser/page_extension_store.dart';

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
  'description': {
    'fallback': '示例页面',
  },
  'time': {
    'labels': ['支付时间'],
  },
  'orderId': {
    'labels': ['订单号'],
  },
  'flow': {
    'transferWhenAny': <String>[],
  },
  'output': {'layer': 'payment'},
};

void main() {
  late Directory directory;
  late PageExtensionStore store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('page_extensions_test');
    store = PageExtensionStore(
      directory: directory,
      builtinAssets: const [],
    );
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
    expect(result.catalog.revision, greaterThan(first.revision));

    final again = await store.load();
    expect(again.extensions.single.id, 'demo.cashier');
    expect(again.errors, isEmpty);
  });

  test('S-02 非法文件只报错，不影响其它扩展', () async {
    File(
      '${directory.path}${Platform.pathSeparator}broken.json',
    ).writeAsStringSync('{"schema": 1,');
    await store.importText(jsonEncode(extensionJson(id: 'demo.ok')));

    final catalog = await store.load();
    expect(catalog.extensions.single.id, 'demo.ok');
    expect(catalog.errors.single, contains('broken.json'));
  });

  test('S-03 导入非法 JSON 不写盘', () async {
    final result = await store.importText('not json');
    expect(result.error, contains('JSON'));
    final written = directory
        .listSync()
        .whereType<File>()
        .where((file) => !file.path.endsWith('state.json'));
    expect(written, isEmpty);
  });

  test('S-04 id 重复时只保留一份并报错', () async {
    final text = jsonEncode(extensionJson(id: 'demo.dup'));
    File(
      '${directory.path}${Platform.pathSeparator}a.json',
    ).writeAsStringSync(text);
    File(
      '${directory.path}${Platform.pathSeparator}b.json',
    ).writeAsStringSync(text);

    final catalog = await store.load();
    expect(catalog.extensions, hasLength(1));
    expect(catalog.errors.single, contains('重复'));
  });

  test('S-05 匹配条件完全相同的扩展整组停用', () async {
    File(
      '${directory.path}${Platform.pathSeparator}a.json',
    ).writeAsStringSync(jsonEncode(extensionJson(id: 'demo.a')));
    File(
      '${directory.path}${Platform.pathSeparator}b.json',
    ).writeAsStringSync(jsonEncode(extensionJson(id: 'demo.b')));

    final catalog = await store.load();
    expect(catalog.extensions, isEmpty);
    expect(catalog.errors.single, contains('已停用'));
  });

  test('S-05b 条件相同但优先级更高时保留高优先级那份', () async {
    File(
      '${directory.path}${Platform.pathSeparator}a.json',
    ).writeAsStringSync(
      jsonEncode(extensionJson(id: 'demo.base', priority: 100)),
    );
    File(
      '${directory.path}${Platform.pathSeparator}b.json',
    ).writeAsStringSync(
      jsonEncode(extensionJson(id: 'demo.override', priority: 200)),
    );

    final catalog = await store.load();
    expect(catalog.extensions.single.id, 'demo.override');
    expect(catalog.errors, isEmpty);
  });

  test('S-06 超过 64KB 的文件拒绝加载', () async {
    File(
      '${directory.path}${Platform.pathSeparator}big.json',
    ).writeAsStringSync('x' * (64 * 1024 + 1));

    final catalog = await store.load();
    expect(catalog.extensions, isEmpty);
    expect(catalog.errors.single, contains('64KB'));
  });

  test('S-07 内置适配文件已打进资源包', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final catalog = await PageExtensionStore(
      directory: directory,
    ).load();

    expect(catalog.extensions, hasLength(4));
    expect(catalog.errors, isEmpty);
  });
}
