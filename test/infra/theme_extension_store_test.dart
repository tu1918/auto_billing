import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/theme/theme_extension_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import '../fixtures/test_images.dart';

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

  test('内置主题都提供明暗两套调色板', () async {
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

  test('导入带背景图的主题后落盘、导出 zip 再导回', () async {
    final dir = await Directory.systemTemp.createTemp('theme-bg');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );

    final result = await store.importTheme(
      _bgText('bg', 'background.png'),
      backgroundImage: pngHeader(),
    );
    expect(result.error, isNull);
    final entry = (await store.load()).entries.single;
    expect(entry.backgroundPath, isNotNull);
    expect(File(entry.backgroundPath!).existsSync(), isTrue);

    final exported = await store.exportFile('bg', '${dir.path}/out');
    expect(exported, endsWith('.zip'));
    final archive = ZipDecoder().decodeBytes(File(exported!).readAsBytesSync());
    expect(archive.files.map((f) => f.name), contains('background.png'));

    final reopened = ThemeExtensionStore(
      directory: Directory('${dir.path}/other'),
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    final imported = await reopened.importPack(
      File(exported).readAsBytesSync(),
    );
    expect(imported.error, isNull);
    expect((await reopened.load()).entries.single.backgroundPath, isNotNull);
  });

  test('导入带组件背景图的主题后落盘、导出 zip 再导回', () async {
    final dir = await Directory.systemTemp.createTemp('theme-component-bg');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    const text = '''
{
  "schema": 2, "id": "ci", "name": "组件图", "version": 1,
  "light": {"seed": "#123E35"},
  "componentImages": {
    "card": "card.png",
    "button": "button.png",
    "listTile": "listTile.png",
    "navigation": "navigation.png"
  }
}
''';
    final images = {
      for (final kind in const [
        ThemeComponentKind.card,
        ThemeComponentKind.button,
        ThemeComponentKind.listTile,
        ThemeComponentKind.navigation,
      ])
        kind: pngHeader(),
    };
    final result = await store.importTheme(text, componentImages: images);
    expect(result.error, isNull);
    final entry = (await store.load()).entries.single;
    expect(entry.componentImagePaths.keys, containsAll(images.keys));
    for (final path in entry.componentImagePaths.values) {
      expect(File(path).existsSync(), isTrue);
    }

    final exported = await store.exportFile('ci', '${dir.path}/out');
    expect(exported, endsWith('.zip'));
    final archive = ZipDecoder().decodeBytes(File(exported!).readAsBytesSync());
    expect(
      archive.files.map((file) => file.name),
      containsAll(['card.png', 'button.png', 'listTile.png', 'navigation.png']),
    );

    final reopened = ThemeExtensionStore(
      directory: Directory('${dir.path}/other'),
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    final imported = await reopened.importPack(
      File(exported).readAsBytesSync(),
    );
    expect(imported.error, isNull);
    final again = (await reopened.load()).entries.single;
    expect(again.componentImagePaths.keys, containsAll(images.keys));

    await store.deleteImported('ci');
    for (final path in entry.componentImagePaths.values) {
      expect(File(path).existsSync(), isFalse);
    }
  });

  test('JSON-only 和 zip 缺图都拒绝，删除会清掉背景文件', () async {
    final dir = await Directory.systemTemp.createTemp('theme-bg-errors');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    expect(
      (await store.importTheme(_bgText('bg2', 'background.png'))).error,
      isNotNull,
    );

    final result = await store.importTheme(
      _bgText('bg2', 'background.png'),
      backgroundImage: pngHeader(),
    );
    expect(result.error, isNull);
    final path = (await store.load()).entries.single.backgroundPath!;
    await store.deleteImported('bg2');
    expect(File(path).existsSync(), isFalse);
  });

  test('背景图超过 4MB、magic 与扩展名不符、声明与字节不一致都拒绝', () async {
    final dir = await Directory.systemTemp.createTemp('theme-bg-limits');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );

    final oversized = Uint8List(4 * 1024 * 1024 + 1)
      ..setRange(0, 8, pngHeader());
    expect(
      (await store.importTheme(
        _bgText('big', 'background.png'),
        backgroundImage: oversized,
      )).error,
      isNotNull,
    );

    expect(
      (await store.importTheme(
        _bgText('wrong', 'background.jpg'),
        backgroundImage: pngHeader(),
      )).error,
      isNotNull,
    );

    const withoutImage = '''
{
  "schema": 2, "id": "undeclared", "name": "未声明", "version": 1,
  "light": {"seed": "#123E35"}
}
''';
    expect(
      (await store.importTheme(
        withoutImage,
        backgroundImage: pngHeader(),
      )).error,
      isNotNull,
    );
  });

  test('zip 里多个 theme.json 被拒', () async {
    final dir = await Directory.systemTemp.createTemp('theme-bg-duplicate');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    final archive = Archive()
      ..addFile(
        ArchiveFile.string('theme.json', _bgText('dup', 'background.png')),
      )
      ..addFile(
        ArchiveFile.string('theme.json', _bgText('dup', 'background.png')),
      );
    final result = await store.importPack(ZipEncoder().encodeBytes(archive));
    expect(result.error, isNotNull);
  });

  test('页面背景图：声明必须带字节，字节必须带声明，落盘可读且删除清理', () async {
    final dir = await Directory.systemTemp.createTemp('theme-page-bg');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );

    final missing = await store.importTheme(_pageText('pb1'));
    expect(missing.error, '带页面背景图的主题请导入 zip 主题包');

    final undeclared = await store.importTheme(
      _pageText('pb1'),
      pageBackgroundImages: {
        ThemePageKind.transactions: pngHeader(),
      },
    );
    expect(undeclared.error, '主题没有声明页面背景图 transactions');

    final wrongExt = await store.importTheme(
      _pageText('pb1'),
      pageBackgroundImages: {ThemePageKind.reports: pngHeader()},
    );
    expect(wrongExt.error, isNull); // 声明 reports.png，PNG 字节扩展名一致
    final entry = wrongExt.catalog.entries
        .firstWhere((candidate) => candidate.id == 'pb1');
    final pagePath = entry.pageBackgroundPaths[ThemePageKind.reports]!;
    expect(File(pagePath).existsSync(), isTrue);

    await store.deleteImported('pb1');
    expect(File(pagePath).existsSync(), isFalse);
  });

  test('zip 主题包带页面背景图可导入导出', () async {
    final dir = await Directory.systemTemp.createTemp('theme-page-zip');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    final archive = Archive()
      ..addFile(ArchiveFile.string('theme.json', _pageText('pbzip')))
      ..addFile(
        ArchiveFile('reports.png', solidRedPng.length, solidRedPng),
      );
    final result = await store.importPack(
      ZipEncoder().encodeBytes(archive),
    );
    expect(result.error, isNull);
    final entry = result.catalog.entries
        .firstWhere((candidate) => candidate.id == 'pbzip');
    final pagePath = entry.pageBackgroundPaths[ThemePageKind.reports];
    expect(pagePath, isNotNull);
    expect(File(pagePath!).existsSync(), isTrue);

    final exported = await store.exportFile(
      'pbzip',
      '${dir.path}${Platform.pathSeparator}out',
    );
    expect(exported, isNotNull);
    expect(exported!.endsWith('.zip'), isTrue);
  });
  test('页面背景图声明 .jpeg 时按 jpg 归一化接受', () async {
    final dir = await Directory.systemTemp.createTemp('theme-page-jpeg');
    addTearDown(() => dir.delete(recursive: true));
    final store = ThemeExtensionStore(
      directory: dir,
      bundle: _MemoryBundle(const {}),
      builtinAssets: const [],
    );
    const text = '''
{
  "schema": 4, "id": "pjpeg", "name": "jpeg", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"background": {"image": "reports.jpeg"}}}
}
''';
    final jpegBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0]);
    final result = await store.importTheme(
      text,
      pageBackgroundImages: {ThemePageKind.reports: jpegBytes},
    );
    expect(result.error, isNull);
  });
}

String _pageText(String id) =>
    '''
{
  "schema": 4, "id": "$id", "name": "$id", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"background": {"image": "reports.png"}}}
}
''';

String _bgText(String id, String image) =>
    '''
{
  "schema": 2, "id": "$id", "name": "$id", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "$image"}
}
''';
