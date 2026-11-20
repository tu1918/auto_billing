import 'dart:convert';
import 'dart:typed_data';

/// 1x1 透明 PNG 与最小文件头，供单元测试识别与渲染。
final onePixelPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lK3b9wAAAABJRU5ErkJggg==',
  ),
);

/// 1x1 纯红 PNG，供取色测试使用。
final solidRedPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
  ),
);

/// 1x1 纯灰 PNG，供黑白线稿背景的取色测试使用。
final solidGrayPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg==',
  ),
);

Uint8List pngHeader() => Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0,
  0,
  0,
  0,
]);

Uint8List jpegHeader() => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0]);

Uint8List webpHeader() => Uint8List.fromList([
  0x52,
  0x49,
  0x46,
  0x46,
  0,
  0,
  0,
  0,
  0x57,
  0x45,
  0x42,
  0x50,
]);

Uint8List rgbaOf(List<List<int>> pixels) {
  final bytes = BytesBuilder();
  for (final pixel in pixels) {
    bytes.add([
      pixel[0],
      pixel[1],
      pixel[2],
      pixel.length > 3 ? pixel[3] : 255,
    ]);
  }
  return bytes.toBytes();
}
