import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_scope.dart';
import '../theme/theme_edit_session.dart';

/// 主题背景装饰层。motif 为 none 时原样返回 child，默认外观不受影响。
final class LedgerBackdrop extends StatelessWidget {
  const LedgerBackdrop({
    super.key,
    required this.child,
    this.editSession,
    this.page,
  });

  final Widget child;

  /// 编辑会话；传入时可以从 [ThemeEditSession.rawBackgroundPreview] 取实时裁切图。
  final ThemeEditSession? editSession;

  /// 页面背景对应的页签；null 表示应用背景。
  final ThemePageKind? page;

  @override
  Widget build(BuildContext context) {
    final session = editSession ?? ThemeEditScope.maybeOf(context);
    if (session == null) return _build(context, null);
    return ValueListenableBuilder<ThemeBackgroundPreview?>(
      valueListenable: session.rawBackgroundPreview,
      builder: (context, preview, _) {
        final active = preview != null && preview.page == page ? preview : null;
        return _build(context, active);
      },
    );
  }

  Widget _build(BuildContext context, ThemeBackgroundPreview? preview) {
    final motif = context.ledgerMotif;
    final theme = Theme.of(context);
    final previewActive = preview != null;
    final imageMissing =
        !previewActive &&
        motif.hasImage &&
        motif.imageBytes == null &&
        !File(motif.imagePath!).existsSync();
    final fit = motif.imageFit == ThemeImageFit.contain
        ? BoxFit.contain
        : BoxFit.cover;
    if (previewActive || (motif.hasImage && !imageMissing)) {
      final visual = Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              key: const ValueKey('ledger-backdrop-image-opacity'),
              opacity: motif.imageOpacity,
              child: SizedBox.expand(
                child: previewActive
                    ? _previewLayer(preview, fit)
                    : _imageLayer(context, motif, theme, fit),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: (motif.scrim ?? theme.colorScheme.surface).withValues(
                  alpha: motif.scrimOpacity,
                ),
              ),
            ),
          ),
        ],
      );
      return Stack(
        children: [
          Positioned.fill(
            child: _effectLayer(
              context,
              opacity: motif.opacity,
              blur: motif.blur,
              child: visual,
            ),
          ),
          child,
        ],
      );
    }
    if (!motif.isDeepWhale && !motif.hasCustomBackground) return child;
    return Stack(
      children: [
        Positioned.fill(
          child: _effectLayer(
            context,
            opacity: motif.opacity,
            blur: motif.blur,
            child: motif.isDeepWhale
                ? CustomPaint(
                    key: const ValueKey('ledger-backdrop'),
                    painter: _DeepWhalePainter(
                      colors: theme.colorScheme,
                      dark: theme.brightness == Brightness.dark,
                      opacity: 1,
                      baseColor: motif.baseColor,
                      accentColor: motif.accentColor,
                    ),
                  )
                : CustomPaint(
                    key: const ValueKey('ledger-backdrop'),
                    painter: _CustomBackdropPainter(
                      base: motif.baseColor ?? theme.colorScheme.surface,
                      accent:
                          motif.accentColor ??
                          motif.baseColor ??
                          theme.colorScheme.surfaceContainer,
                      strength: motif.gradientStrength,
                    ),
                  ),
          ),
        ),
        child,
      ],
    );
  }

  Widget _effectLayer(
    BuildContext context, {
    required double opacity,
    required double blur,
    required Widget child,
  }) {
    // 高对比度（=减弱透明度代理）时背景层不模糊、恢复完全Opacity。
    final reduceEffects = MediaQuery.highContrastOf(context);
    if (reduceEffects) {
      blur = 0;
      opacity = 1;
    }
    Widget layer = RepaintBoundary(child: child);
    if (blur > 0) {
      layer = ImageFiltered(
        key: const ValueKey('ledger-backdrop-blur'),
        imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: layer,
      );
    }
    return Opacity(
      key: const ValueKey('ledger-backdrop-opacity'),
      opacity: opacity.clamp(0, 1),
      child: ClipRect(child: layer),
    );
  }

  /// 裁切预览：把取景框内的原图区域铺到背景层。适配方式与落到磁盘后的
  /// 成品图一致，所以预览看到的就是确认后的效果。
  Widget _previewLayer(ThemeBackgroundPreview preview, BoxFit fit) {
    return ClipRect(
      child: CustomPaint(
        key: const ValueKey('ledger-backdrop-preview'),
        painter: _CropPreviewPainter(
          image: preview.image,
          source: preview.source,
          fit: fit,
        ),
      ),
    );
  }

  Widget _imageLayer(
    BuildContext context,
    LedgerMotif motif,
    ThemeData theme,
    BoxFit fit,
  ) {
    Widget fallback(BuildContext context, Object error, StackTrace? stack) {
      return CustomPaint(
        key: const ValueKey('ledger-backdrop'),
        painter: _CustomBackdropPainter(
          base: motif.baseColor ?? theme.colorScheme.surface,
          accent:
              motif.accentColor ??
              motif.baseColor ??
              theme.colorScheme.surfaceContainer,
          strength: motif.gradientStrength,
        ),
      );
    }

    final bytes = motif.imageBytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        key: const ValueKey('ledger-backdrop-image'),
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: fallback,
      );
    }
    return Image(
      image: _RevisionedFileImage(
        File(motif.imagePath!),
        themeRevision: motif.imageRevision,
      ),
      key: const ValueKey('ledger-backdrop-image'),
      fit: fit,
      errorBuilder: fallback,
    );
  }
}

