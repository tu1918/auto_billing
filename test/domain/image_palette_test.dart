import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/image_palette.dart';

import '../fixtures/test_images.dart';

void main() {
  test('纯色图片的首选色就是该颜色', () {
    final rgba = rgbaOf(List.generate(100, (_) => [255, 0, 0]));
    final colors = dominantImageColors(rgba, width: 10, height: 10);
    expect(colors.first, 0xFFFF0000);
  });

  test('双主色图片返回两个候选且不重复', () {
    final rgba = rgbaOf([
      ...List.generate(50, (_) => [255, 0, 0]),
      ...List.generate(50, (_) => [0, 0, 255]),
    ]);
    final colors = dominantImageColors(rgba, width: 10, height: 10);
    expect(colors.length, 2);
    expect(colors.toSet().length, 2);
    expect(colors, containsAll([0xFFFF0000, 0xFF0000FF]));
  });

  test('全白、全黑与透明像素不产生候选', () {
    expect(
      dominantImageColors(
        rgbaOf(List.generate(10, (_) => [255, 255, 255])),
        width: 10,
        height: 1,
      ),
      isEmpty,
    );
    expect(
      dominantImageColors(
        rgbaOf(List.generate(10, (_) => [0, 0, 0])),
        width: 10,
        height: 1,
      ),
      isEmpty,
    );
    expect(
      dominantImageColors(
        rgbaOf(List.generate(10, (_) => [255, 0, 0, 0])),
        width: 10,
        height: 1,
      ),
      isEmpty,
    );
  });

  test('同一输入稳定返回同一顺序', () {
    final rgba = rgbaOf([
      ...List.generate(30, (_) => [10, 120, 200]),
      ...List.generate(20, (_) => [200, 40, 40]),
      ...List.generate(10, (_) => [20, 200, 80]),
    ]);
    expect(
      dominantImageColors(rgba, width: 60, height: 1),
      dominantImageColors(rgba, width: 60, height: 1),
    );
  });
}
