import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/background_edit_panel.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';

import '../fixtures/test_images.dart';
import 'fake_device_bridge.dart';

ThemeDraft _draft({ThemeBackground? background}) => ThemeDraft(
  tokens: ThemeTokens(
    id: 'custom',
    name: '我的主题',
    version: 1,
    light: const ThemePalette(seed: 0xFF123E35),
    dark: const ThemePalette(seed: 0xFF9BD4BD),
    background: background,
  ),
);

Future<void> _pumpPanel(
  WidgetTester tester,
  ThemeEditSession session,
  FakeDeviceBridge device, {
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
        child: AnimatedBuilder(
          animation: session,
          builder: (context, _) => Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: BackgroundEditPanel(
                session: session,
                device: device,
                onPageSelected: onPageSelected,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _modeSegment(String key, String label) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(label));

void main() {
  testWidgets('应用背景切纯色：写入颜色并清掉图片', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(
          image: 'background.png',
          scrim: 0xFF000000,
        ),
      ),
      editingBrightness: Brightness.light,
    );
    session.previewGlobalBackground(solidGrayPng, 'background.png');
    session.clearBackgroundPreview();
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(_modeSegment('background-global-modes', '纯色'));
    await tester.pump();

    final background = session.draft.tokens.background!;
    expect(background.image, isNull);
    expect(background.scrim, isNull);
    expect(background.color, isNotNull);
    expect(session.draft.backgroundBytes, isNull);
  });

  testWidgets('默认编辑整个应用，并显示当前背景效果摘要', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(background: const ThemeBackground(color: 0xFF336699)),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    expect(find.byKey(const ValueKey('background-scope')), findsOneWidget);
    expect(find.text('整个应用'), findsOneWidget);
    expect(find.text('正在预览整个应用：纯色 #336699'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('background-page-selector')),
      findsNothing,
    );
  });

  testWidgets('切到当前页面时可选择页签并同步真实页面', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    ThemePageKind? selected;
    await _pumpPanel(
      tester,
      session,
      FakeDeviceBridge(),
      onPageSelected: (page) => selected = page,
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-scope')),
        matching: find.text('当前页面'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('background-page-selector')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-page-selector')),
        matching: find.text('规划'),
      ),
    );
    await tester.pumpAndSettle();

    expect(session.page, ThemePageKind.planning);
    expect(selected, ThemePageKind.planning);
    expect(find.text('正在预览规划页：沿用整个应用背景'), findsOneWidget);
  });

  testWidgets('查看整页效果会收起编辑面板', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(
      find.byKey(const ValueKey('background-preview-full-page')),
    );
    await tester.pump();

    expect(session.chromeCollapsed, isTrue);
  });

  testWidgets('手机宽度下背景范围和页面选择不溢出', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(
      tester,
      session,
      FakeDeviceBridge(),
      size: const Size(390, 844),
    );

    expect(tester.takeException(), isNull);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-scope')),
        matching: find.text('当前页面'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('background-page-selector')),
      findsOneWidget,
    );
  });

  testWidgets('背景范围和页面选择使用紧凑标签，效果摘要保持单行', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(
      tester,
      session,
      FakeDeviceBridge(),
      size: const Size(390, 844),
    );

    final scope = find.byKey(const ValueKey('background-scope'));
    expect(
      find.descendant(of: scope, matching: find.byType(ChoiceChip)),
      findsNWidgets(2),
    );
    expect(
      tester
          .getSize(
            find.descendant(
              of: scope,
              matching: find.widgetWithText(ChoiceChip, '整个应用'),
            ),
          )
          .width,
      greaterThanOrEqualTo(88),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('background-effect-text')))
          .maxLines,
      1,
    );

    await tester.tap(find.descendant(of: scope, matching: find.text('当前页面')));
    await tester.pumpAndSettle();

    final pages = find.byKey(const ValueKey('background-page-selector'));
    expect(
      find.descendant(of: pages, matching: find.byType(ChoiceChip)),
      findsNWidgets(6),
    );
    expect(
      tester
          .getSize(
            find.descendant(
              of: pages,
              matching: find.widgetWithText(ChoiceChip, '流水'),
            ),
          )
          .width,
      lessThanOrEqualTo(68),
    );
    final pageChips = find.descendant(
      of: pages,
      matching: find.byType(ChoiceChip),
    );
    // 六个页签在手机宽度下最多折两行；单个 chip 保持紧凑（宽度见上）。
    expect(
      {for (var i = 0; i < 6; i++) tester.getCenter(pageChips.at(i)).dy}.length,
      lessThanOrEqualTo(2),
    );
  });

  testWidgets('应用背景选图片：先裁切再写入', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;
    await _pumpPanel(tester, session, device);

    await tester.tap(_modeSegment('background-global-modes', '图片'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('image-crop-frame')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('image-crop-confirm')));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    expect(session.draft.backgroundBytes, isNotNull);
    expect(session.draft.tokens.background?.image, 'background.png');
  });

  testWidgets('自动配色是内联开关：按当前背景色重算整套配色', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(background: const ThemeBackground(color: 0xFF336699)),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    final toggle = find.byKey(const ValueKey('background-auto-palette'));
    final switchWidget = tester.widget<LedgerSwitchListTile>(toggle);
    expect(switchWidget.value, isFalse);

    switchWidget.onChanged!(true);
    await tester.pump();

    expect(session.draft.tokens.light!.seed, 0xFF336699);
    expect(session.draft.tokens.dark!.seed, 0xFF336699);
  });

  testWidgets('自动配色会用背景主色替换已有显式主色', (tester) async {
    final session = ThemeEditSession(
      initial: const ThemeDraft(
        tokens: ThemeTokens(
          id: 'custom',
          name: '我的主题',
          version: 1,
          light: ThemePalette(seed: 0xFF123E35, primary: 0xFF123E35),
          dark: ThemePalette(seed: 0xFF9BD4BD, primary: 0xFF9BD4BD),
          background: ThemeBackground(color: 0xFFB3472E),
        ),
      ),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    final toggle = find.byKey(const ValueKey('background-auto-palette'));
    tester.widget<LedgerSwitchListTile>(toggle).onChanged!(true);
    await tester.pump();

    final theme = buildLedgerTheme(Brightness.light, session.draft.tokens);
    expect(theme.colorScheme.primary, isNot(const Color(0xFF123E35)));
  });

  testWidgets('壁纸色已写入种子但显式主色残留时仍会重算', (tester) async {
    final session = ThemeEditSession(
      initial: const ThemeDraft(
        tokens: ThemeTokens(
          id: 'custom',
          name: '我的主题',
          version: 1,
          light: ThemePalette(seed: 0xFFB3472E, primary: 0xFF123E35),
          dark: ThemePalette(seed: 0xFFB3472E, primary: 0xFF123E35),
          background: ThemeBackground(color: 0xFFB3472E),
        ),
      ),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    final toggle = find.byKey(const ValueKey('background-auto-palette'));
    tester.widget<LedgerSwitchListTile>(toggle).onChanged!(true);
    await tester.pump();

    final theme = buildLedgerTheme(Brightness.light, session.draft.tokens);
    expect(theme.colorScheme.primary, isNot(const Color(0xFF123E35)));
  });

  testWidgets('自动配色关闭时换图不改配色，开启后跟随背景主色', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidRedPng;
    await _pumpPanel(tester, session, device);

    await tester.tap(_modeSegment('background-global-modes', '图片'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('image-crop-confirm')));
    await tester.pump();
    // 裁切关闭后还要真实解码一张图取主色。
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }

    expect(session.draft.tokens.light!.seed, 0xFF123E35);
    expect(session.draft.tokens.dark!.seed, 0xFF9BD4BD);

    final toggle = find.byKey(const ValueKey('background-auto-palette'));
    tester.widget<LedgerSwitchListTile>(toggle).onChanged!(true);
    await tester.pump();

    expect(session.draft.tokens.light!.seed, isNot(0xFF123E35));
    expect(session.draft.tokens.dark!.seed, isNot(0xFF9BD4BD));
  });

  testWidgets('背景纯色用实时弹层：拖动只预览，完成后才写入', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(find.byKey(const ValueKey('background-global-color')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('background-color-confirm')),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(const ValueKey('color-hex')), '336699');
    await tester.pump();

    expect(session.isPreviewing, isTrue);
    expect(session.draft.tokens.background?.color, isNull);
    expect(session.renderDraft.tokens.background?.color, 0xFF336699);

    await tester.tap(find.byKey(const ValueKey('background-color-confirm')));
    await tester.pumpAndSettle();

    expect(session.isPreviewing, isFalse);
    expect(session.draft.tokens.background?.color, 0xFF336699);
  });

  testWidgets('页面背景可切纯色与跟随应用背景', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..page = ThemePageKind.reports;
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-scope')),
        matching: find.text('当前页面'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_modeSegment('background-page-modes', '纯色'));
    await tester.pump();
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]?.background?.color,
      isNotNull,
    );

    await tester.tap(_modeSegment('background-page-modes', '跟随应用'));
    await tester.pump();
    expect(session.draft.tokens.pages[ThemePageKind.reports], isNull);
  });

  testWidgets('页面背景可调不透明度与毛玻璃模糊', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..page = ThemePageKind.reports;
    session.setPageBackgroundColor(ThemePageKind.reports, 0xFF336699);
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-scope')),
        matching: find.text('当前页面'),
      ),
    );
    await tester.pumpAndSettle();

    final opacity = find.descendant(
      of: find.byKey(const ValueKey('background-page-opacity')),
      matching: find.byType(GlassSlider),
    );
    final blur = find.descendant(
      of: find.byKey(const ValueKey('background-page-blur')),
      matching: find.byType(GlassSlider),
    );
    expect(opacity, findsOneWidget);
    expect(blur, findsOneWidget);

    tester.widget<GlassSlider>(opacity).onChanged!(0.55);
    tester.widget<GlassSlider>(blur).onChanged!(16);
    await tester.pump();

    final background =
        session.draft.tokens.pages[ThemePageKind.reports]!.background!;
    expect(background.color, 0xFF336699);
    expect(background.opacity, closeTo(0.55, 0.001));
    expect(background.blur, 16);
  });

  testWidgets('原始图预览只在首帧重建主题，后续拖动只更新背景层', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    var notifies = 0;
    session.addListener(() => notifies++);

    late ui.Image image;
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(solidGrayPng);
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    });

    session.previewGlobalBackgroundRaw(image, const Rect.fromLTWH(0, 0, 1, 1));
    expect(notifies, 1);
    expect(session.rawBackgroundPreview.value?.page, isNull);
    expect(session.rawBackgroundPreview.value?.image, same(image));

    // 连续拖动只更新 notifier，不再触发整棵主题重建。
    session.previewGlobalBackgroundRaw(image, const Rect.fromLTWH(0, 0, 1, 1));
    expect(notifies, 1);
    expect(session.rawBackgroundPreview.value?.image, same(image));

    session.clearBackgroundPreview();
    expect(notifies, 2);
    expect(session.rawBackgroundPreview.value, isNull);
    image.dispose();
  });
}
