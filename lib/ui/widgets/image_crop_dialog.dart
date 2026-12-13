import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/image_crop.dart';

/// 选完图片后的裁切步骤：拖动与双指缩放决定铺满取景框的部分，确认后输出 PNG。
///
/// 给 [anchorRect] 时取景框贴在组件 / 页面在屏幕上的真实位置，否则按
/// [aspectRatio] 居中。每次调整松手停顿后，会把当前取景结果交给 [onPreview]
/// 铺到真实页面上看效果：工具条收起，页面原样显示，只有取景框内是亮的，框外
/// 压暗；一旦再次触碰，立刻回到深色取景器并调用 [onPreviewDismissed]。
///
/// [livePreview] 为 true 时不再切到深色取景器：对话框保持透明，页面上的组件
/// 或背景随拖动实时更新，取景框只留边框。这是背景与组件图共用的编辑方式。
final class ImageCropDialog extends StatefulWidget {
  const ImageCropDialog({
    super.key,
    required this.bytes,
    required this.aspectRatio,
    this.anchorRect,
    this.scrimOutside = false,
    this.livePreview = false,
    this.fullBleedCrop = false,
    this.maxBytes = 4 * 1024 * 1024,
    this.onPreview,
    this.onPreviewDismissed,
    this.onRawPreview,
  });

  final Uint8List bytes;

  /// 取景框宽高比（宽 / 高），按页面可视区域传入；[anchorRect] 存在时不使用。
  final double aspectRatio;

  /// 组件或页面在屏幕上的真实矩形（全局坐标）；取景框与预览亮区都落在这一块。
  final Rect? anchorRect;

  /// 只在组件预览时压暗取景框之外；整页背景不压暗。
  final bool scrimOutside;

  /// 实时预览：对话框保持透明，拖动时把裁切结果铺到真实页面上。
  final bool livePreview;

  /// 背景预设裁切时让取景框铺满整个屏幕，操作浮在画面底部。
  final bool fullBleedCrop;

  final int maxBytes;

  /// 预览：传入当前取景结果的 PNG 字节；实时模式下拖动中也会调用。
  final ValueChanged<Uint8List>? onPreview;

  /// 非实时模式退出预览时回调，调用方应清掉临时铺到页面上的图。
  final VoidCallback? onPreviewDismissed;

  /// 背景实时预览：直接回传原图与取景框对应的原图区域，由页面绘制；
  /// 不走 PNG 编码，拖动时不会因重编码掉帧。
  final void Function(ui.Image image, Rect source)? onRawPreview;

  @override
  State<ImageCropDialog> createState() => _ImageCropDialogState();
}

class _ImageCropDialogState extends State<ImageCropDialog> {
  static const _probesEnabled = bool.fromEnvironment('CROP_PROBE');
  static const _probeTag = '[crop-probe]';
  static const _idleDelay = Duration(milliseconds: 100);
  static const _liveInterval = Duration(milliseconds: 60);
  static const _previewMaxEdge = 1080;
  static const _livePreviewMaxEdge = 480;

  final _controller = TransformationController();
  ui.Image? _image;
  Object? _error;
  Size _frame = Size.zero;
  bool _saving = false;
  bool _previewing = false;
  bool _initialPreviewScheduled = false;
  bool _previewDirty = false;
  Timer? _idle;
  Timer? _liveTimer;
  int _previewGeneration = 0;
  ui.Image? _lastRawPreviewImage;
  ui.Rect? _lastRawPreviewSource;

  /// 铺满取景框所用的缩放比；也是最小缩放，拖动始终不会露出空白。
  double _coverScale = 1;
  bool _matrixReady = false;

  @override
  void initState() {
    super.initState();
    if (_probesEnabled) {
      SchedulerBinding.instance.addTimingsCallback(_probeTimings);
    }
    _decode();
  }

