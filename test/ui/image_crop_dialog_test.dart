import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/widgets/image_crop_dialog.dart';

import '../fixtures/test_images.dart';

/// 400×200 的横向图片：在竖向取景框里 cover 后横向溢出，能拖动。
Future<Uint8List> _widePng(WidgetTester tester) async {
  return _png(tester, width: 400, height: 200);
}

Future<Uint8List> _tallPng(WidgetTester tester) async {
  return _png(tester, width: 200, height: 800);
}

Future<Uint8List> _png(
  WidgetTester tester, {
  required int width,
  required int height,
}) async {
  late Uint8List bytes;
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..color = const Color(0xFF336699),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    bytes = data!.buffer.asUint8List();
  });
  return bytes;
}

Future<void> _settlePreviewImages(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
  }
  await tester.pump();
}

void main() {
  testWidgets('首帧就按整张图摆放，拖动可以换取景位置', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = await _widePng(tester);
    await tester.pumpWidget(
      MaterialApp(home: ImageCropDialog(bytes: bytes, aspectRatio: 0.5)),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    final viewer = tester.widget<InteractiveViewer>(
      find.byKey(const ValueKey('image-crop-viewer')),
    );
    final controller = viewer.transformationController!;
    final before = controller.value.getTranslation().x;

    await tester.timedDrag(
      find.byKey(const ValueKey('image-crop-viewer')),
      const Offset(40, 0),
      const Duration(milliseconds: 80),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();

    expect(controller.value.getTranslation().x, greaterThan(before));
  });

  testWidgets('双指缩小到两边贴边后不再继续缩放', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = await _widePng(tester);
    await tester.pumpWidget(
      MaterialApp(home: ImageCropDialog(bytes: bytes, aspectRatio: 0.5)),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    final viewer = tester.widget<InteractiveViewer>(
      find.byKey(const ValueKey('image-crop-viewer')),
    );
    final controller = viewer.transformationController!;
    final coverScale = controller.value.getMaxScaleOnAxis();
    final center = tester.getCenter(
      find.byKey(const ValueKey('image-crop-viewer')),
    );
    final left = await tester.startGesture(
      center - const Offset(80, 0),
      pointer: 1,
    );
    final right = await tester.startGesture(
      center + const Offset(80, 0),
      pointer: 2,
    );
    await tester.pump();
    for (var distance = 70.0; distance >= 10; distance -= 10) {
      await left.moveTo(center - Offset(distance, 0));
      await right.moveTo(center + Offset(distance, 0));
      await tester.pump();
    }

    expect(controller.value.getMaxScaleOnAxis(), closeTo(coverScale, 0.001));
    await left.up();
    await right.up();
  });

  testWidgets('纵向拖到边界后继续同向拖动，实时预览区域保持不动', (tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = await _tallPng(tester);
    final previews = <Rect>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: bytes,
          aspectRatio: 0.5,
          livePreview: true,
          onRawPreview: (_, source) => previews.add(source),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('image-crop-viewer'))),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(0, -80));
      await tester.pump();
    }
    final bottomBoundary = previews.last;
    expect(bottomBoundary.top, closeTo(400, 0.001));

    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    final updateCount = previews.length;
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      expect(previews.length, updateCount);
    }
    await gesture.up();
  });

  testWidgets('连续小步拖动时裁切位置保持单调，不出现边界抖动', (tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = await _png(tester, width: 432, height: 771);
    final previews = <Rect>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: bytes,
          aspectRatio: 1.488,
          livePreview: true,
          onRawPreview: (_, source) => previews.add(source),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('image-crop-viewer'))),
    );
    await tester.pump();
    for (var i = 0; i < 70; i++) {
      await gesture.moveBy(const Offset(0, 5));
      await tester.pump();
      if (previews.length >= 2) {
        final previous = previews[previews.length - 2].top;
        final current = previews.last.top;
        expect(current, lessThanOrEqualTo(previous + 0.01));
      }
    }
    await gesture.up();
  });

  testWidgets('松手 100ms 后铺到页面预览，触碰立刻回到取景器', (tester) async {
    final previews = <Uint8List>[];
    var dismissed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: solidGrayPng,
          aspectRatio: 0.5,
          onPreview: previews.add,
          onPreviewDismissed: () => dismissed++,
        ),
      ),
    );
    // 等待真实的图片解码。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('image-crop-frame')), findsOneWidget);

    await tester.timedDrag(
      find.byKey(const ValueKey('image-crop-viewer')),
      const Offset(24, 12),
      const Duration(milliseconds: 80),
    );
    // 松手后 100ms 触发预览；编码要真实异步。
    await tester.pump(const Duration(milliseconds: 120));
    await _settlePreviewImages(tester);

    expect(previews, isNotEmpty);
    // 预览态只留真实页面：工具条与可拖动的取景图都收起。
    expect(find.byKey(const ValueKey('image-crop-viewer')), findsNothing);
    expect(find.byKey(const ValueKey('image-crop-confirm')), findsNothing);

    // 触碰一下回到取景器。
    await tester.tap(
      find.byKey(const ValueKey('image-crop-frame')),
      warnIfMissed: false,
    );
    await tester.pump();

    expect(dismissed, 1);
    expect(find.byKey(const ValueKey('image-crop-viewer')), findsOneWidget);
    expect(find.byKey(const ValueKey('image-crop-cancel')), findsOneWidget);
  });

  testWidgets('实时预览：首帧与拖动都会铺到页面，工具条不收起', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previews = <Uint8List>[];
    var dismissed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: solidGrayPng,
          aspectRatio: 0.5,
          livePreview: true,
          onPreview: previews.add,
          onPreviewDismissed: () => dismissed++,
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    // 首帧预览在 post-frame 里编码、解码，再铺到页面。
    await _settlePreviewImages(tester);

    expect(find.byKey(const ValueKey('image-crop-frame')), findsOneWidget);
    expect(find.byKey(const ValueKey('image-crop-viewer')), findsOneWidget);
    expect(find.byKey(const ValueKey('image-crop-confirm')), findsOneWidget);
    expect(previews, isNotEmpty);

    final count = previews.length;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('image-crop-viewer'))),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 80));
    await _settlePreviewImages(tester);

    // 还没松手就应该已经铺过新预览。
    expect(previews.length, greaterThan(count));
    await gesture.up();
    await tester.pump();
    // 实时模式触碰不会退回收起的取景器。
    expect(find.byKey(const ValueKey('image-crop-confirm')), findsOneWidget);
    expect(dismissed, 0);
  });

  testWidgets('实时取景只剩透明拖动区域，不画原来的边框', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: solidGrayPng,
          aspectRatio: 0.5,
          livePreview: true,
          onRawPreview: (_, _) {},
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    final frame = find.byKey(const ValueKey('image-crop-frame'));
    expect(
      find.descendant(
        of: frame,
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration != null,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('背景实时预览回传原图与矩阵，不依赖 PNG 编码', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final raws = <(ui.Image, Rect)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: solidGrayPng,
          aspectRatio: 0.5,
          livePreview: true,
          onRawPreview: (image, source) => raws.add((image, source)),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump();
    expect(raws, isNotEmpty);

    final count = raws.length;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('image-crop-viewer'))),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(raws.length, greaterThan(count));
    await gesture.up();
  });

  testWidgets('实时预览先解码好新裁切图再交给页面', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = await _widePng(tester);
    bool? previewCached;
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: bytes,
          aspectRatio: 0.5,
          livePreview: true,
          onPreview: (preview) {
            final status = PaintingBinding.instance.imageCache.statusForKey(
              MemoryImage(preview),
            );
            previewCached = !status.pending && status.tracked;
          },
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await _settlePreviewImages(tester);

    expect(previewCached, isTrue);
  });

  testWidgets('首帧回传的裁切区域就是取景框里的内容', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = await _widePng(tester);
    final raws = <Rect>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: bytes,
          aspectRatio: 0.5,
          livePreview: true,
          onRawPreview: (_, source) => raws.add(source),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump();

    // 400×200 的图放进 1:2 的取景框：按 cover 只截中间 100×200。
    expect(raws, isNotEmpty);
    expect(raws.first.left, closeTo(150, 0.001));
    expect(raws.first.top, closeTo(0, 0.001));
    expect(raws.first.right, closeTo(250, 0.001));
    expect(raws.first.bottom, closeTo(200, 0.001));
  });

  testWidgets('背景预设取景器显示在上半屏，操作是圆形按钮', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: solidGrayPng,
          aspectRatio: 0.5,
          topHalfCrop: true,
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    final frame = tester.getRect(
      find.byKey(const ValueKey('image-crop-frame')),
    );
    expect(frame.top, greaterThan(0));
    expect(frame.bottom, lessThan(400));
    expect(find.byKey(const ValueKey('image-crop-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('image-crop-confirm')), findsOneWidget);
    expect(find.text('裁切背景图'), findsNothing);
  });

  testWidgets('给了组件矩形时取景框贴在组件位置而不是屏幕中央', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const anchor = Rect.fromLTWH(40, 120, 320, 160);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageCropDialog(
          bytes: solidGrayPng,
          aspectRatio: 2,
          anchorRect: anchor,
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    expect(
      tester.getRect(find.byKey(const ValueKey('image-crop-frame'))),
      anchor,
    );
  });
}
