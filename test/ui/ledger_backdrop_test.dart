import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/ledger_backdrop.dart';

import '../fixtures/test_images.dart';

ThemeEditSession _session() => ThemeEditSession(
  initial: const ThemeDraft(
    tokens: ThemeTokens(
      id: 'custom',
      name: '我的主题',
      version: 1,
      light: ThemePalette(seed: 0xFF123E35),
      dark: ThemePalette(seed: 0xFF9BD4BD),
    ),
  ),
  editingBrightness: Brightness.light,
);

/// 4 象限不同颜色的原图：四角颜色可直接用来判断画的是哪一块。
Future<ui.Image> _quadrants(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  void quadrant(double left, double top, Color color) => canvas.drawRect(
    Rect.fromLTWH(left, top, width / 2, height / 2),
    ui.Paint()..color = color,
  );
  quadrant(0, 0, const Color(0xFFFF0000));
  quadrant(width / 2, 0, const Color(0xFF00FF00));
  quadrant(0, height / 2, const Color(0xFF0000FF));
  quadrant(width / 2, height / 2, const Color(0xFFFFFF00));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<Color> _pixelAt(RenderRepaintBoundary boundary, Offset point) async {
  final image = await boundary.toImage(pixelRatio: 1);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final offset = (point.dy.round() * image.width + point.dx.round()) * 4;
  final bytes = data!.buffer.asUint8List();
  image.dispose();
  return Color.fromARGB(
    bytes[offset + 3],
    bytes[offset],
    bytes[offset + 1],
    bytes[offset + 2],
  );
}

/// 只看色相主导通道，避免背景压暗与透明度影响判断。
void _expectHue(Color color, String channel) {
  final r = color.r;
  final g = color.g;
  final b = color.b;
  final dominant = switch (channel) {
    'r' => r > g + 0.1 && r > b + 0.1,
    'g' => g > r + 0.1 && g > b + 0.1,
    'b' => b > r + 0.1 && b > g + 0.1,
    _ => r > b + 0.1 && g > b + 0.1,
  };
  expect(dominant, isTrue, reason: '期望 $channel 主导，实际 $color');
}

void main() {
  testWidgets('同路径背景文件被覆盖后重建使用新图片', (tester) async {
    tester.view.physicalSize = const Size(100, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final directory = Directory.systemTemp.createTempSync(
      'ledger_backdrop_reload',
    );
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    final file = File(
      '${directory.path}${Platform.pathSeparator}background.png',
    );
    file.writeAsBytesSync(solidRedPng, flush: true);

    ThemeTokens themeTokens(int version) => parseThemeTokens('''
{
  "schema": 2, "id": "reload", "name": "刷新", "version": $version,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png", "scrimOpacity": 0}
}
''');
    ThemeData theme(int version) => buildLedgerThemeWithBackground(
      Brightness.light,
      themeTokens(version),
      null,
      backgroundImagePath: file.path,
    );
    Widget app(int version) => MaterialApp(
      theme: theme(version),
      themeAnimationDuration: Duration.zero,
      home: const LedgerBackdrop(child: SizedBox.expand()),
    );

    await tester.pumpWidget(app(1));
    await tester.pump();
    final imageFinder = find.byKey(const ValueKey('ledger-backdrop-image'));
    final before = tester.widget<Image>(imageFinder).image;

    file.writeAsBytesSync(solidGrayPng, flush: true);
    await tester.pumpWidget(app(2));
    await tester.pump();

    final after = tester.widget<Image>(imageFinder).image;
    expect(after, isNot(equals(before)));
  });

  testWidgets('原始图预览直接画到背景层，清掉后回到普通背景', (tester) async {
    final session = _session();
    addTearDown(session.dispose);
    late ui.Image image;
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(solidGrayPng);
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    });

    session.previewGlobalBackgroundRaw(image, const Rect.fromLTWH(0, 0, 1, 1));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: session,
          child: LedgerBackdrop(
            editSession: session,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();

    final raw = find.byKey(const ValueKey('ledger-backdrop-preview'));
    expect(raw, findsOneWidget);

    session.clearBackgroundPreview();
    await tester.pump();
    expect(raw, findsNothing);

    image.dispose();
  });

  testWidgets('预览层按取景框对应的原图区域铺满背景', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = _session();
    addTearDown(session.dispose);
    late ui.Image image;
    await tester.runAsync(() async {
      image = await _quadrants(1000, 2000);
    });

    // 取景框只框住原图中间一半，四角仍是四种颜色。
    const source = Rect.fromLTWH(250, 500, 500, 1000);
    session.previewGlobalBackgroundRaw(image, source);

    const key = ValueKey('probe');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: RepaintBoundary(
          key: key,
          child: LedgerBackdrop(
            editSession: session,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    late Map<String, Color> colors;
    await tester.runAsync(() async {
      colors = {
        'tl': await _pixelAt(boundary, const Offset(100, 200)),
        'tr': await _pixelAt(boundary, const Offset(300, 200)),
        'bl': await _pixelAt(boundary, const Offset(100, 600)),
        'br': await _pixelAt(boundary, const Offset(300, 600)),
      };
    });
    debugPrint('preview colors = $colors');

    _expectHue(colors['tl']!, 'r');
    _expectHue(colors['tr']!, 'g');
    _expectHue(colors['bl']!, 'b');
    _expectHue(colors['br']!, 'yellow');
    image.dispose();
  });

  testWidgets('背景层应用透明度与毛玻璃模糊', (tester) async {
    final tokens = parseThemeTokens('''
{
  "schema": 5, "id": "frosted", "name": "磨砂", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"color": "#336699", "opacity": 0.65, "blur": 14}
}
''');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, tokens),
        home: const LedgerBackdrop(child: SizedBox.expand()),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('ledger-backdrop-blur')), findsOneWidget);
    final opacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('ledger-backdrop-opacity')),
    );
    expect(opacity.opacity, closeTo(0.65, 0.001));
  });
}
