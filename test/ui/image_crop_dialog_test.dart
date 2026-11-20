import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/widgets/image_crop_dialog.dart';

import '../fixtures/test_images.dart';

/// 400×200 的横向图片：在竖向取景框里 cover 后横向溢出，能拖动。
Future<Uint8List> _widePng(WidgetTester tester) async {
  late Uint8List bytes;
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 400, 200),
      ui.Paint()..color = const Color(0xFF336699),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(400, 200);
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    bytes = data!.buffer.asUint8List();
  });
  return bytes;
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
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump();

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
    expect(find.text('拖动或双指缩放，调整取景框内的区域'), findsOneWidget);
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
