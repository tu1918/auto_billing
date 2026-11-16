import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/theme/theme_extension_store.dart';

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

String validTheme(String id, String name) =>
    const JsonEncoder.withIndent('  ').convert({
      'schema': 1,
      'id': id,
      'name': name,
      'version': 1,
      'light': {'seed': '#123E35'},
    });

void main() {
  late Directory temp;
  late ThemeExtensionStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('theme_extensions_test');
    store = ThemeExtensionStore(
      directory: Directory('${temp.path}${Platform.pathSeparator}themes'),
      bundle: _MemoryBundle({
        'assets/themes/paper.json': validTheme('paper', '纸白'),
      }),
      builtinAssets: const ['assets/themes/paper.json'],
    );
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('内置主题随包加载，导入后落盘并能被新实例读回', () async {
    var catalog = await store.load();
    expect(catalog.entries.single.id, 'paper');

    final result = await store.importText(validTheme('ink', '水墨'));
    expect(result.error, isNull);
    expect(
      result.catalog.entries.map((entry) => entry.id),
      containsAll(['paper', 'ink']),
    );

    final reopened = ThemeExtensionStore(
      directory: Directory('${temp.path}${Platform.pathSeparator}themes'),
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    expect((await reopened.load()).entries.single.id, 'ink');
  });

  test('与内置 id 冲突、非法 JSON、删除与导出', () async {
    await store.load();
    expect(
      (await store.importText(validTheme('paper', '覆盖'))).error,
      isNotNull,
    );
    expect((await store.importText('{bad json')).error, isNotNull);

    await store.importText(validTheme('ink', '水墨'));
    final path = await store.exportFile(
      'ink',
      '${temp.path}${Platform.pathSeparator}exports',
    );
    expect(path, isNotNull);
    expect(File(path!).readAsStringSync(), contains('"id": "ink"'));
    expect(
      (await store.deleteImported('ink')).entries.map((entry) => entry.id),
      ['paper'],
    );
  });

  test('内置主题资源都能通过校验', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final asset in builtinThemeAssets) {
      final text = await rootBundle.loadString(asset);
      expect(() => parseThemeTokens(text), returnsNormally, reason: asset);
    }
  });
}
