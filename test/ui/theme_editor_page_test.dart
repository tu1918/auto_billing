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

  @override
  Future<ThemeCatalog> load() async => catalog;

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
  }) async => importText(text);

  @override
  Future<ThemeImport> importText(String text) async {
    importedText = text;
    final tokens = parseThemeTokens(text);
    catalog = ThemeCatalog(
      entries: [
        for (final entry in catalog.entries)
          if (entry.id != tokens.id) entry,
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
  Future<ThemeCatalog> deleteImported(String id) async => catalog;

  @override
  Future<String?> exportFile(String id, String directoryPath) async => null;
}

void main() {
  testWidgets('自定义主题页保存全部参数并立即应用', (tester) async {
    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();
    String? picked;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemePackPage(
          service: service,
          device: FakeDeviceBridge(),
          currentId: 'paper',
          onSelected: (id) async {
            picked = id;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
    await tester.pumpAndSettle();
    expect(find.text('自定义主题'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('theme-editor-name')),
      '我的夏季主题',
    );
    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    expect(picked, 'custom');
    final imported = parseThemeTokens(repository.importedText!);
    expect(imported.id, 'custom');
    expect(imported.name, '我的夏季主题');
    expect(imported.light, isNotNull);
    expect(imported.dark, isNotNull);
    expect(service.tokensOf('custom'), isNotNull);
    expect(find.text('已应用自定义主题'), findsOneWidget);
  });

  testWidgets('编辑器打开时从当前主题作为起点', (tester) async {
    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemePackPage(
          service: service,
          device: FakeDeviceBridge(),
          currentId: 'paper',
          onSelected: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
    await tester.pumpAndSettle();

    final name = tester.widget<TextField>(
      find.byKey(const ValueKey('theme-editor-name')),
    );
    expect(name.controller?.text, '纸白');
    expect(find.text('实时预览'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('背景'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('背景'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('间距与卡片宽度'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('间距与卡片宽度'), findsOneWidget);
  });

  testWidgets('组件样式入口保存到主题包的对应亮度', (tester) async {
    tester.view.physicalSize = const Size(800, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemePackPage(
          service: service,
          device: FakeDeviceBridge(),
          onSelected: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-component-card')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const ValueKey('component-style-card-opacity')),
      const Offset(-60, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('component-style-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    final tokens = parseThemeTokens(repository.importedText!);
    expect(
      tokens.lightComponentStyles[ThemeComponentKind.card]!.opacity,
      isNotNull,
    );
    expect(tokens.darkComponentStyles[ThemeComponentKind.card], isNull);
  });
}