/// 文件图片的缓存键带文件版本，避免覆盖同一路径后继续命中旧图。
///
/// Flutter 自带的 [FileImage] 只用路径作为缓存键。主题保存会原子替换
/// `background.png` 等固定文件名，内容变了但路径没变，普通 `Image.file`
/// 会一直显示内存缓存里的旧图片。
@immutable
final class _RevisionedFileImage extends ImageProvider<_RevisionedFileImage> {
  _RevisionedFileImage(this.file, {required this.themeRevision})
    : fileRevision = _revisionOf(file);

  final File file;
  final int themeRevision;
  final String fileRevision;

  static String _revisionOf(File file) {
    try {
      final stat = file.statSync();
      return '${stat.changed.microsecondsSinceEpoch}:'
          '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
    } on FileSystemException {
      return 'missing';
    }
  }

  @override
  Future<_RevisionedFileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_RevisionedFileImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _RevisionedFileImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1,
      debugLabel: '${key.file.path}@v$themeRevision:$fileRevision',
      informationCollector: () => [
        ErrorDescription('Path: ${key.file.path}'),
        ErrorDescription('Theme revision: $themeRevision'),
        ErrorDescription('File revision: $fileRevision'),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    _RevisionedFileImage key,
    ImageDecoderCallback decode,
  ) async {
    final length = await key.file.length();
    if (length == 0) {
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError(
        '${key.file} is empty and cannot be loaded as an image.',
      );
    }
    return decode(await ui.ImmutableBuffer.fromFilePath(key.file.path));
  }

  @override
  bool operator ==(Object other) =>
      other is _RevisionedFileImage &&
      other.file.path == file.path &&
      other.themeRevision == themeRevision &&
      other.fileRevision == fileRevision;

  @override
  int get hashCode => Object.hash(file.path, themeRevision, fileRevision);
}

/// 裁切预览层：按取景框对应的原图区域直接绘制，不重新编码。
final class _CropPreviewPainter extends CustomPainter {
  const _CropPreviewPainter({
    required this.image,
    required this.source,
    required this.fit,
  });

  final ui.Image image;
  final Rect source;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || source.isEmpty) return;
    final fitted = applyBoxFit(fit, source.size, size);
    final sourceRect = Alignment.center.inscribe(fitted.source, source);
    final dest = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      image,
      sourceRect,
      dest,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _CropPreviewPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.source != source ||
      oldDelegate.fit != fit;
}

/// 用户自定义的纯色 / 渐变背景；motif 为 none 时使用。
final class _CustomBackdropPainter extends CustomPainter {
  const _CustomBackdropPainter({
    required this.base,
    required this.accent,
    required this.strength,
  });

  final Color base;
  final Color accent;

