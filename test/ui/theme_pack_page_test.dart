import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/theme_extensions.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/theme_extensions.dart';
import 'package:flowledger/ui/pages/theme_pack_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import 'fake_device_bridge.dart';

const _paper = '''
{
  "schema": 1,
  "id": "paper",
  "name": "纸白",
  "version": 1,
  "light": {"seed": "#123E35"}
}
''';

const _ink = '''
{
  "schema": 1,
  "id": "ink",
  "name": "水墨",
  "version": 1,
  "light": {"seed": "#123E35"}
}
''';

final class _FakeRepository implements ThemeExtensionRepository {
  _FakeRepository()
    : catalog = ThemeCatalog(
        entries: [
          ThemeEntry(
            source: 'assets/themes/paper.json',
            label: '纸白',
            text: _paper,
            tokens: parseThemeTokens(_paper),
            builtin: true,
          ),
        ],
      );

  ThemeCatalog catalog;
  String? importedText;
  String? exportDirectory;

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
  Future<ThemeImport> importText(String text) async {
    importedText = text;
    final tokens = parseThemeTokens(text);
    catalog = ThemeCatalog(
      entries: [
        ...catalog.entries,
        ThemeEntry(
          source: '/themes/${tokens.id}.json',
          label: tokens.name,
          text: text,
          tokens: tokens,
        ),
      ],
    );
    return ThemeImport(catalog: catalog, id: tokens.id);
  }

  @override
  Future<ThemeImport> importPack(Uint8List bytes) async =>
      importText(utf8.decode(bytes));

  @override
  Future<ThemeCatalog> deleteImported(String id) async {
    catalog = ThemeCatalog(
      entries: [
        for (final entry in catalog.entries)
          if (entry.id != id) entry,
      ],
    );
    return catalog;
  }

  @override
  Future<String?> exportFile(String id, String directoryPath) async {
    exportDirectory = directoryPath;
    return '$directoryPath/theme-$id.json';
  }
}

Widget _page({
  required ThemeExtensionService service,
  required FakeDeviceBridge device,
  String? currentId,
  Future<bool> Function(String? id)? onSelected,
  ThemeFontResolver? resolveFont,
}) => MaterialApp(
  theme: buildLedgerTheme(),
  home: ThemePackPage(
    service: service,
    device: device,
    dataDirectory: '/data/ledger',
    currentId: currentId,
    onSelected: onSelected ?? (_) async => true,
    resolveFont: resolveFont,
  ),
);

void main() {
  testWidgets('列出默认与内置主题，应用后回调 id', (tester) async {
    String? picked;
    String? resolved;
    final service = ThemeExtensionService(store: _FakeRepository());
    await service.load();

    await tester.pumpWidget(
      _page(
        service: service,
        device: FakeDeviceBridge(),
        onSelected: (id) async {
          picked = id;
          return true;
        },
        resolveFont: (entry) async {
          resolved = entry?.id;
          return 'flowledger-theme-paper';
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('默认外观'), findsOneWidget);
    expect(find.text('纸白'), findsOneWidget);

    await tester.tap(find.text('纸白'));
    await tester.pumpAndSettle();
    expect(find.text('应用'), findsOneWidget);
    expect(resolved, 'paper');
    final money = tester.widget<Text>(
      find.byKey(const ValueKey('theme-preview-money')).first,
    );
    expect(money.style?.fontFamily, 'flowledger-theme-paper');

    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(picked, 'paper');
  });

  testWidgets('主题预览里的示例卡片铺满预览内容宽度', (tester) async {
    final service = ThemeExtensionService(store: _FakeRepository());
    await service.load();

    await tester.pumpWidget(
      _page(service: service, device: FakeDeviceBridge()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('纸白'));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('theme-preview-card-light'));
    final backdrop = find.byKey(const ValueKey('theme-preview-backdrop-light'));
    expect(card, findsOneWidget);
    expect(backdrop, findsOneWidget);
    expect(
      tester.getSize(card).width,
      greaterThan(tester.getSize(backdrop).width * 0.8),
    );
  });

  testWidgets('导入走 pickThemePack，分享与删除已导入主题', (tester) async {
    final repository = _FakeRepository();
    final device = FakeDeviceBridge()
      ..pickedThemePack = Uint8List.fromList(utf8.encode(_ink));
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await tester.pumpWidget(_page(service: service, device: device));
    await tester.pumpAndSettle();

    await tester.tap(find.text('导入主题'));
    await tester.pumpAndSettle();

    expect(repository.importedText, _ink);
    expect(find.text('水墨'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('theme-pack-share-ink')));
    await tester.pumpAndSettle();
    expect(device.sharedPath, '/data/ledger/theme-ink.json');
    expect(repository.exportDirectory, '/data/ledger');

    await tester.tap(find.byKey(const ValueKey('theme-pack-delete-ink')));
    await tester.pumpAndSettle();
    expect(find.text('删除这份主题包？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.text('水墨'), findsNothing);
  });

  testWidgets('删除当前主题后恢复到默认外观', (tester) async {
    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();
    await service.import(_ink);

    String? picked;
    await tester.pumpWidget(
      _page(
        service: service,
        device: FakeDeviceBridge(),
        currentId: 'ink',
        onSelected: (id) async {
          picked = id;
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('theme-pack-delete-ink')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(picked, isNull);
  });

  testWidgets('自定义主题入口回调并退出主题包页', (tester) async {
    var customized = 0;
    final service = ThemeExtensionService(store: _FakeRepository());
    await service.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ThemePackPage(
                    service: service,
                    device: FakeDeviceBridge(),
                    onSelected: (_) async => true,
                    onCustomize: () => customized++,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
    await tester.pumpAndSettle();
    expect(customized, 1);
    expect(find.byType(ThemePackPage), findsNothing);
  });
}
