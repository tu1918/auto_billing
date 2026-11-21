import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/color_field.dart';

Widget _picker({
  int initial = 0xFF123E35,
  ValueChanged<int>? onChanged,
  ui.Image? pageImage,
  Brightness brightness = Brightness.light,
}) {
  return MaterialApp(
    theme: buildLedgerTheme(brightness),
    home: Scaffold(
      body: SingleChildScrollView(
        child: ColorPickerBody(
          initial: initial,
          showPresets: false,
          onChanged: onChanged,
          pageImage: pageImage,
        ),
      ),
    ),
  );
}

Future<ui.Image> _solidImage(int argb, {int size = 96}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    Paint()..color = Color(argb),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  picture.dispose();
  return image;
}

void main() {
  testWidgets('手动调色用色盘代替色相和饱和度滑杆', (tester) async {
    await tester.pumpWidget(_picker());

    expect(find.byKey(const ValueKey('color-wheel')), findsOneWidget);
    expect(find.text('色相'), findsNothing);
    expect(find.text('饱和度'), findsNothing);
    expect(find.text('明度'), findsOneWidget);
  });

  testWidgets('白昼模式颜色弹窗默认明度为 1', (tester) async {
    await tester.pumpWidget(_picker(initial: 0xFF336699));

    final brightness = tester.widget<Slider>(find.byType(Slider));
    expect(brightness.value, 1);
  });

  testWidgets('暗色模式保留当前颜色的明度', (tester) async {
    await tester.pumpWidget(
      _picker(initial: 0xFF336699, brightness: Brightness.dark),
    );

    final brightness = tester.widget<Slider>(find.byType(Slider));
    expect(brightness.value, closeTo(0.6, 0.001));
  });

  testWidgets('点色盘右侧选出高饱和红色', (tester) async {
    int? changed;
    await tester.pumpWidget(
      _picker(initial: 0xFFFFFFFF, onChanged: (color) => changed = color),
    );

    final wheel = find.byKey(const ValueKey('color-wheel'));
    final rect = tester.getRect(wheel);
    await tester.tapAt(Offset(rect.right - 2, rect.center.dy));
    await tester.pump();

    final color = Color(changed!);
    expect(color.a, 1);
    expect(color.r, greaterThan(0.98));
    expect(color.g, lessThan(0.04));
    expect(color.b, lessThan(0.04));
  });

  testWidgets('颜色弹窗提供页面吸管入口', (tester) async {
    await tester.pumpWidget(_picker());

    expect(find.text('吸管取色'), findsOneWidget);
  });

  testWidgets('吸管从页面快照点取像素并回填颜色', (tester) async {
    final image = await _solidImage(0xFF3366CC);
    addTearDown(image.dispose);
    int? changed;
    await tester.pumpWidget(
      _picker(pageImage: image, onChanged: (color) => changed = color),
    );

    await tester.tap(find.byKey(const ValueKey('color-eyedropper')));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    final canvas = find.byKey(const ValueKey('color-eyedropper-canvas'));
    expect(canvas, findsOneWidget);

    await tester.tapAt(tester.getCenter(canvas));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('color-eyedropper-value')))
          .data,
      '#3366CC',
    );

    await tester.tap(find.byKey(const ValueKey('color-eyedropper-confirm')));
    await tester.pumpAndSettle();
    expect(changed, 0xFF3366CC);
  });

  testWidgets('吸管取消后不写入颜色', (tester) async {
    final image = await _solidImage(0xFFFF0000);
    addTearDown(image.dispose);
    int? changed;
    await tester.pumpWidget(
      _picker(pageImage: image, onChanged: (color) => changed = color),
    );

    await tester.tap(find.byKey(const ValueKey('color-eyedropper')));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('color-eyedropper-canvas'))),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('color-eyedropper-cancel')));
    await tester.pumpAndSettle();

    expect(changed, isNull);
  });

  testWidgets('颜色字段打开弹窗时带上当前页面快照', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: RepaintBoundary(
          child: Scaffold(
            backgroundColor: const Color(0xFFCC4433),
            body: Align(
              alignment: Alignment.topCenter,
              child: ColorField(
                label: '背景色',
                value: 0xFF123E35,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('背景色'));
    await tester.pumpAndSettle();

    final eyedropper = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('color-eyedropper')),
    );
    expect(eyedropper.onPressed, isNotNull);
  });
}