  /// 收尾色参与渐变的比例，0 为纯底色。
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final amount = strength.clamp(0.0, 1.0);
    final top = Color.lerp(base, accent, 0.08 * amount)!;
    final bottom = Color.lerp(base, accent, 0.55 * amount)!;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, base, bottom],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );
    canvas.drawCircle(
      Offset(size.width * 0.82, size.height * 0.12),
      size.shortestSide * 0.6,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                accent.withValues(alpha: 0.22 * amount),
                accent.withValues(alpha: 0),
              ],
            ).createShader(
              Rect.fromCircle(
                center: Offset(size.width * 0.82, size.height * 0.12),
                radius: size.shortestSide * 0.6,
              ),
            ),
    );
  }

  @override
  bool shouldRepaint(covariant _CustomBackdropPainter oldDelegate) =>
      oldDelegate.base != base ||
      oldDelegate.accent != accent ||
      oldDelegate.strength != strength;
}

/// 底部托盘的蕾丝滚边；只在深海鲸鱼娘主题下出现。
final class LedgerLaceEdge extends StatelessWidget {
  const LedgerLaceEdge({super.key});

  @override
  Widget build(BuildContext context) {
    final motif = context.ledgerMotif;
    if (!motif.isDeepWhale) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: CustomPaint(
        key: const ValueKey('ledger-lace-edge'),
        painter: _LaceEdgePainter(
          color: colors.primary,
          opacity: 0.24 * motif.opacity,
        ),
      ),
    );
  }
}

final class _DeepWhalePainter extends CustomPainter {
  const _DeepWhalePainter({
    required this.colors,
    required this.dark,
    required this.opacity,
    this.baseColor,
    this.accentColor,
  });

