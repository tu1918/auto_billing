import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/image_palette.dart';

import '../fixtures/test_images.dart';

void main() {
  test('纯色图片的首选色就是该颜色', () async {
    final rgba = rgbaOf(List.generate(100, (_) => [255, 0, 0]));
    final colors = await dominantImageColors(rgba, width: 10, height: 10);
    expect(colors.first, 0xFFFF0000);
  });

  test('双主色图片返回两个候选且不重复', () async {
    final rgba = rgbaOf([
      ...List.generate(50, (_) => [255, 0, 0]),
      ...List.generate(50, (_) => [0, 0, 255]),
    ]);
    final colors = await dominantImageColors(rgba, width: 10, height: 10);
    expect(colors.length, 2);
    expect(colors.toSet().length, 2);
    expect(colors, containsAll([0xFFFF0000, 0xFF0000FF]));
  });

  test('全白与全黑图片退回中性色，透明像素不产生候选', () async {
    expect(
      await dominantImageColors(
        rgbaOf(List.generate(10, (_) => [255, 255, 255])),
        width: 10,
        height: 1,
      ),
      const [0xFFFFFFFF],
    );
    expect(
      await dominantImageColors(
        rgbaOf(List.generate(10, (_) => [0, 0, 0])),
        width: 10,
        height: 1,
      ),
      const [0xFF000000],
    );
    expect(
      await dominantImageColors(
        rgbaOf(List.generate(10, (_) => [255, 0, 0, 0])),
        width: 10,
        height: 1,
      ),
      isEmpty,
    );
  });

  test('纯黑白线稿没有彩色候选时返回整图平均灰', () async {
    final rgba = rgbaOf([
      ...List.generate(10, (_) => [0, 0, 0]),
      ...List.generate(90, (_) => [255, 255, 255]),
    ]);
    final colors = await dominantImageColors(rgba, width: 100, height: 1);
    expect(colors, hasLength(1));
    final color = colors.single;
    expect((color >> 16) & 0xFF, (color >> 8) & 0xFF);
    expect((color >> 8) & 0xFF, color & 0xFF);
  });

  test('彩色色块优先于大面积米白底', () async {
    final rgba = rgbaOf([
      ...List.generate(90, (_) => [248, 243, 232]),
      ...List.generate(10, (_) => [255, 0, 0]),
    ]);
    final colors = await dominantImageColors(rgba, width: 100, height: 1);
    expect(colors.first, 0xFFFF0000);
  });

  test('黑白灰不算彩色，饱和色算', () {
    expect(isChromaticColor(0xFF000000), isFalse);
    expect(isChromaticColor(0xFFFFFFFF), isFalse);
    expect(isChromaticColor(0xFF808080), isFalse);
    expect(isChromaticColor(0xFFF8F3E8), isFalse);
    expect(isChromaticColor(0xFFFF0000), isTrue);
  });

  test('同一输入稳定返回同一顺序', () async {
    final rgba = rgbaOf([
      ...List.generate(30, (_) => [10, 120, 200]),
      ...List.generate(20, (_) => [200, 40, 40]),
      ...List.generate(10, (_) => [20, 200, 80]),
    ]);
    expect(
      await dominantImageColors(rgba, width: 60, height: 1),
      await dominantImageColors(rgba, width: 60, height: 1),
    );
  });

  test('同色相不同明暗只返回一个主题种子色', () async {
    final rgba = rgbaOf([
      ...List.generate(30, (_) => [255, 0, 0]),
      ...List.generate(30, (_) => [128, 0, 0]),
      ...List.generate(30, (_) => [64, 0, 0]),
    ]);

    final colors = await dominantImageColors(rgba, width: 90, height: 1);

    expect(colors, hasLength(1));
    expect(colors.single, 0xFFFF0000);
  });
}
