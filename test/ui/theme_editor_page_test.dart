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
  Map<ThemeComponentKind, Uint8List> importedComponentImages = const {};

  @override
  Future<ThemeCatalog> load() async => catalog;

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async {
    importedComponentImages = componentImages;
    return importText(text);
  }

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

Future<void> _openEditor(
  WidgetTester tester,
  ThemeExtensionService service,
) async {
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
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await _openEditor(tester, service);

    final name = tester.widget<TextField>(
      find.byKey(const ValueKey('theme-editor-name')),
    );
    expect(name.controller?.text, '纸白');
    expect(find.text('预览式编辑'), findsOneWidget);
    expect(find.text('背景'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('字体'), findsOneWidget);
    expect(find.text('高级选项'), findsOneWidget);
  });

  testWidgets('分组默认收起，点标题才展开', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await _openEditor(tester, service);

    const pick = ValueKey('theme-editor-background-pick');
    const header = ValueKey('theme-editor-section-background');
    expect(find.byKey(pick), findsNothing);

    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    expect(find.byKey(pick), findsOneWidget);

    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    expect(find.byKey(pick), findsNothing);
  });

  testWidgets('常用分组在前，专业设置收在高级选项里', (tester) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await _openEditor(tester, service);

    const order = ['background', 'effects', 'typography'];
    final tops = [
      for (final id in order)
        tester.getTopLeft(find.byKey(ValueKey('theme-editor-section-$id'))).dy,
    ];
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]), reason: '${order[i]} 顺序靠后');
    }

    // 高级分组默认不出现。
    expect(
      find.byKey(const ValueKey('theme-editor-section-palette')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('theme-editor-section-radius')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey('theme-editor-advanced-switch')),
    );
    await tester.pumpAndSettle();

    const advanced = ['palette', 'radius', 'spacing', 'layout', 'brand'];
    final advancedTops = [
      for (final id in advanced)
        tester.getTopLeft(find.byKey(ValueKey('theme-editor-section-$id'))).dy,
    ];
    for (var i = 1; i < advancedTops.length; i++) {
      expect(
        advancedTops[i],
        greaterThan(advancedTops[i - 1]),
        reason: '${advanced[i]} 顺序靠后',
      );
    }

    await tester.tap(
      find.byKey(const ValueKey('theme-editor-section-palette')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-palette-light')));
    await tester.pumpAndSettle();
    expect(find.text('主色 · 按钮与选中态'), findsOneWidget);
    expect(find.text('表面与容器'), findsOneWidget);

    // 配色里的对象分组同样默认收起，点标题才展开。
    expect(find.text('主色'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-palette-primary')),
    );
    await tester.pumpAndSettle();
    expect(find.text('主色'), findsOneWidget);
    expect(find.text('主色前景'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-palette-primary')),
    );
    await tester.pumpAndSettle();
    expect(find.text('主色'), findsNothing);
  });

  testWidgets('组件样式直接在经典场景下方调整并保存到对应亮度', (tester) async {
    tester.view.physicalSize = const Size(800, 12000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await _openEditor(tester, service);

    // 默认选中卡片，面板直接出现在场景下方。
    expect(
      find.byKey(const ValueKey('theme-editor-component-panel')),
      findsOneWidget,
    );
    expect(find.text('调整 · 卡片'), findsOneWidget);

    await tester.drag(
      find.descendant(
        of: find.byKey(const ValueKey('theme-editor-component-card-opacity')),
        matching: find.byType(Slider),
      ),
      const Offset(-120, 0),
    );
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

  testWidgets('组件背景图按组件声明并随主题保存', (tester) async {
    tester.view.physicalSize = const Size(800, 12000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidRedPng;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemePackPage(
          service: service,
          device: device,
          currentId: 'paper',
          onSelected: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-pack-custom')));
    await tester.pumpAndSettle();

    const pick = ValueKey('theme-editor-component-card-image-pick');
    expect(find.byKey(pick), findsOneWidget);
    await tester.tap(find.byKey(pick));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('theme-editor-component-card-image-clear')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    expect(
      repository.importedComponentImages[ThemeComponentKind.card],
      solidRedPng,
    );
    final tokens = parseThemeTokens(repository.importedText!);
    expect(tokens.componentImages[ThemeComponentKind.card], 'card.png');
  });

  testWidgets('最上方选择页面布局并保存', (tester) async {
    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await _openEditor(tester, service);
    await tester.tap(find.byKey(const ValueKey('theme-editor-shell-compact')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-editor-save')));
    await tester.pumpAndSettle();

    final tokens = parseThemeTokens(repository.importedText!);
    expect(tokens.components!.shell, ThemeShell.compact);
  });

  testWidgets('背景纹样入口已移除，背景透明度代替纹样透明度', (tester) async {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeRepository();
    final service = ThemeExtensionService(store: repository);
    await service.load();

    await _openEditor(tester, service);
    await tester.tap(
      find.byKey(const ValueKey('theme-editor-section-background')),
    );
    await tester.pumpAndSettle();

    expect(find.text('背景纹样'), findsNothing);
    expect(find.text('纹样透明度'), findsNothing);
    expect(find.text('背景透明度'), findsOneWidget);
  });
}
