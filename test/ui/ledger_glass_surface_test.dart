import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:flowledger/ui/widgets/ledger_glass_card.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';

const _glassTheme = '''
{
  "schema": 1,
  "id": "glass",
  "name": "玻璃",
  "version": 1,
  "light": {"seed": "#123E35"},
  "effects": {
    "surfaceOpacity": 0.8,
    "blurSigma": 12,
    "shadowOpacity": 0.2,
    "shadowBlur": 16,
    "shadowOffsetY": 4
  }
}
''';

const _navigationTheme = '''
{
  "schema": 1,
  "id": "nav",
  "name": "导航",
  "version": 1,
  "light": {"seed": "#123E35"},
  "effects": {
    "navigationSurfaceOpacity": 0.9,
    "navigationBlurSigma": 8
  }
}
''';

Widget _page(
  ThemeData theme, {
  bool navigation = false,
  GlassEffectMode mode = GlassEffectMode.regular,
  GlassTuning tuning = GlassTuning.defaults,
}) => MaterialApp(
  theme: theme,
  home: GlassTuningScope(
    notifier: ValueNotifier(tuning),
    child: GlassEffectScope(
      notifier: ValueNotifier(mode),
      child: Scaffold(
        body: Center(
          child: LedgerGlassSurface(
            navigation: navigation,
            color: Colors.blue,
            radius: 20,
            padding: const EdgeInsets.all(8),
            child: const Text('glass'),
          ),
        ),
      ),
    ),
  ),
);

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

Future<ui.Image> _stripeImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 1000, 1000),
    ui.Paint()..color = Colors.black,
  );
  canvas.drawRect(
    const Rect.fromLTWH(250, 475, 500, 50),
    ui.Paint()..color = Colors.red,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(1000, 1000);
  picture.dispose();
  return image;
}

Future<Rect?> _redBounds(RenderRepaintBoundary boundary) async {
  final image = await boundary.toImage(pixelRatio: 1);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final bytes = data!.buffer.asUint8List();
  int? left;
  int? top;
  int? right;
  int? bottom;
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final offset = (y * image.width + x) * 4;
      if (bytes[offset] > 200 &&
          bytes[offset + 1] < 60 &&
          bytes[offset + 2] < 60) {
        left = left == null ? x : (x < left ? x : left);
        top = top == null ? y : (y < top ? y : top);
        right = right == null ? x : (x > right ? x : right);
        bottom = bottom == null ? y : (y > bottom ? y : bottom);
      }
    }
  }
  image.dispose();
  if (left == null) return null;
  return Rect.fromLTRB(
    left.toDouble(),
    top!.toDouble(),
    right!.toDouble() + 1,
    bottom!.toDouble() + 1,
  );
}