  final ColorScheme colors;
  final bool dark;
  final double opacity;
  final Color? baseColor;
  final Color? accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final surface = baseColor ?? colors.surface;
    final tint = Color.lerp(
      surface,
      accentColor ?? colors.primaryContainer,
      dark ? 0.8 : 0.55,
    )!;
    final deep = Color.lerp(tint, colors.primary, dark ? 0.2 : 0.07)!;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [surface, tint, deep],
          stops: const [0, 0.62, 1],
        ).createShader(Offset.zero & size),
    );

    _glow(
      canvas,
      Offset(size.width * 0.86, size.height * 0.16),
      size.shortestSide * 0.72,
      colors.primary,
      0.16,
    );
    _glow(
      canvas,
      Offset(size.width * 0.12, size.height * 0.86),
      size.shortestSide * 0.9,
      colors.tertiary,
      0.1,
    );

    _doily(
      canvas,
      Offset(size.width * 0.94, size.height * 0.08),
      size.shortestSide * 0.40,
      colors.onSurface,
    );
    _doily(
      canvas,
      Offset(size.width * 0.04, size.height * 0.72),
      size.shortestSide * 0.26,
      colors.onSurface,
    );

    for (final (dx, dy, radius) in _bubbles) {
      canvas.drawCircle(
        Offset(size.width * dx, size.height * dy),
        size.shortestSide * radius,
        Paint()
          ..color = colors.primary.withValues(alpha: 0.10 * opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
    }

    _whale(
      canvas,
      size,
      body: colors.primary,
      lace: dark ? colors.onPrimaryContainer : colors.surfaceContainerLowest,
      blush: colors.tertiary,
    );
  }

  void _glow(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    double strength,
  ) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: strength * opacity),
            color.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
  }

  void _doily(Canvas canvas, Offset center, double radius, Color color) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.085 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final scale in const [0.30, 0.54, 0.78]) {
      canvas.drawCircle(center, radius * scale, paint);
    }
    const petals = 18;
    for (var i = 0; i < petals; i++) {
      final angle = i * 2 * math.pi / petals;
      final petal =
          center +
          Offset(
            math.cos(angle) * radius * 0.9,
            math.sin(angle) * radius * 0.9,
          );
      canvas.drawCircle(petal, radius * 0.072, paint);
      final dot =
          center +
          Offset(
            math.cos(angle) * radius * 0.66,
            math.sin(angle) * radius * 0.66,
          );
      canvas.drawCircle(
        dot,
        radius * 0.012,
        Paint()..color = color.withValues(alpha: 0.16 * opacity),
      );
    }
  }

  void _whale(
    Canvas canvas,
    Size size, {
    required Color body,
    required Color lace,
    required Color blush,
  }) {
    final width = math.min(size.width * 0.56, size.height * 0.46);
    final scale = width / 100;
    final height = 62 * scale;
    canvas.save();
    canvas.translate(
      size.width - width - size.width * 0.04,
      size.height - height - size.height * 0.09,
    );
    canvas.scale(scale);

    final fill = Paint()..color = body.withValues(alpha: 0.2 * opacity);
    final bodyPath = Path()
      ..moveTo(4, 34)
      ..cubicTo(6, 16, 24, 8, 44, 10)
      ..cubicTo(62, 12, 72, 22, 72, 34)
      ..cubicTo(72, 48, 58, 56, 40, 56)
      ..cubicTo(20, 56, 4, 48, 4, 34)
      ..close();
    canvas.drawPath(bodyPath, fill);

    final tail = Path()
      ..moveTo(68, 30)
      ..cubicTo(78, 12, 90, 6, 97, 8)
      ..cubicTo(94, 20, 88, 28, 80, 33)
      ..cubicTo(88, 38, 94, 46, 97, 58)
      ..cubicTo(88, 60, 78, 52, 68, 38)
      ..close();
    canvas.drawPath(tail, fill);

    final fin = Path()
      ..moveTo(34, 50)
      ..cubicTo(38, 62, 48, 64, 52, 56)
      ..cubicTo(46, 52, 40, 50, 34, 50)
      ..close();
    canvas.drawPath(fin, fill);

    final line = Paint()
      ..color = lace.withValues(alpha: 0.45 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(12, 42)
        ..cubicTo(24, 50, 48, 52, 64, 44),
      line,
    );

    canvas.drawCircle(
      const Offset(24, 30),
      2.2,
      Paint()..color = body.withValues(alpha: 0.55 * opacity),
    );
    canvas.drawCircle(
      const Offset(17, 38),
      3.2,
      Paint()..color = blush.withValues(alpha: 0.5 * opacity),
    );

    canvas.save();
    canvas.translate(31, 8);
    canvas.rotate(-0.1);
    canvas.translate(-31, -8);
    final band = Paint()..color = lace.withValues(alpha: 0.85 * opacity);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(14, 4, 34, 8),
        const Radius.circular(4),
      ),
      band,
    );
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(Offset(20.0 + i * 9, 5), 3.2, band);
    }
    canvas.drawCircle(
      const Offset(31, 9),
      2.4,
      Paint()..color = body.withValues(alpha: 0.5 * opacity),
    );
    canvas.restore();

    for (final (dx, dy, radius) in const [
      (42.0, -2.0, 2.4),
      (50.0, 2.0, 1.8),
      (57.0, -1.0, 2.0),
    ]) {
      canvas.drawCircle(
        Offset(dx, dy),
        radius,
        Paint()..color = lace.withValues(alpha: 0.5 * opacity),
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DeepWhalePainter oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.dark != dark ||
      oldDelegate.opacity != opacity ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.accentColor != accentColor;
}

final class _LaceEdgePainter extends CustomPainter {
  const _LaceEdgePainter({required this.color, required this.opacity});

  final Color color;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    const step = 15.0;
    for (var x = step / 2; x < size.width; x += step) {
      canvas.drawArc(
        Rect.fromCenter(center: Offset(x, 0), width: step, height: step),
        0,
        math.pi,
        false,
        paint,
      );
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(x, size.height),
          width: step,
          height: step,
        ),
        math.pi,
        math.pi,
        false,
        paint,
      );
      canvas.drawCircle(
        Offset(x + step / 2, size.height * 0.5),
        0.9,
        Paint()..color = color.withValues(alpha: opacity * 0.8),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LaceEdgePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.opacity != opacity;
}

const _bubbles = <(double, double, double)>[
  (0.10, 0.22, 0.018),
  (0.18, 0.36, 0.011),
  (0.08, 0.54, 0.014),
  (0.24, 0.66, 0.009),
  (0.38, 0.18, 0.012),
  (0.46, 0.42, 0.016),
  (0.58, 0.10, 0.009),
  (0.64, 0.58, 0.012),
  (0.72, 0.30, 0.008),
  (0.82, 0.48, 0.015),
  (0.90, 0.70, 0.011),
  (0.30, 0.86, 0.008),
];
