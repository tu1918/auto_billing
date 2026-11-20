import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 按 cover 铺满 [frame] 时图片的缩放比与居中偏移（偏移通常为负）。
({double scale, ui.Offset offset}) coverPlacement(
  ui.Size source,
  ui.Size frame,
) {
  if (source.width <= 0 ||
      source.height <= 0 ||
      frame.width <= 0 ||
      frame.height <= 0) {
    return (scale: 1, offset: ui.Offset.zero);
  }
  final scale = math.max(
    frame.width / source.width,
    frame.height / source.height,
  );
  final drawnWidth = source.width * scale;
  final drawnHeight = source.height * scale;
  return (
    scale: scale,
    offset: ui.Offset(
      (frame.width - drawnWidth) / 2,
      (frame.height - drawnHeight) / 2,
    ),
  );
}

/// 把 [sourceRect] 区域重绘成 PNG。长边不超过 [maxEdge]，超过 [maxBytes]
/// 时逐级缩小重编码，保证结果能落进主题包的体积上限。
Future<Uint8List?> encodeCroppedPng(
  ui.Image image, {
  required ui.Rect sourceRect,
  int maxEdge = 1600,
  int maxBytes = 4 * 1024 * 1024,
}) async {
  if (sourceRect.isEmpty) return null;
  final sourceLong = math.max(sourceRect.width, sourceRect.height);
  if (sourceLong <= 0) return null;
  var longEdge = math.min(sourceLong, maxEdge.toDouble()).round();
  if (longEdge < 1) longEdge = 1;
  while (true) {
    final scale = longEdge / sourceLong;
    final width = math.max(1, (sourceRect.width * scale).round());
    final height = math.max(1, (sourceRect.height * scale).round());
    final bytes = await _renderPng(image, sourceRect, width, height);
    if (bytes == null) return null;
    if (bytes.length <= maxBytes || longEdge <= 480) return bytes;
    longEdge = (longEdge * 0.8).round();
  }
}

Future<Uint8List?> _renderPng(
  ui.Image image,
  ui.Rect source,
  int width,
  int height,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawImageRect(
    image,
    source,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  try {
    final cropped = await picture.toImage(width, height);
    try {
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      cropped.dispose();
    }
  } finally {
    picture.dispose();
  }
}