void main() {
  testWidgets('默认主题下就是普通纯色表面', (tester) async {
    await tester.pumpWidget(_page(buildLedgerTheme()));
    expect(find.byType(BackdropFilter), findsNothing);
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(LedgerGlassSurface),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.color!.a, 1);
    expect(decoration.boxShadow, isEmpty);
  });

  testWidgets('效果开启后有模糊、透明度与阴影', (tester) async {
    await tester.pumpWidget(
      _page(buildLedgerTheme(Brightness.light, parseThemeTokens(_glassTheme))),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(LedgerGlassSurface),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.color!.a, closeTo(0.8, 0.001));
    expect(decoration.boxShadow, hasLength(1));
    expect(decoration.boxShadow!.single.blurRadius, 16);
    expect(decoration.boxShadow!.single.offset.dy, 4);
  });

  testWidgets('托盘参数不改变普通表面的透明度与模糊', (tester) async {
    BoxDecoration decorationOf(WidgetTester tester) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(LedgerGlassSurface),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return box.decoration as BoxDecoration;
    }

    await tester.pumpWidget(
      _page(
        buildLedgerTheme(),
        tuning: const GlassTuning(offTransparency: 0.25),
      ),
    );
    expect(decorationOf(tester).color!.a, 1);
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.pumpWidget(
      _page(
        buildLedgerTheme(),
        mode: GlassEffectMode.regular,
        tuning: const GlassTuning(blurTransparency: 0.25),
      ),
    );
    await tester.pumpAndSettle();
    expect(decorationOf(tester).color!.a, 1);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('托盘参数不影响普通卡片，卡片只读取自己的组件样式', (tester) async {
    const styledCard = '''
{
  "schema": 2,
  "id": "styled-card",
  "name": "卡片",
  "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {
    "light": {
      "card": {"opacity": 0.6, "blur": 8}
    }
  }
}
''';
    Widget app({
      required ThemeData theme,
      required GlassEffectMode mode,
      required GlassTuning tuning,
    }) => MaterialApp(
      theme: theme,
      home: GlassTuningScope(
        notifier: ValueNotifier(tuning),
        child: GlassEffectScope(
          notifier: ValueNotifier(mode),
          child: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                height: 120,
                child: LedgerGlassCard(child: SizedBox.expand()),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(
      app(
        theme: buildLedgerTheme(),
        mode: GlassEffectMode.regular,
        tuning: GlassTuning.defaults,
      ),
    );
    expect(find.byType(Card), findsOneWidget);
    expect(find.byType(LedgerGlassSurface), findsNothing);

    await tester.pumpWidget(
      app(
        theme: buildLedgerTheme(),
        mode: GlassEffectMode.liquid,
        tuning: const GlassTuning(liquidTransparency: 0.3),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Card), findsOneWidget);
    expect(find.byType(LedgerGlassSurface), findsNothing);

    await tester.pumpWidget(
      app(
        theme: buildLedgerTheme(Brightness.light, parseThemeTokens(styledCard)),
        mode: GlassEffectMode.liquid,
        tuning: const GlassTuning(liquidTransparency: 0.3),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.widget<LedgerGlassSurface>(
      find.byType(LedgerGlassSurface),
    );
    expect(surface.opacity, 0.6);
    expect(surface.blurSigma, 8);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('导航栏效果只作用于导航表面', (tester) async {
    final theme = buildLedgerTheme(
      Brightness.light,
      parseThemeTokens(_navigationTheme),
    );
    DecoratedBox boxOf(WidgetTester tester) => tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(LedgerGlassSurface),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );

    await tester.pumpWidget(_page(theme, navigation: true));
    expect(find.byType(BackdropFilter), findsOneWidget);
    final navigation = boxOf(tester).decoration as BoxDecoration;
    expect(navigation.color!.a, closeTo(0.9, 0.001));

    await tester.pumpWidget(_page(theme));
    expect(find.byType(BackdropFilter), findsNothing);
    final regular = boxOf(tester).decoration as BoxDecoration;
    expect(regular.color!.a, 1);
  });

  testWidgets('实时预览保持比例，比例不一致时裁切而不是压缩', (tester) async {
    final session = _session();
    addTearDown(session.dispose);
    late ui.Image image;
    await tester.runAsync(() async {
      image = await _stripeImage();
    });
    session.previewComponentImageRaw(
      ThemeComponentKind.card,
      image,
      const Rect.fromLTWH(250, 0, 500, 1000),
    );

    const boundaryKey = ValueKey('preview-boundary');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: session,
          child: const RepaintBoundary(
            key: boundaryKey,
            child: Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: LedgerGlassSurface(
                  color: Colors.black,
                  radius: 0,
                  imageKind: ThemeComponentKind.card,
                  child: SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(boundaryKey),
    );
    late Rect? stripe;
    await tester.runAsync(() async {
      stripe = await _redBounds(boundary);
    });

    // 500×1000 的取景裁进 2:1 表面时只保留中央的 500×250，
    // 50px 高的横条应等比显示约 20px，而不是被纵向压成约 5px。
    expect(stripe, isNotNull);
    expect(stripe!.height, greaterThan(10));
    image.dispose();
  });

  testWidgets('实时预览铺满组件表面，不受内容 padding 限制', (tester) async {
    final session = _session();
    addTearDown(session.dispose);
    late ui.Image image;
    await tester.runAsync(() async {
      image = await _stripeImage();
    });
    session.previewComponentImageRaw(
      ThemeComponentKind.card,
      image,
      const Rect.fromLTWH(0, 0, 1000, 1000),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: session,
          child: const Center(
            child: SizedBox(
              width: 200,
              height: 100,
              child: LedgerGlassSurface(
                color: Colors.black,
                radius: 0,
                padding: EdgeInsets.all(16),
                imageKind: ThemeComponentKind.card,
                child: SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final surface = tester.getRect(find.byType(LedgerGlassSurface));
    final preview = tester.getRect(
      find.byKey(const ValueKey('ledger-component-preview-card')),
    );
    expect(preview, surface);
    image.dispose();
  });
}