  void _probe(String event, [String details = '']) {
    if (!_probesEnabled) return;
    final message =
        '$_probeTag ${DateTime.now().microsecondsSinceEpoch} $event $details';
    developer.log(message, name: 'crop-probe');
    // ignore: avoid_print
    print(message);
  }

  void _probeTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final total = timing.totalSpan.inMicroseconds / 1000;
      final build = timing.buildDuration.inMicroseconds / 1000;
      final raster = timing.rasterDuration.inMicroseconds / 1000;
      _probe(
        'frame',
        'total=${total.toStringAsFixed(2)} '
            'build=${build.toStringAsFixed(2)} '
            'raster=${raster.toStringAsFixed(2)}',
      );
    }
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  /// 首帧把图片按 cover 摆正：原图按自身像素铺开，控制器持有缩放与偏移，
  /// 之后拖动就是在整张图上挪动取景框，而不是只能放大的成品。
  void _prepareMatrix(ui.Image image, Size frame) {
    final placement = coverPlacement(
      Size(image.width.toDouble(), image.height.toDouble()),
      frame,
    );
    _coverScale = placement.scale;
    if (_matrixReady) return;
    _controller.value = Matrix4.identity()
      ..translateByDouble(placement.offset.dx, placement.offset.dy, 0, 1)
      // Z 轴也必须同比缩放。InteractiveViewer 用三轴最大缩放读取当前比例；
      // 若 Z 留 1，边界纠偏会按 1 而不是实际 coverScale 计算并来回跳动。
      ..scaleByDouble(placement.scale, placement.scale, placement.scale, 1);
    _probe(
      'matrix-init',
      'image=${image.width}x${image.height} frame=$frame '
          'scale=${placement.scale.toStringAsFixed(6)} '
          'offset=${placement.offset}',
    );
    _matrixReady = true;
  }

  @override
  void dispose() {
    if (_probesEnabled) {
      SchedulerBinding.instance.removeTimingsCallback(_probeTimings);
    }
    _idle?.cancel();
    _liveTimer?.cancel();
    _image?.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// 取景框当前覆盖的原图像素区域；控制器矩阵就是「原图 → 取景框」的映射。
  ui.Rect _sourceRect(ui.Image image) {
    final visible =
        MatrixUtils.transformRect(
          Matrix4.inverted(_controller.value),
          Offset.zero & _frame,
        ).intersect(
          ui.Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
        );
    // 边界处矩阵会留下约 1e-10 的浮点误差。直接拿来重绘会让贴边的
    // 预览在每次指针更新时做一次亚像素重采样，看起来像在闪。
    return ui.Rect.fromLTRB(
      _snapSourceEdge(visible.left, 0, image.width.toDouble()),
      _snapSourceEdge(visible.top, 0, image.height.toDouble()),
      _snapSourceEdge(visible.right, 0, image.width.toDouble()),
      _snapSourceEdge(visible.bottom, 0, image.height.toDouble()),
    );
  }

  double _snapSourceEdge(double value, double start, double end) {
    if ((value - start).abs() < 0.01) return start;
    if ((value - end).abs() < 0.01) return end;
    return value;
  }

  /// 松手后等一小会儿再出一张清晰预览，避免拖动过程中反复重编码。
  void _schedulePreview() {
    _previewDirty = true;
    _liveTimer?.cancel();
    _idle?.cancel();
    if (widget.onPreview == null) return;
    _idle = Timer(
      _idleDelay,
      () => unawaited(_showPreview(maxEdge: _previewMaxEdge)),
    );
  }

  /// 拖动中按 [_liveInterval] 节流刷新低分辨率预览；上一次编码完成后如果
  /// 又有新位置，再排一次，保证连续拖动也能持续更新。
  void _scheduleLivePreview() {
    _previewDirty = true;
    _idle?.cancel();
    _idle = null;
    if (widget.onPreview == null) return;
    if (_liveTimer?.isActive ?? false) return;
    _liveTimer = Timer(_liveInterval, () => unawaited(_flushLivePreview()));
  }

  Future<void> _flushLivePreview() async {
    if (!_previewDirty) return;
    _previewDirty = false;
    await _showPreview(maxEdge: _livePreviewMaxEdge);
    if (_previewDirty && mounted) _scheduleLivePreview();
  }

  /// 实时模式下首帧也铺一次，避免透明对话框里出现空白。
  void _scheduleInitialPreview() {
    if (_initialPreviewScheduled ||
        (widget.onPreview == null && widget.onRawPreview == null)) {
      return;
    }
    _initialPreviewScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _publishRawPreview();
      if (widget.onPreview != null) {
        unawaited(_showPreview(maxEdge: _previewMaxEdge));
      }
    });
  }

  /// 直接把原图和当前取景区域交给页面，不编码。
  void _publishRawPreview() {
    final image = _image;
    final callback = widget.onRawPreview;
    if (!mounted || image == null || callback == null || _saving) return;
    if (_frame.isEmpty) return;
    final source = _sourceRect(image);
    final previous = _lastRawPreviewSource;
    final unchanged =
        _lastRawPreviewImage == image &&
        previous != null &&
        (source.left - previous.left).abs() < 0.01 &&
        (source.top - previous.top).abs() < 0.01 &&
        (source.right - previous.right).abs() < 0.01 &&
        (source.bottom - previous.bottom).abs() < 0.01;
    _probe('raw-publish', 'unchanged=$unchanged source=$source');
    if (unchanged) {
      return;
    }
    _lastRawPreviewImage = image;
    _lastRawPreviewSource = source;
    callback(image, source);
  }

  Future<void> _showPreview({required int maxEdge}) async {
    final image = _image;
    if (!mounted || image == null || _saving || _frame.isEmpty) return;
    final generation = ++_previewGeneration;
    final bytes = await encodeCroppedPng(
      image,
      sourceRect: _sourceRect(image),
      maxEdge: maxEdge,
    );
    if (!mounted || bytes == null || generation != _previewGeneration) return;
    // 先把临时裁切图解码进图片缓存，再替换页面上的组件图。否则低分辨率
    // 预览逐帧换 Provider 时会短暂清空旧图，拖动看起来在闪。
    await precacheImage(MemoryImage(bytes), context);
    if (!mounted || generation != _previewGeneration || _saving) {
      return;
    }
    if (!widget.livePreview) setState(() => _previewing = true);
    widget.onPreview?.call(bytes);
  }

  void _dismissPreview() {
    if (widget.livePreview) return;
    _idle?.cancel();
    _idle = null;
    _previewGeneration++;
    if (!_previewing) return;
    setState(() => _previewing = false);
    widget.onPreviewDismissed?.call();
  }

  Future<void> _confirm() async {
    final image = _image;
    if (image == null || _frame.isEmpty || _saving) return;
    _dismissPreview();
    setState(() => _saving = true);
    try {
      final bytes = await encodeCroppedPng(
        image,
        sourceRect: _sourceRect(image),
        maxBytes: widget.maxBytes,
      );
      if (!mounted) return;
      if (bytes == null) {
        setState(() => _saving = false);
        _message('裁切失败，请换一张图片');
        return;
      }
      Navigator.of(context).pop(bytes);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _message('裁切失败：$error');
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    _probe(
      'dialog-build',
      'image=${_image == null ? 'null' : '${_image!.width}x${_image!.height}'} '
          'frame=$_frame previewing=$_previewing',
    );
    // 工具条固定深色，避免浅色底干扰对图片的观察；颜色仍走主题角色。
    final content = Theme(
      data: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final layout = LayoutBuilder(
            builder: (context, constraints) {
              final area = constraints.biggest;
              final frame = _frameRect(area);
              return Stack(
                fit: StackFit.expand,
                children: [
                  _body(theme, colors, area, frame),
                  if (widget.livePreview || !_previewing)
                    SafeArea(child: _chrome(colors, frame)),
                ],
              );
            },
          );
          final listener = Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) {
              if (!widget.livePreview) _dismissPreview();
            },
            child: layout,
          );
          if (widget.fullBleedCrop) {
            // 背景裁切是真正的独立页面；黑色底不再透出首页或预设页。
            return Scaffold(backgroundColor: colors.surface, body: listener);
          }
          return Dialog.fullscreen(
            backgroundColor: widget.livePreview || _previewing
                ? Colors.transparent
                : colors.surface,
            child: listener,
          );
        },
      ),
    );
    return content;
  }

  /// 取景框：有组件锚点时就是组件在屏幕上的矩形，否则按宽高比居中。
  Rect _frameRect(Size area) {
    final anchor = widget.anchorRect;
    if (anchor != null &&
        anchor.width > 0 &&
        anchor.height > 0 &&
        anchor.left.isFinite &&
        anchor.top.isFinite) {
      final left = anchor.width <= area.width
          ? anchor.left.clamp(0.0, area.width - anchor.width)
          : anchor.left;
      final top = anchor.height <= area.height
          ? anchor.top.clamp(0.0, area.height - anchor.height)
          : anchor.top;
      return Rect.fromLTWH(left, top, anchor.width, anchor.height);
    }
    final maxWidth = widget.fullBleedCrop ? area.width : area.width - 24;
    final maxHeight = widget.fullBleedCrop ? area.height : area.height - 24;
    var width = maxWidth;
    var height = width / widget.aspectRatio;
    if (height > maxHeight) {
      height = maxHeight;
      width = height * widget.aspectRatio;
    }
    if (width <= 0 || height <= 0) {
      return Rect.zero;
    }
    final top = (area.height - height) / 2;
    return Rect.fromLTWH((area.width - width) / 2, top, width, height);
  }

  Widget _body(ThemeData theme, ColorScheme colors, Size area, Rect frame) {
    if (_error != null) {
      return Center(
        child: Text(
          '无法读取这张图片',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }
    final image = _image;
    if (image == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    _frame = frame.size;
    _prepareMatrix(image, frame.size);
    if (widget.livePreview) {
      _scheduleInitialPreview();
      return Stack(
        children: [
          // 组件预览压暗框外；整页背景直接露出真实页面。
          if (widget.scrimOutside)
            ..._scrimPanels(area, frame, colors.scrim.withValues(alpha: 0.55)),
          Positioned.fromRect(
            rect: frame,
            child: _liveFrameWidget(frame.size, image),
          ),
        ],
      );
    }
    if (!_previewing) {
      return Stack(
        children: [
          Positioned.fromRect(
            rect: frame,
            child: _frameWidget(frame.size, image, colors),
          ),
        ],
      );
    }
    return Stack(
      children: [
        // 背景预览整页就是最终效果；组件预览只压暗取景框之外。
        if (widget.scrimOutside)
          ..._scrimPanels(area, frame, colors.scrim.withValues(alpha: 0.55)),
        // 框内不画任何东西，露出下面真实的页面；同时留个点击目标。
        Positioned.fromRect(
          rect: frame,
          child: const ColoredBox(
            key: ValueKey('image-crop-frame'),
            color: Colors.transparent,
          ),
        ),
      ],
    );
  }

  /// 实时取景框只保留透明拖动区域，图片由下面的真实页面自己画。
  Widget _liveFrameWidget(Size size, ui.Image image) {
    return SizedBox(
      key: const ValueKey('image-crop-frame'),
      width: size.width,
      height: size.height,
      child: ClipRect(
        child: InteractiveViewer(
          key: const ValueKey('image-crop-viewer'),
          transformationController: _controller,
          constrained: false,
          minScale: _coverScale,
          maxScale: _coverScale * 5,
          onInteractionStart: (_) => _publishRawPreview(),
          onInteractionUpdate: (details) {
            _probe(
              'gesture-update',
              'scale=${_controller.value.getMaxScaleOnAxis().toStringAsFixed(6)} '
                  'translation=${_controller.value.getTranslation()} '
                  'focal=${details.localFocalPoint} '
                  'focalDelta=${details.focalPointDelta} '
                  'source=${_sourceRect(image)}',
            );
            _scheduleLivePreview();
            _publishRawPreview();
          },
          onInteractionEnd: (_) {
            _publishRawPreview();
            _schedulePreview();
          },
          child: SizedBox(
            width: image.width.toDouble(),
            height: image.height.toDouble(),
            child: const ColoredBox(color: Colors.transparent),
          ),
        ),
      ),
    );
  }

  /// 取景框之外压暗：上、下、左、右四块围出中间的亮区。
  List<Widget> _scrimPanels(Size area, Rect frame, Color scrim) {
    final top = frame.top;
    final bottom = area.height - frame.bottom;
    final left = frame.left;
    final right = area.width - frame.right;
    return [
      if (top > 0)
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: top,
          child: ColoredBox(color: scrim),
        ),
      if (bottom > 0)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: bottom,
          child: ColoredBox(color: scrim),
        ),
      if (left > 0)
        Positioned(
          left: 0,
          top: frame.top,
          width: left,
          height: frame.height,
          child: ColoredBox(color: scrim),
        ),
      if (right > 0)
        Positioned(
          right: 0,
          top: frame.top,
          width: right,
          height: frame.height,
          child: ColoredBox(color: scrim),
        ),
    ];
  }

  /// 苹果备忘录式的轻量圆形操作：不压文字，只保留两个明确动作。
  Widget _chrome(ColorScheme colors, Rect frame) {
    final atBottom = frame.top < 96;
    final bar = Padding(
      padding: const EdgeInsets.only(left: 28, right: 28, bottom: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _CropCircleButton(
            key: const ValueKey('image-crop-cancel'),
            semanticLabel: '取消裁切',
            onPressed: _saving
                ? null
                : () {
                    _dismissPreview();
                    Navigator.of(context).pop();
                  },
            icon: Icons.close_rounded,
          ),
          _CropCircleButton(
            key: const ValueKey('image-crop-confirm'),
            semanticLabel: '完成裁切',
            onPressed: _image == null || _saving ? null : _confirm,
            icon: Icons.check_rounded,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
        ],
      ),
    );
    return Column(
      children: atBottom ? [const Spacer(), bar] : [bar, const Spacer()],
    );
  }

  Widget _frameWidget(Size size, ui.Image image, ColorScheme colors) {
    return Container(
      key: const ValueKey('image-crop-frame'),
      width: size.width,
      height: size.height,
      decoration: BoxDecoration(border: Border.all(color: colors.outline)),
      child: ClipRect(
        child: InteractiveViewer(
          key: const ValueKey('image-crop-viewer'),
          transformationController: _controller,
          constrained: false,
          minScale: _coverScale,
          maxScale: _coverScale * 5,
          onInteractionStart: (_) => _dismissPreview(),
          onInteractionEnd: (_) => _schedulePreview(),
          child: SizedBox(
            width: image.width.toDouble(),
            height: image.height.toDouble(),
            child: Image.memory(
              widget.bytes,
              fit: BoxFit.fill,
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
    );
  }
}

final class _CropCircleButton extends StatelessWidget {
  const _CropCircleButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.semanticLabel,
    this.child,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String semanticLabel;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final foreground = colors.onSurface.withValues(alpha: enabled ? 1 : .38);

    return Tooltip(
      message: semanticLabel,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: semanticLabel,
        child: Material(
          color: colors.onSurface.withValues(alpha: enabled ? .16 : .09),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: 52,
              height: 52,
              child: IconTheme.merge(
                data: IconThemeData(color: foreground, size: 23),
                child: Center(child: child ?? Icon(icon)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
