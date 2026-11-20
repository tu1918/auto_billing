import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/theme_extensions.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/theme_extensions.dart';
import 'package:flowledger/ui/pages/theme_pack_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import '../fixtures/test_images.dart';
import 'fake_device_bridge.dart';

final class RecordingThemeRepository implements ThemeExtensionRepository {
  ThemeCatalog catalog = const ThemeCatalog();
  String? importedText;
  Uint8List? backgroundImage;

  @override
  Future<ThemeCatalog> load() async => catalog;

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async {
    importedText = text;
    this.backgroundImage = backgroundImage;
    final tokens = parseThemeTokens(text);
    catalog = ThemeCatalog(
      entries: [
        ThemeEntry(
          source: '/tmp/${tokens.id}.json',
          label: tokens.name,
          text: text,
          tokens: tokens,
        ),
      ],
    );
    return ThemeImport(catalog: catalog, id: tokens.id);
  }

  @override
  Future<ThemeImport> importText(String text) => importTheme(text);

  @override
  Future<ThemeImport> importPack(Uint8List bytes) async =>
      importTheme(utf8.decode(bytes));

  @override
  Future<ThemeCatalog> deleteImported(String id) async => catalog;

  @override
  Future<String?> exportFile(String id, String directoryPath) async => null;
}

Future<void> _openEditor(
  WidgetTester tester,
  ThemeExtensionService service,
  FakeDeviceBridge device, {
  String? currentId,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(),
      home: ThemePackPage(
        service: service,
        device: device,
        currentId: currentId,
        onSelected: (_) async => true,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
  await tester.pumpAndSettle();
}

Future<void> _expandBackgroundSection(WidgetTester tester) async {
  await tester.tap(
    find.byKey(const ValueKey('theme-editor-section-background')),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('选择图片后出现候选色，保存时把图片字节交给主题服务', (tester) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = RecordingThemeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidRedPng;

    await _openEditor(tester, service, device);
    await _expandBackgroundSection(tester);
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-background-pick')),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(device.pickBackgroundImageCount, 1);
    expect(
      find.byKey(const ValueKey('theme-editor-background-palette')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('theme-editor-background-swatch-0')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    expect(repository.backgroundImage, solidRedPng);
    final tokens = parseThemeTokens(repository.importedText!);
    expect(tokens.background!.image, 'background.png');
    expect(tokens.light!.seed, 0xFFFF0000);
    expect(tokens.dark!.seed, 0xFFFF0000);
  });

  testWidgets('黑白背景图重设中性种子色并清掉组件级颜色覆盖', (tester) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const text = '''
{
  "schema": 2, "id": "line-art", "name": "线稿", "version": 1,
  "light": {"seed": "#123E35"},
  "dark": {"seed": "#9BD4BD"},
  "componentStyles": {
    "light": {"button": {"background": "#123E35", "radius": 30}}
  }
}
''';
    final tokens = parseThemeTokens(text);
    final repository = RecordingThemeRepository()
      ..catalog = ThemeCatalog(
        entries: [
          ThemeEntry(
            source: '/tmp/line-art.json',
            label: tokens.name,
            text: text,
            tokens: tokens,
          ),
        ],
      );
    final service = ThemeExtensionService(store: repository);
    await service.load();
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;

    await _openEditor(tester, service, device, currentId: 'line-art');
    await _expandBackgroundSection(tester);
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-background-pick')),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    final saved = parseThemeTokens(repository.importedText!);
    expect(saved.light!.seed, 0xFF808080);
    expect(saved.dark!.seed, 0xFF808080);
    final button = saved.lightComponentStyles[ThemeComponentKind.button];
    expect(button?.background, isNull);
    expect(button?.radius, 30);
  });

  testWidgets('背景图文件丢失时编辑器清除图片声明，保存不再报错', (tester) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const text = '''
{
  "schema": 2, "id": "bg-lost", "name": "带图", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png"}
}
''';
    final repository = RecordingThemeRepository();
    final tokens = parseThemeTokens(text);
    repository.catalog = ThemeCatalog(
      entries: [
        ThemeEntry(
          source: '/tmp/bg-lost.json',
          label: tokens.name,
          text: text,
          tokens: tokens,
          backgroundPath: '/definitely/missing/background.png',
        ),
      ],
    );
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemePackPage(
          service: service,
          device: FakeDeviceBridge(),
          currentId: 'bg-lost',
          onSelected: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    expect(repository.backgroundImage, isNull);
    expect(
      parseThemeTokens(repository.importedText!).background?.image,
      isNull,
    );
  });

  testWidgets('清除背景图后保存不再携带图片', (tester) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = RecordingThemeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidRedPng;

    await _openEditor(tester, service, device);
    await _expandBackgroundSection(tester);
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-background-pick')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-background-clear')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    expect(repository.backgroundImage, isNull);
    expect(
      parseThemeTokens(repository.importedText!).background?.image,
      isNull,
    );
  });
}
