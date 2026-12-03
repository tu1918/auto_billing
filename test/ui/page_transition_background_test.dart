import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_backdrop.dart';

import '../fixtures/test_images.dart';

const _background = Color(0xFFFF0000);

Future<Color> _pixelAt(
  WidgetTester tester,
  Key boundaryKey,
  Offset position,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(boundaryKey),
  );
  late Color color;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
      final x = position.dx.round();
      final y = position.dy.round();
      final offset = (y * image.width + x) * 4;
      color = Color.fromARGB(
        bytes!.getUint8(offset + 3),
        bytes.getUint8(offset),
        bytes.getUint8(offset + 1),
        bytes.getUint8(offset + 2),
      );
    } finally {
      image.dispose();
    }
  });
  return color;
}

void main() {
  testWidgets('二级页转场时全局背景仍显示在路由下方', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tokens = parseThemeTokens('''
{
  "schema": 2, "id": "transition-bg", "name": "转场背景", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {
    "image": "background.png",
    "imageOpacity": 1,
    "scrimOpacity": 0
  }
}
''');
    final theme = buildLedgerThemeWithBackground(
      Brightness.light,
      tokens,
      null,
      backgroundImageBytes: solidRedPng,
    );
    final boundaryKey = GlobalKey();
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          theme: theme,
          builder: (context, child) =>
              LedgerBackdrop(child: child ?? const SizedBox.shrink()),
          home: Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => navigatorKey.currentState!.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(body: SizedBox.expand()),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(solidRedPng),
        tester.element(find.byType(MaterialApp)),
      ),
    );
    await tester.pump();

    expect(
      await _pixelAt(tester, boundaryKey, const Offset(10, 400)),
      _background,
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      await _pixelAt(tester, boundaryKey, const Offset(10, 400)),
      _background,
    );
  });
}
