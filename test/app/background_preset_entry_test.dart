import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/app/app.dart';
import 'package:flowledger/application/usecases/theme_extensions.dart';
import 'package:flowledger/domain/model/tray_page.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/theme_extensions.dart';
import 'package:flowledger/ui/widgets/background_preset_page.dart';

import 'app_navigation_test.dart' show testBootData;

final class _FakeThemeRepo implements ThemeExtensionRepository {
  _FakeThemeRepo(this.catalog);

  ThemeCatalog catalog;
  int importCalls = 0;
  String? lastText;

  @override
  Future<ThemeCatalog> load() async => catalog;

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async {
    importCalls++;
    lastText = text;
    final tokens = parseThemeTokens(text);
    catalog = ThemeCatalog(
      entries: [
        ...catalog.entries.where((entry) => entry.id != tokens.id),
        ThemeEntry(
          source: 'custom',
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
  Future<ThemeImport> importPack(Uint8List bytes) => throw UnimplementedError();

  @override
  Future<ThemeCatalog> deleteImported(String id) async => catalog;

  @override
  Future<String?> exportFile(String id, String directoryPath) async => null;
}

Future<void> _openBackgroundEntry(WidgetTester tester) async {
  if (find.text('应用背景').evaluate().isEmpty) {
    await tester.dragUntilVisible(
      find.text('应用背景'),
      find.byKey(const ValueKey('settings-list')),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(
    tester.element(find.text('应用背景')),
    alignment: 0.5,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('settings-background-entry')));
  await tester.pumpAndSettle();
}

Finder _presetPage() => find.byType(BackgroundPresetPage);

void main() {
  testWidgets('设置页经我的进入时，应用背景打开可见的背景预设页', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = await testBootData();
    await data.uiPrefs.setTrayPages({TrayPage.accounts});
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('page-tool-mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('my-settings')));
    await tester.pumpAndSettle();
    await _openBackgroundEntry(tester);

    expect(_presetPage(), findsOneWidget);
    expect(find.text('背景预设'), findsOneWidget);
    expect(find.text('添加壁纸'), findsOneWidget);
    // 设置页仍在路由栈里，关掉背景页会回到设置。
    expect(
      find.byKey(const ValueKey('settings-list'), skipOffstage: false),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: _presetPage(), matching: find.byTooltip('取消')),
    );
    await tester.pumpAndSettle();

    expect(_presetPage(), findsNothing);
    expect(find.byKey(const ValueKey('settings-list')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-background-entry')),
      findsOneWidget,
    );
  });

  testWidgets('设置页签进入时系统返回关闭背景预设页，不锁住主壳页面', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')).first);
    await tester.pumpAndSettle();
    await _openBackgroundEntry(tester);

    expect(_presetPage(), findsOneWidget);
    expect(find.text('背景预设'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(_presetPage(), findsNothing);
    expect(
      find.byKey(const ValueKey('settings-background-entry')),
      findsOneWidget,
    );

    // 主壳页面没有被锁进编辑态：托盘仍可切页。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tray-tab-accounts')), findsWidgets);
    expect(
      find.byKey(const ValueKey('settings-background-entry')),
      findsNothing,
    );
  });

  testWidgets('应用背景页应用后保存主题并关闭页面', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const base =
        '{"schema": 4, "id": "ios", "name": "默认主题", "version": 1, '
        '"light": {"seed": "#007AFF"}, "dark": {"seed": "#007AFF"}}';
    final repo = _FakeThemeRepo(
      ThemeCatalog(
        entries: [
          ThemeEntry(
            source: 'ios.json',
            label: '默认主题',
            text: base,
            tokens: parseThemeTokens(base),
            builtin: true,
          ),
        ],
      ),
    );
    final service = ThemeExtensionService(store: repo);
    await service.load();
    final data = await testBootData(themePacks: service);
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')).first);
    await tester.pumpAndSettle();
    await _openBackgroundEntry(tester);
    expect(_presetPage(), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pumpAndSettle();
    expect(find.text('应用到'), findsOneWidget);
    await tester.tap(find.text('全部页面'));
    await tester.pumpAndSettle();

    expect(repo.importCalls, 1);
    expect(repo.lastText, contains('"id":"custom"'));
    expect(_presetPage(), findsNothing);
    expect(find.byKey(const ValueKey('settings-list')), findsOneWidget);
  });
}
