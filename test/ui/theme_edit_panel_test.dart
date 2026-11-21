import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/theme_component_controls.dart';
import 'package:flowledger/ui/widgets/theme_edit_panel.dart';
import 'package:flowledger/ui/widgets/image_crop_dialog.dart';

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

/// 走完「选图 → 裁切页 → 完成」，返回后图片才会进草稿。
Future<void> _pickAndConfirmCrop(
  WidgetTester tester,
  Key pickKey,
  ThemeEditSession session,
) async {
  await tester.tap(find.byKey(pickKey));
  // 先让 showDialog 建出裁切页，再让真实的图片解码跑完。
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
  expect(find.byKey(const ValueKey('image-crop-frame')), findsOneWidget);
  // 背景与组件共用同一套流程：取景期间托盘让位给页面。
  expect(session.chromeHidden, isTrue);
  await tester.tap(find.byKey(const ValueKey('image-crop-confirm')));
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  // 弹层关闭后调用方还要取色；再给一次真实异步窗口。
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pumpAndSettle();
  expect(session.chromeHidden, isFalse);
}

void main() {
  testWidgets('组件背景图同样先进裁切页再应用', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..select(ThemeComponentKind.assetsCard);
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;
    await _pumpPanel(tester, session, device);

    await _pickAndConfirmCrop(
      tester,
      const ValueKey('theme-image-pick-assetsCard'),
      session,
    );

    expect(
      session.draft.componentImageBytes[ThemeComponentKind.assetsCard],
      isNotNull,
    );
    expect(
      session.draft.tokens.componentImages[ThemeComponentKind.assetsCard],
      'assetsCard.png',
    );
  });

  testWidgets('组件取景预览不在框外压暗蒙版', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..select(ThemeComponentKind.assetsCard);
    final device = FakeDeviceBridge()..pickedBackgroundImage = solidGrayPng;
    await _pumpPanel(tester, session, device);

    await tester.tap(find.byKey(const ValueKey('theme-image-pick-assetsCard')));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    final dialog = tester.widget<ImageCropDialog>(find.byType(ImageCropDialog));
    expect(dialog.scrimOutside, isFalse);
    expect(dialog.onRawPreview, isNotNull);
    expect(dialog.onPreview, isNull);
  });

  testWidgets('自定义种子色写页面覆盖，重置本页清空且按钮禁用态正确', (tester) async {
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

    TextButton resetButton() => tester.widget<TextButton>(
      find.byKey(const ValueKey('theme-page-reset')),
    );
    expect(resetButton().enabled, isFalse);

    await tester.tap(find.byKey(const ValueKey('theme-page-seed-custom')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('color-hex')), '3557A8');
    await tester.tap(find.byKey(const ValueKey('color-confirm')));
    await tester.pumpAndSettle();
    expect(
      session.draft.tokens.pages[ThemePageKind.transactions]!.lightSeed,
      0xFF3557A8,
    );
    expect(resetButton().enabled, isTrue);

    await tester.tap(find.byKey(const ValueKey('theme-page-reset')));
    await tester.pump();
    expect(
      session.draft.tokens.hasPageOverrides(ThemePageKind.transactions),
      isFalse,
    );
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
