import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/background_preset_page.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';
import 'package:flowledger/ui/widgets/ledger_glass_button.dart';

import '../fixtures/test_images.dart';
import 'fake_device_bridge.dart';

ThemeDraft _draft({
  ThemeBackground? background,
  Uint8List? backgroundBytes,
  Map<ThemePageKind, ThemePageTokens> pages = const {},
}) => ThemeDraft(
  tokens: ThemeTokens(
    id: 'custom',
    name: '我的主题',
    version: 1,
    light: const ThemePalette(seed: 0xFF123E35),
    dark: const ThemePalette(seed: 0xFF9BD4BD),
    background: background,
    pages: pages,
  ),
  backgroundBytes: backgroundBytes,
);

LedgerSwitchListTile _autoPaletteSwitch(WidgetTester tester) =>
    tester.widget<LedgerSwitchListTile>(
      find.byKey(const ValueKey('background-auto-palette')),
    );

GlassSlider _slider(WidgetTester tester, String key) =>
    tester.widget<GlassSlider>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(GlassSlider),
      ),
    );

void _tapGlassButton(WidgetTester tester, String key) =>
    tester.widget<LedgerGlassButton>(find.byKey(ValueKey(key))).onPressed!();

Future<void> _pumpPage(
  WidgetTester tester,
  ThemeEditSession session,
  FakeDeviceBridge device, {
  VoidCallback? onConfirm,
  ValueChanged<ThemePageKind>? onPageSelected,
  Size size = const Size(800, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(),
      home: ThemeEditScope(
        notifier: session,
        child: Scaffold(
          body: BackgroundPresetPage(
            session: session,
            device: device,
            onConfirm: onConfirm,
            onPageSelected: onPageSelected,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pumpAndSettle();
}

Future<void> _selectTarget(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('background-apply')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('预设默认开启配色跟随，应用全部时写入全局并清页背景', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(color: 0xFF336699),
        pages: {
          ThemePageKind.reports: const ThemePageTokens(
            lightSeed: 0xFF111111,
            background: ThemeBackground(color: 0xFF222222),
          ),
        },
      ),
      editingBrightness: Brightness.light,
    );
    var confirmed = false;
    await _pumpPage(
      tester,
      session,
      FakeDeviceBridge(),
      onConfirm: () => confirmed = true,
    );

    expect(_autoPaletteSwitch(tester).value, isTrue);
    expect(find.text('背景预设'), findsOneWidget);
    expect(find.text('预设 1'), findsAtLeast(1));

    await tester.tap(find.byKey(const ValueKey('background-open-wallpaper')));
    await tester.pumpAndSettle();
    _slider(tester, 'background-preset-opacity').onChanged!(0.55);
    _slider(tester, 'background-preset-blur').onChanged!(16);
    _tapGlassButton(tester, 'wallpaper-settings-done');
    await tester.pumpAndSettle();

    await _selectTarget(tester, '全部页面');
    await tester.pump();

    final background = session.draft.tokens.background!;
    expect(background.color, 0xFF336699);
    expect(background.opacity, closeTo(0.55, 0.001));
    expect(background.blur, 16);
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]?.background,
      isNull,
    );
    expect(confirmed, isTrue);
  });

  testWidgets('配色开关在编辑会话内可点击', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(background: const ThemeBackground(color: 0xFF336699)),
      editingBrightness: Brightness.light,
    );
    await _pumpPage(tester, session, FakeDeviceBridge());

    LedgerSwitchListTile tile() =>
        tester.widget<LedgerSwitchListTile>(find.byType(LedgerSwitchListTile));
    expect(tile().value, isTrue);

    await tester.tap(
      find.descendant(
        of: find.byType(LedgerSwitchListTile),
        matching: find.byType(LedgerSwitch),
      ),
    );
    await tester.pumpAndSettle();
    expect(tile().value, isFalse);

    await tester.tap(find.text('配色随背景更新'));
    await tester.pumpAndSettle();
    expect(tile().value, isTrue);
  });

  testWidgets('应用目标可选择单页并保留该页种子', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(background: const ThemeBackground(color: 0xFF336699)),
      editingBrightness: Brightness.light,
    );
    await _pumpPage(tester, session, FakeDeviceBridge());

    await _selectTarget(tester, '规划');
    await tester.pump();

    final page = session.draft.tokens.pages[ThemePageKind.planning]!;
    expect(page.background?.color, 0xFF336699);
    expect(session.draft.tokens.background?.color, 0xFF336699);
  });

  testWidgets('壁纸设置页只改预设，返回后主页面同步显示', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPage(tester, session, FakeDeviceBridge());

    await tester.tap(find.byKey(const ValueKey('background-open-wallpaper')));
    await tester.pumpAndSettle();
    expect(find.text('预设 1'), findsAtLeast(1));

    expect(find.text('#123E35'), findsOneWidget);
    expect(find.text('添加背景图片'), findsOneWidget);
    expect(find.byType(SegmentedButton), findsNothing);

    _tapGlassButton(tester, 'wallpaper-settings-done');
    await tester.pumpAndSettle();
    expect(find.textContaining('背景色 #123E35'), findsAtLeast(1));
    expect(session.draft.tokens.background, isNull);
  });

  testWidgets('壁纸设置不画假内容，预览候选写入编辑会话', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(image: 'background.png'),
        backgroundBytes: solidGrayPng,
      ),
      editingBrightness: Brightness.light,
    );
    var selectedPage = ThemePageKind.settings;
    await _pumpPage(
      tester,
      session,
      FakeDeviceBridge(),
      onPageSelected: (page) => selectedPage = page,
    );

    await tester.tap(find.byKey(const ValueKey('background-open-wallpaper')));
    await tester.pumpAndSettle();

    expect(find.textContaining('12月'), findsNothing);
    expect(find.text('添加小组件'), findsNothing);
    expect(session.renderDraft.backgroundBytes, same(solidGrayPng));
    expect(selectedPage, ThemePageKind.home);
  });

  testWidgets('背景图裁切用独立取景器，不再实时铺满真实页面', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;
    await _pumpPage(tester, session, device);

    await tester.tap(find.byKey(const ValueKey('background-open-wallpaper')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('image-crop-viewer')), findsOneWidget);
    expect(session.chromeHidden, isFalse);
    expect(session.rawBackgroundPreview.value, isNull);

    await tester.tap(find.byKey(const ValueKey('image-crop-confirm')));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();

    expect(session.renderDraft.tokens.background?.image, 'background.png');
    expect(session.renderDraft.backgroundBytes, isNot(same(solidGrayPng)));
  });

  testWidgets('图片预设应用单页时携带字节', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(image: 'background.png'),
        backgroundBytes: solidGrayPng,
      ),
      editingBrightness: Brightness.light,
    );
    await _pumpPage(tester, session, FakeDeviceBridge());

    await _selectTarget(tester, '流水');
    await tester.pump();

    expect(
      session.draft.tokens.pages[ThemePageKind.transactions]?.background?.image,
      'background.png',
    );
    expect(
      session.draft.pageBackgroundBytes[ThemePageKind.transactions],
      same(solidGrayPng),
    );
  });

  testWidgets('纯色预览不再携带旧图片字节', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(image: 'background.png'),
        backgroundBytes: solidGrayPng,
      ),
      editingBrightness: Brightness.light,
    );

    session.previewGlobalBackgroundCandidate(
      const ThemeBackground(color: 0xFF336699),
    );

    expect(session.renderDraft.tokens.background?.image, isNull);
    expect(session.renderDraft.tokens.background?.color, 0xFF336699);
    expect(session.renderDraft.backgroundBytes, isNull);

    session.clearBackgroundPreview();
    expect(session.renderDraft.backgroundBytes, same(solidGrayPng));
  });

  testWidgets('预设支持左右滑动、新增和删除', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(background: const ThemeBackground(color: 0xFF336699)),
      editingBrightness: Brightness.light,
    );
    await _pumpPage(tester, session, FakeDeviceBridge());

    expect(find.text('预设 1'), findsAtLeast(1));
    await tester.tap(find.byKey(const ValueKey('background-preset-add')));
    await tester.pumpAndSettle();
    expect(find.text('预设 2'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(find.text('预设 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('background-preset-remove')));
    await tester.pumpAndSettle();
    expect(find.text('预设 2'), findsNothing);
    expect(find.text('预设 1'), findsAtLeast(1));
  });
}
