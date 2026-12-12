import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/background_edit_panel.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';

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

Slider _slider(WidgetTester tester, String key) => tester.widget<Slider>(
  find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Slider)),
);

Finder _modeSegment(String key, String label) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(label));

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

Future<void> _selectTarget(WidgetTester tester, String label) async {
  await tester.tap(find.text('全部'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('预设编辑不直接改主题，应用到全部才写入并清页覆盖', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(color: 0xFF336699),
        pages: {
          ThemePageKind.reports: const ThemePageTokens(lightSeed: 0xFF111111),
        },
      ),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    _slider(tester, 'background-preset-opacity').onChanged!(0.55);
    _slider(tester, 'background-preset-blur').onChanged!(16);
    await tester.pump();

    expect(session.draft.tokens.background?.opacity, 1);
    expect(find.textContaining('透明度 55% · 模糊 16'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pump();

    final background = session.draft.tokens.background!;
    expect(background.color, 0xFF336699);
    expect(background.opacity, closeTo(0.55, 0.001));
    expect(background.blur, 16);
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]?.lightSeed,
      0xFF111111,
    );
    expect(session.draft.pageBackgroundBytes, isEmpty);
  });

  testWidgets('预设可以只应用到指定页并保留该页其它覆盖', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(color: 0xFF336699),
        pages: {
          ThemePageKind.reports: const ThemePageTokens(lightSeed: 0xFF111111),
        },
      ),
      editingBrightness: Brightness.light,
    );
    ThemePageKind? selected;
    await _pumpPanel(
      tester,
      session,
      FakeDeviceBridge(),
      onPageSelected: (page) => selected = page,
    );

    await _selectTarget(tester, '报表');
    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pump();

    final page = session.draft.tokens.pages[ThemePageKind.reports]!;
    expect(page.lightSeed, 0xFF111111);
    expect(page.background?.color, 0xFF336699);
    expect(session.draft.tokens.background?.color, 0xFF336699);
    expect(selected, ThemePageKind.reports);
    expect(find.text('已应用到报表页'), findsOneWidget);
  });

  testWidgets('全局图片预设应用到页面时携带图片字节', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(
        background: const ThemeBackground(image: 'background.png'),
        backgroundBytes: solidGrayPng,
      ),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await _selectTarget(tester, '流水');
    await tester.tap(find.byKey(const ValueKey('background-apply')));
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

  testWidgets('跟随主题预设应用到页面会清背景但保留种子', (tester) async {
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
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(_modeSegment('background-preset-modes', '跟随主题'));
    await tester.pump();
    await _selectTarget(tester, '报表');
    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pump();

    expect(
      session.draft.tokens.pages[ThemePageKind.reports]?.background,
      isNull,
    );
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]?.lightSeed,
      0xFF111111,
    );
  });

  testWidgets('预设支持新增、切换和删除', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(background: const ThemeBackground(color: 0xFF336699)),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    expect(find.text('预设 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('background-preset-add')));
    await tester.pump();
    expect(find.text('预设 1'), findsOneWidget);
    expect(find.text('预设 2'), findsOneWidget);

    await tester.tap(find.text('预设 1'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('background-preset-remove')));
    await tester.pump();
    expect(find.text('预设 1'), findsNothing);
    expect(find.text('预设 2'), findsOneWidget);
  });

  testWidgets('自动配色在应用预设时按背景色重算', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    _autoPaletteSwitch(tester).onChanged!(true);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pump();

    expect(session.draft.tokens.background?.color, 0xFF123E35);
    expect(session.draft.tokens.light?.seed, 0xFF123E35);
    expect(session.draft.tokens.dark?.seed, 0xFF123E35);
  });

  testWidgets('背景纯色弹层确认后只更新当前预设', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(find.byKey(const ValueKey('background-preset-color')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('color-hex')), '336699');
    await tester.pump();
    expect(session.draft.tokens.background?.color, isNull);

    await tester.tap(find.byKey(const ValueKey('background-color-confirm')));
    await tester.pumpAndSettle();
    expect(session.draft.tokens.background?.color, isNull);
    expect(find.textContaining('当前预设：纯色 #336699'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pump();
    expect(session.draft.tokens.background?.color, 0xFF336699);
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
}
