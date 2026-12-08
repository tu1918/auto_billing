import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/theme_extensions.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/theme_extensions.dart';

const sample = '''
{
  "schema": 1,
  "id": "ink",
  "name": "水墨",
  "version": 1,
  "light": {"seed": "#123E35"}
}
''';

const defaultSample = '''
{
  "schema": 1,
  "id": "ios",
  "name": "默认主题",
  "version": 1,
  "light": {"seed": "#007AFF"}
}
''';

final class _FakeRepository implements ThemeExtensionRepository {
  ThemeCatalog catalog = ThemeCatalog(
    entries: [
      ThemeEntry(
        source: 'assets/themes/ios.json',
        label: '默认主题',
        text: defaultSample,
        tokens: parseThemeTokens(defaultSample),
        builtin: true,
      ),
      ThemeEntry(
        source: 'assets/themes/ink.json',
        label: '水墨',
        text: sample,
        tokens: parseThemeTokens(sample),
        builtin: true,
      ),
    ],
  );
  ThemeImport? importResult;
  ThemeCatalog? deleteResult;

  @override
  Future<ThemeCatalog> load() async => catalog;

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async => importText(text);

  @override
  Future<ThemeImport> importText(String text) async =>
      importResult ?? ThemeImport(catalog: catalog);

  @override
  Future<ThemeImport> importPack(Uint8List bytes) async =>
      importText(utf8.decode(bytes));

  @override
  Future<ThemeCatalog> deleteImported(String id) async =>
      deleteResult ?? catalog;

  @override
  Future<String?> exportFile(String id, String directoryPath) async =>
      '$directoryPath/theme-$id.json';
}

void main() {
  test('空 id 使用默认主题，未知 id 回落 null', () async {
    final service = ThemeExtensionService(store: _FakeRepository());
    await service.load();
    expect(service.tokensOf('ink'), isNotNull);
    expect(service.tokensOf('missing'), isNull);
    expect(service.tokensOf(null)?.id, defaultThemeId);
  });

  test('导入与删除后刷新内存缓存并转发仓库', () async {
    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    final next = ThemeCatalog(
      entries: [
        ...repository.catalog.entries,
        ThemeEntry(
          source: '/themes/ink.json',
          label: '水墨',
          text: sample,
          tokens: parseThemeTokens(sample),
        ),
      ],
    );
    repository.importResult = ThemeImport(catalog: next, id: 'ink');
    final imported = await service.import(sample);
    expect(imported.id, 'ink');
    expect(service.entries, same(next.entries));

    repository.deleteResult = const ThemeCatalog();
    await service.delete('ink');
    expect(service.entries, isEmpty);
  });

  test('已选主题不存在时 resolveThemeId 回落 null', () async {
    final service = ThemeExtensionService(store: _FakeRepository());
    await service.load();
    expect(resolveThemeId('ink', service), 'ink');
    expect(resolveThemeId('deleted', service), isNull);
    expect(resolveThemeId(null, service), isNull);
    expect(resolveThemeId('ink', null), isNull);
  });
}
