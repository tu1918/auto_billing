import 'dart:typed_data';

/// 彩色候选的最低饱和度；低于它的色块只参与无彩色兜底。
const _chromaticSaturation = 0.1;

/// 判断一个 ARGB 颜色是否足够“有颜色”；黑白灰返回 false。
bool isChromaticColor(int argb, {double minSaturation = _chromaticSaturation}) {
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  final maxChannel = [r, g, b].reduce((a, b) => a > b ? a : b);
  final minChannel = [r, g, b].reduce((a, b) => a < b ? a : b);
  return maxChannel > 0 &&
      (maxChannel - minChannel) / maxChannel >= minSaturation;
}

/// 从 RGBA 像素里提取主色，返回 ARGB int，按主次排序。
///
/// 只把饱和度足够的色块当作彩色候选，避免大面积米白底盖住真正的强调色；
/// 图片没有彩色候选时（黑白线稿、灰度图），退回所有不透明像素的平均色，
/// 保证导入背景图总能拿到一个可用的中性种子色。
List<int> dominantImageColors(
  Uint8List rgba, {
  required int width,
  required int height,
  int maxColors = 5,
}) {
  if (width <= 0 || height <= 0 || maxColors <= 0) return const [];
  final pixelCount = width * height;
  if (rgba.length < pixelCount * 4) return const [];

  final counts = <int, int>{};
  final sumR = <int, int>{};
  final sumG = <int, int>{};
  final sumB = <int, int>{};
  var opaqueCount = 0;
  var totalR = 0;
  var totalG = 0;
  var totalB = 0;

  for (var i = 0; i < pixelCount; i++) {
    final offset = i * 4;
    if (rgba[offset + 3] < 128) continue;
    final r = rgba[offset];
    final g = rgba[offset + 1];
    final b = rgba[offset + 2];
    opaqueCount++;
    totalR += r;
    totalG += g;
    totalB += b;
    final maxChannel = [r, g, b].reduce((a, b) => a > b ? a : b);
    final minChannel = [r, g, b].reduce((a, b) => a < b ? a : b);
    if (maxChannel > 245 && minChannel > 245) continue;
    if (maxChannel < 16) continue;

    final bin = (r >> 3) << 10 | (g >> 3) << 5 | (b >> 3);
    counts[bin] = (counts[bin] ?? 0) + 1;
    sumR[bin] = (sumR[bin] ?? 0) + r;
    sumG[bin] = (sumG[bin] ?? 0) + g;
    sumB[bin] = (sumB[bin] ?? 0) + b;
  }

  if (opaqueCount == 0) return const [];

  int averageOf(int total) => (total / opaqueCount).round();
  final average =
      0xFF000000 |
      (averageOf(totalR) << 16) |
      (averageOf(totalG) << 8) |
      averageOf(totalB);
  if (counts.isEmpty) return [average];

  final ranked =
      counts.entries.map((entry) {
        final bin = entry.key;
        final count = entry.value;
        final r = sumR[bin]! / count;
        final g = sumG[bin]! / count;
        final b = sumB[bin]! / count;
        final maxChannel = [r, g, b].reduce((a, b) => a > b ? a : b);
        final minChannel = [r, g, b].reduce((a, b) => a < b ? a : b);
        final saturation = maxChannel <= 0
            ? 0.0
            : (maxChannel - minChannel) / maxChannel;
        return (
          bin: bin,
          count: count,
          r: r.round(),
          g: g.round(),
          b: b.round(),
          saturation: saturation,
          score: count * (0.5 + saturation),
        );
      }).toList()..sort((left, right) {
        final score = right.score.compareTo(left.score);
        if (score != 0) return score;
        final count = right.count.compareTo(left.count);
        if (count != 0) return count;
        return left.bin.compareTo(right.bin);
      });

  final chromatic = [
    for (final candidate in ranked)
      if (candidate.saturation >= _chromaticSaturation) candidate,
  ];
  if (chromatic.isEmpty) return [average];

  final selected = <(int, int, int)>[];
  for (final candidate in chromatic) {
    final tooClose = selected.any((color) {
      final dr = color.$1 - candidate.r;
      final dg = color.$2 - candidate.g;
      final db = color.$3 - candidate.b;
      return dr * dr + dg * dg + db * db < 48 * 48;
    });
    if (tooClose) continue;
    selected.add((candidate.r, candidate.g, candidate.b));
    if (selected.length >= maxColors) break;
  }

  return [
    for (final color in selected)
      0xFF000000 | (color.$1 << 16) | (color.$2 << 8) | color.$3,
  ];
}
