import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/theme_component_controls.dart';
import 'package:flowledger/ui/widgets/theme_edit_panel.dart';

import '../fixtures/test_images.dart';
import 'fake_device_bridge.dart';

ThemeDraft _draft({
  Map<ThemeComponentKind, ThemeComponentStyle> styles = const {},
}) => ThemeDraft(
  tokens: ThemeTokens(
    id: 'custom',
    name: '我的主题',
    version: 1,
    light: const ThemePalette(seed: 0xFF123E35),
    dark: const ThemePalette(seed: 0xFF9BD4BD),
    lightComponentStyles: styles,
  ),
);

Future<void> _pumpPanel(
  WidgetTester tester,
  ThemeEditSession session,
  FakeDeviceBridge device,
) async {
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
              child: ThemeEditPanel(session: session, device: device),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _settlePick(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('全局背景图入口：字节入草稿、种子变灰、组件颜色覆盖被清', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(
        styles: {
          ThemeComponentKind.card: const ThemeComponentStyle(
            background: 0xFF123E35,
            radius: 30,
          ),
        },
      ),
      editingBrightness: Brightness.light,
    );
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;
    await _pumpPanel(tester, session, device);

    await tester.tap(find.byKey(const ValueKey('theme-global-bg-pick')));
    await _settlePick(tester);

    expect(session.draft.backgroundBytes, isNotNull);
    expect(session.draft.tokens.light!.seed, 0xFF808080);
    final card =
        session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]!;
    expect(card.background, isNull);
    expect(card.radius, 30);
  });

  testWidgets('本页背景图入口只写当前页，全局背景不动', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..page = ThemePageKind.reports;
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;
    await _pumpPanel(tester, session, device);

    await tester.tap(find.byKey(const ValueKey('theme-page-bg-pick')));
    await _settlePick(tester);

    expect(
      session.draft.tokens.pages[ThemePageKind.reports]!.background?.image,
      isNotNull,
    );
    expect(session.draft.tokens.background, isNull);
    expect(
      session.draft.pageBackgroundBytes[ThemePageKind.reports],
      isNotNull,
    );
    // 当前页：报表
    expect(find.text('本页：报表'), findsOneWidget);
  });

  testWidgets('种子色板点按写页面覆盖，重置本页清空且按钮禁用态正确', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    final device = FakeDeviceBridge();
    await _pumpPanel(tester, session, device);

    TextButton resetButton() =>
        tester.widget<TextButton>(find.byKey(const ValueKey('theme-page-reset')));
    expect(resetButton().enabled, isFalse);

    await tester.tap(find.byKey(const ValueKey('theme-page-seed-1')));
    await tester.pump();
    expect(
      session.draft.tokens.pages[ThemePageKind.transactions]!.lightSeed,
      0xFF3557A8,
    );
    expect(resetButton().enabled, isTrue);

    await tester.tap(find.byKey(const ValueKey('theme-page-reset')));
    await tester.pump();
    expect(session.draft.tokens.hasPageOverrides(ThemePageKind.transactions),
        isFalse);
    expect(resetButton().enabled, isFalse);
  });

  testWidgets('选中组件时控件读到的是页面覆盖后的样式', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..page = ThemePageKind.reports;
    session.updateStyle(
      ThemeComponentKind.card,
      const ThemeComponentStyle(background: 0xFFAA0000, radius: 5),
    );
    session.select(ThemeComponentKind.card);
    final device = FakeDeviceBridge();
    await _pumpPanel(tester, session, device);

    final controls = tester.widget<ThemeComponentControls>(
      find.byType(ThemeComponentControls),
    );
    expect(controls.style.background, 0xFFAA0000);
    expect(controls.style.radius, 5);
  });
}
