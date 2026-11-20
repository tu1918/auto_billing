import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/theme/image_crop.dart';

void main() {
  test('coverPlacement 以较长边铺满并居中', () {
    final placement = coverPlacement(
      const Size(400, 200),
      const Size(100, 100),
    );
    expect(placement.scale, 0.5);
    expect(placement.offset, const Offset(-50, 0));
  });

  testWidgets('encodeCroppedPng 保持裁切比例并限制长边', (tester) async {
    await tester.runAsync(() async {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 400, 300),
        Paint()..color = const Color(0xFF336699),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(400, 300);
      picture.dispose();
      final bytes = await encodeCroppedPng(
        image,
        sourceRect: const Rect.fromLTWH(0, 0, 400, 300),
        maxEdge: 100,
      );
      image.dispose();
      expect(bytes, isNotNull);
      final codec = await instantiateImageCodec(bytes!);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 100);
      expect(frame.image.height, 75);
      frame.image.dispose();
      codec.dispose();
    });
  });
}
