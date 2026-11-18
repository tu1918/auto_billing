import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/theme/theme_extension_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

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

const _fontTheme = '''
{
  "schema": 1,
  "id": "ink",
  "name": "水墨",
  "version": 1,
  "light": {"seed": "#123E35"},
  "typography": {"fontFamily": "Sans", "fontFile": "Sans.ttf"}
}
''';

Uint8List themePack({List<int>? font}) {
  final archive = Archive()
    ..addFile(ArchiveFile.string('theme.json', _fontTheme));
  if (font != null) {
    archive.addFile(ArchiveFile('Sans.ttf', font.length, font));
  }
  return ZipEncoder().encodeBytes(archive);
}

final _fakeFont = [0, 1, 0, 0, 0, 0, 0, 0];

String validTheme(String id, String name) =>
    const JsonEncoder.withIndent('  ').convert({
      'schema': 1,
      'id': id,
      'name': name,
      'version': 1,
      'light': {'seed': '#123E35'},
    });

double _contrast(Color foreground, Color background) {
  final lighter = foreground.computeLuminance() > background.computeLuminance()
      ? foreground
      : background;
  final darker = identical(lighter, foreground) ? background : foreground;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}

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

  test('内置主题资源都能通过校验，且使用三套不同骨架', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final shells = <ThemeShell>{};
    final scales = <double>{};
    for (final asset in builtinThemeAssets) {
      final text = await rootBundle.loadString(asset);
      late final ThemeTokens tokens;
      expect(
        () => tokens = parseThemeTokens(text),
        returnsNormally,
        reason: asset,
      );
      shells.add(tokens.components?.shell ?? ThemeShell.ledger);
      scales.add(tokens.spacing?.scale ?? 1);
    }
    expect(shells, containsAll(ThemeShell.values));
    expect(scales.length, greaterThan(1));
  });

  test('内置三套主题都提供明暗两套调色板', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final asset in builtinThemeAssets) {
      final tokens = parseThemeTokens(await rootBundle.loadString(asset));
      expect(tokens.light, isNotNull, reason: '$asset light');
      expect(tokens.dark, isNotNull, reason: '$asset dark');
    }
  });

  test('内置主题的正文与次要文字在明暗两套下都达到 4.5:1', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final asset in builtinThemeAssets) {
      final tokens = parseThemeTokens(await rootBundle.loadString(asset));
      for (final brightness in Brightness.values) {
        final colors = buildLedgerTheme(brightness, tokens).colorScheme;
        expect(
          _contrast(colors.onSurface, colors.surface),
          greaterThanOrEqualTo(4.5),
          reason: '$asset $brightness onSurface',
        );
        expect(
          _contrast(colors.onSurfaceVariant, colors.surfaceContainerLowest),
          greaterThanOrEqualTo(4.5),
          reason: '$asset $brightness onSurfaceVariant',
        );
      }
    }
  });

  test('zip 主题包把字体落盘，导出时重新打包，删除时一起清掉', () async {
    final result = await store.importPack(themePack(font: _fakeFont));
    expect(result.error, isNull);
    expect(result.id, 'ink');

    final fontFile = File(
      '${temp.path}${Platform.pathSeparator}themes${Platform.pathSeparator}ink.ttf',
    );
    expect(fontFile.existsSync(), isTrue);

    final loaded = await store.load();
    final entry = loaded.entries.firstWhere((item) => item.id == 'ink');
    expect(entry.fontPath, fontFile.absolute.path);
    expect(entry.text, contains('"fontFile": "Sans.ttf"'));
    expect(entry.text, isNot(contains('0, 1, 0, 0')));

    final exported = await store.exportFile('ink', '${temp.path}/exports');
    expect(exported, endsWith('theme-ink.zip'));
    final archive = ZipDecoder().decodeBytes(File(exported!).readAsBytesSync());
    expect(
      archive.files.map((file) => file.name),
      containsAll(['theme.json', 'Sans.ttf']),
    );

    await store.deleteImported('ink');
    expect(fontFile.existsSync(), isFalse);
  });

  test('纯 JSON 不能声明字体文件', () async {
    final plain = _fontTheme.replaceFirst('"id": "ink"', '"id": "plain-font"');
    final result = await store.importText(plain);
    expect(result.error, isNotNull);
    expect(
      File(
        '${temp.path}${Platform.pathSeparator}themes${Platform.pathSeparator}plain-font.json',
      ).existsSync(),
      isFalse,
    );
  });

  test('字体缺失、格式不对或缺少 theme.json 时整包拒绝', () async {
    expect((await store.importPack(themePack())).error, isNotNull);
    expect(
      (await store.importPack(themePack(font: [1, 2, 3, 4]))).error,
      isNotNull,
    );
    final empty = ZipEncoder().encodeBytes(
      Archive()..addFile(ArchiveFile.string('readme.txt', 'x')),
    );
    expect((await store.importPack(empty)).error, isNotNull);
  });
}
