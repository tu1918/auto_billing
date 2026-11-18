import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/image_resource.dart';

import '../fixtures/test_images.dart';

void main() {
  test('按文件头识别主题包背景图资源名', () {
    expect(backgroundResourceName(pngHeader()), 'background.png');
    expect(backgroundResourceName(jpegHeader()), 'background.jpg');
    expect(backgroundResourceName(webpHeader()), 'background.webp');
    expect(backgroundResourceName(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
