import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/background_edit_panel.dart';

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
  FakeDeviceBridge device,
) async {
  tester.view.physicalSize = const Size(800, 1600);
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
              child: BackgroundEditPanel(session: session, device: device),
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

  testWidgets('应用背景换成图片后询问是否按背景主色自动配色', (tester) async {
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

    expect(find.text('按背景自动配色？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('background-auto-color-apply')));
    await tester.pumpAndSettle();

    expect(session.draft.tokens.light!.seed, isNot(0xFF123E35));
    expect(session.draft.tokens.dark!.seed, isNot(0xFF9BD4BD));
  });

  testWidgets('自动配色可以选保持当前配色', (tester) async {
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
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }

    await tester.tap(find.byKey(const ValueKey('background-auto-color-keep')));
    await tester.pumpAndSettle();

    expect(session.draft.tokens.light!.seed, 0xFF123E35);
    expect(session.draft.tokens.dark!.seed, 0xFF9BD4BD);
  });

  testWidgets('页面背景可切纯色与跟随应用背景', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..page = ThemePageKind.reports;
    await _pumpPanel(tester, session, FakeDeviceBridge());

    await tester.tap(_modeSegment('background-page-modes', '纯色'));
    await tester.pump();
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]?.background?.color,
      isNotNull,
    );

    await tester.tap(_modeSegment('background-page-modes', '跟随'));
    await tester.pump();
    expect(session.draft.tokens.pages[ThemePageKind.reports], isNull);
  });
}
