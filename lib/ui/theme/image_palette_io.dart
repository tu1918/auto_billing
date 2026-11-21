import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../domain/theme/image_palette.dart';

/// 解码图片并提取主色；解码失败返回空列表。
Future<List<int>> imagePaletteFromBytes(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 96);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    final width = frame.image.width;
    final height = frame.image.height;
    final colors = data == null
        ? const <int>[]
        : await dominantImageColors(
            data.buffer.asUint8List(),
            width: width,
            height: height,
          );
    frame.image.dispose();
    return colors;
  } on Object {
    return const [];
  }
}
