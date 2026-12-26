import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_backdrop.dart';

import '../fixtures/test_images.dart';

const _background = Color(0xFFFF0000);
const _oldPageContent = Color(0xFF0000FF);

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

ThemeData _backgroundImageTheme() {
  final tokens = parseThemeTokens('''
{
  "schema": 2, "id": "transition-ghost", "name": "转场", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "background.png", "imageOpacity": 1, "scrimOpacity": 0}
}
''');
  return buildLedgerThemeWithBackground(
    Brightness.light,
    tokens,
    null,
    backgroundImageBytes: solidRedPng,
  ).copyWith(platform: TargetPlatform.iOS);
}

void main() {
  testWidgets('背景图主题下推入二级页：新页面自带不透明背景，不露出旧页面内容', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boundaryKey = GlobalKey();
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          theme: _backgroundImageTheme(),
          builder: (context, child) =>
              LedgerBackdrop(child: child ?? const SizedBox.shrink()),
          home: Scaffold(
            body: ColoredBox(
              color: _oldPageContent,
              child: Center(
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

    await tester.tap(find.text('打开'));
    await tester.pump();
    // Cupertino 转场 500ms：中途时新页面窗口已经滑到屏幕中部。
    await tester.pump(const Duration(milliseconds: 250));
    // 转场中新页面自带的背景副本 + app 层全局背景都在画。
    expect(
      find.byKey(const ValueKey('ledger-backdrop-image')),
      findsNWidgets(2),
    );

    // 新页面滑窗内（x=250）只应看到背景图，不能透出旧页面的蓝色内容。
    expect(
      await _pixelAt(tester, boundaryKey, const Offset(250, 400)),
      _background,
    );
    // 新页面还没盖到的左侧（x=20）仍旧显示旧页面内容（可能被转场阴影压暗一点）。
    final oldPixel = await _pixelAt(tester, boundaryKey, const Offset(20, 400));
    expect(oldPixel.r, 0);
    expect(oldPixel.b, greaterThan(0.9));
  });
  testWidgets('背景图主题下推入二级页：静止后只剩 app 层全局背景，页面 State 不重建', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final navigatorKey = GlobalKey<NavigatorState>();
    final inits = <int>[];

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: _backgroundImageTheme(),
        builder: (context, child) =>
            LedgerBackdrop(child: child ?? const SizedBox.shrink()),
        home: Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => navigatorKey.currentState!.push(
                MaterialPageRoute<void>(
                  builder: (_) => _StateProbePage(inits: inits),
                ),
              ),
              child: const Text('打开'),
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

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // 转场结束：路由自己的背景副本退场，全局背景从 app 层接管（像素一致）。
    expect(find.byKey(const ValueKey('ledger-backdrop-image')), findsOneWidget);
    // 转场过程中反复切换背景层不能把页面 State 重建掉。
    expect(inits, [1]);
  });
}

final class _StateProbePage extends StatefulWidget {
  const _StateProbePage({required this.inits});

  final List<int> inits;

  @override
  State<_StateProbePage> createState() => _StateProbePageState();
}

final class _StateProbePageState extends State<_StateProbePage> {
  @override
  void initState() {
    super.initState();
    widget.inits.add(1);
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.expand());
}
