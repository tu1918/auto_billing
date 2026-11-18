import 'dart:typed_data';

/// 从 RGBA 像素里提取主色，返回 ARGB int，按主次排序。
///
/// 透明、接近纯白与接近纯黑的像素不计入；每个通道按 5 bit 分桶，
/// 分数同时看像素数与饱和度，避免大面积灰底盖住真正的强调色。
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

  for (var i = 0; i < pixelCount; i++) {
    final offset = i * 4;
    if (rgba[offset + 3] < 128) continue;
    final r = rgba[offset];
    final g = rgba[offset + 1];
    final b = rgba[offset + 2];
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

  if (counts.isEmpty) return const [];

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
          score: count * (0.5 + saturation),
        );
      }).toList()..sort((left, right) {
        final score = right.score.compareTo(left.score);
        if (score != 0) return score;
        final count = right.count.compareTo(left.count);
        if (count != 0) return count;
        return left.bin.compareTo(right.bin);
      });

  final selected = <(int, int, int)>[];
  for (final candidate in ranked) {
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
