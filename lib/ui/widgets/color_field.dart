import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/ledger_theme.dart';
import '../theme/picker_colors.dart';
import './ledger_list_tile.dart';
import '../theme/page_themes.dart';

/// 颜色选择结果：`color == null` 表示恢复为“跟随主题 / 自动”。
final class ColorChoice {
  const ColorChoice({required this.confirmed, this.color});

  final bool confirmed;
  final int? color;
}

String colorHex(int color) =>
    '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

int? parseColorHex(String text) {
  final trimmed = text.trim();
  final value = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)) return null;
  return 0xFF000000 | int.parse(value, radix: 16);
}

/// 设置页里的一行颜色：显示色块与十六进制，点开后进入调色盘。
final class ColorField extends StatelessWidget {
  const ColorField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.allowClear = false,
    this.caption,
  });

  final String label;
  final int? value;
  final ValueChanged<int?> onChanged;
  final bool allowClear;
  final String? caption;

  Future<void> _pick(BuildContext context) async {
    final choice = await showColorPickerDialog(
      context,
      title: label,
      initial: value,
      allowClear: allowClear,
    );
    if (choice == null || !choice.confirmed) return;
    onChanged(choice.color);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes = context.ledgerShapes;
    final color = value;
    return LedgerListTile(
      themed: false,
      kind: null,
      styleKind: null,
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: theme.settingsItemTitle),
      subtitle: caption == null
          ? null
          : Text(
              caption!,
              style: theme.settingsCaption?.copyWith(
                fontSize: context.ledgerType(12),
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            color == null ? '自动' : colorHex(color),
            style: theme.settingsCaption,
          ),
          const SizedBox(width: 10),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color == null
                  ? theme.colorScheme.surfaceContainerHighest
                  : Color(color),
              borderRadius: shapes.circular(8),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: color == null
                ? Icon(
                    Icons.auto_awesome_outlined,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  )
                : null,
          ),
        ],
      ),
      onTap: () => _pick(context),
    );
  }
}

Future<ColorChoice?> showColorPickerDialog(
  BuildContext context, {
  required String title,
  int? initial,
  bool allowClear = false,
  bool showPresets = true,
}) {
  final pageImage = _capturePageForEyedropper(context);
  return showLedgerDialog<ColorChoice>(
    context: context,
    builder: (context) => _ColorPickerDialog(
      title: title,
      initial: initial,
      allowClear: allowClear,
      showPresets: showPresets,
      pageImage: pageImage,
    ),
  ).whenComplete(() => pageImage?.dispose());
}

ui.Image? _capturePageForEyedropper(BuildContext context) {
  RenderObject? renderObject = context.findRenderObject();
  RenderRepaintBoundary? boundary;
  while (renderObject != null) {
    if (renderObject is RenderRepaintBoundary) boundary = renderObject;
    renderObject = renderObject.parent;
  }
  if (boundary == null || boundary.debugNeedsPaint) return null;
  final ratio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
  try {
    return boundary.toImageSync(pixelRatio: ratio);
  } on Object {
    return null;
  }
}

const _presetColors = <int>[
  0xFF123E35,
  0xFF2F5D4E,
  0xFF4D6BFE,
  0xFF007AFF,
  0xFFB6543E,
  0xFF9A681C,
  0xFF8E5AA8,
  0xFF1E88E5,
  0xFF00897B,
  0xFFE53935,
  0xFFFB8C00,
  0xFF546E7A,
  0xFFFFFFFF,
  0xFFF4F6F2,
  0xFF111915,
  0xFF17231F,
];

/// 颜色选择内容（不含弹窗外壳）。任何改动都会回调 [onChanged]，
/// 供实时预览把颜色直接铺到页面上。
final class ColorPickerBody extends StatefulWidget {
  const ColorPickerBody({
    super.key,
    required this.initial,
    this.showPresets = true,
    this.onChanged,
    this.pageImage,
  });

  final int initial;
  final bool showPresets;
  final ValueChanged<int>? onChanged;
  final ui.Image? pageImage;

  @override
  State<ColorPickerBody> createState() => ColorPickerBodyState();
}

final class ColorPickerBodyState extends State<ColorPickerBody> {
  late HSVColor _hsv;
  late final TextEditingController _hex;
  bool _appliedDaylightDefault = false;

  @override
  void initState() {
    super.initState();
    final seed = widget.initial;
    _hsv = HSVColor.fromColor(Color(seed));
    _hex = TextEditingController(text: colorHex(seed).substring(1));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_appliedDaylightDefault) return;
    _appliedDaylightDefault = true;
    if (Theme.of(context).brightness != Brightness.light) return;
    _hsv = _hsv.withValue(1);
    _hex.text = colorHex(_hsv.toColor().toARGB32()).substring(1);
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  int get value => _hsv.toColor().toARGB32();

  void _updateHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _hex.text = colorHex(next.toColor().toARGB32()).substring(1);
    });
    widget.onChanged?.call(value);
  }

  void _applyHex(String text) {
    final parsed = parseColorHex(text);
    if (parsed == null) return;
    _updateHsv(HSVColor.fromColor(Color(parsed)));
  }

  Future<void> _pickFromPage() async {
    final image = widget.pageImage;
    if (image == null) return;
    final picked = await showColorEyedropperDialog(
      context,
      image: image,
      initial: value,
    );
    if (!mounted || picked == null) return;
    _updateHsv(HSVColor.fromColor(Color(picked)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes = context.ledgerShapes;
    final color = Color(value);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('color-eyedropper'),
            onPressed: widget.pageImage == null ? null : _pickFromPage,
            icon: const Icon(Icons.colorize, size: 18),
            label: const Text('吸管取色'),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 56,
          decoration: BoxDecoration(
            color: color,
            borderRadius: shapes.circular(12),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          alignment: Alignment.center,
          child: Text(
            colorHex(value),
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.brightness == Brightness.dark
                  ? theme.colorScheme.onPrimary
                  : theme.colorScheme.onSurface,
              fontFamily: 'monospace',
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('色盘', style: theme.settingsSection),
        const SizedBox(height: 8),
        Center(
          child: SizedBox.square(
            dimension: 190,
            child: _ColorWheel(hsv: _hsv, onChanged: _updateHsv),
          ),
        ),
        const SizedBox(height: 8),
        _slider(
          context,
          label: '明度',
          value: _hsv.value,
          min: 0,
          max: 1,
          divisions: null,
          decimals: 2,
          onChanged: (value) => _updateHsv(_hsv.withValue(value)),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('color-hex'),
          controller: _hex,
          decoration: const InputDecoration(
            labelText: '十六进制',
            prefixText: '# ',
            hintText: 'RRGGBB',
          ),
          textCapitalization: TextCapitalization.characters,
          onSubmitted: _applyHex,
          onChanged: (text) {
            if (text.length >= 6) _applyHex(text);
          },
        ),
        if (widget.showPresets) ...[
          const SizedBox(height: 14),
          Text('常用颜色', style: theme.settingsSection),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in _presetColors)
                InkWell(
                  onTap: () => _updateHsv(HSVColor.fromColor(Color(preset))),
                  borderRadius: shapes.circular(20),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Color(preset),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: value == preset
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant,
                        width: value == preset ? 2 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _slider(
    BuildContext context, {
    required String label,
    required double value,
    required double min,
    required double max,
    required int? divisions,
    int decimals = 0,
    required ValueChanged<double> onChanged,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        SizedBox(width: 64, child: Text(label, style: theme.settingsCaption)),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: value.toStringAsFixed(decimals),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            value.toStringAsFixed(decimals),
            style: theme.settingsCaption,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}

Future<int?> showColorEyedropperDialog(
  BuildContext context, {
  required ui.Image image,
  required int initial,
}) {
  return showLedgerDialog<int>(
    context: context,
    useSafeArea: false,
    barrierColor: PickerColors.black54,
    builder: (context) =>
        _ColorEyedropperDialog(image: image, initial: initial),
  );
}

final class _ColorEyedropperDialog extends StatefulWidget {
  const _ColorEyedropperDialog({required this.image, required this.initial});

  final ui.Image image;
  final int initial;

  @override
  State<_ColorEyedropperDialog> createState() => _ColorEyedropperDialogState();
}

class _ColorEyedropperDialogState extends State<_ColorEyedropperDialog> {
  Uint8List? _pixels;
  Offset? _point;
  late int _selected = widget.initial;

  @override
  void initState() {
    super.initState();
    _loadPixels();
  }

  Future<void> _loadPixels() async {
    final data = await widget.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (!mounted || data == null) return;
    setState(
      () => _pixels = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      ),
    );
  }

  Rect _imageRect(Size canvas) {
    final imageSize = Size(
      widget.image.width.toDouble(),
      widget.image.height.toDouble(),
    );
    final scale = math.min(
      canvas.width / imageSize.width,
      canvas.height / imageSize.height,
    );
    final size = imageSize * scale;
    return Rect.fromCenter(
      center: canvas.center(Offset.zero),
      width: size.width,
      height: size.height,
    );
  }

  void _sample(Offset local, Size canvas) {
    final pixels = _pixels;
    if (pixels == null) return;
    final rect = _imageRect(canvas);
    final point = Offset(
      local.dx.clamp(rect.left, rect.right),
      local.dy.clamp(rect.top, rect.bottom),
    );
    final x = ((point.dx - rect.left) / rect.width * widget.image.width)
        .floor()
        .clamp(0, widget.image.width - 1);
    final y = ((point.dy - rect.top) / rect.height * widget.image.height)
        .floor()
        .clamp(0, widget.image.height - 1);
    final offset = (y * widget.image.width + x) * 4;
    final color =
        (pixels[offset + 3] << 24) |
        (pixels[offset] << 16) |
        (pixels[offset + 1] << 8) |
        pixels[offset + 2];
    setState(() {
      _selected = color;
      _point = point;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = Color(_selected);
    final onSelected = selected.computeLuminance() > 0.48
        ? PickerColors.black
        : PickerColors.white;
    final shapes = context.ledgerShapes;
    return Dialog.fullscreen(
      backgroundColor: PickerColors.black,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected,
                      borderRadius: shapes.circular(8),
                      border: Border.all(color: PickerColors.white54),
                    ),
                    child: Icon(Icons.colorize, size: 17, color: onSelected),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '页面吸管',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: PickerColors.white,
                          ),
                        ),
                        Text(
                          colorHex(_selected),
                          key: const ValueKey('color-eyedropper-value'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: PickerColors.white70,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('color-eyedropper-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text(
                      '取消',
                      style: TextStyle(color: PickerColors.white),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    key: const ValueKey('color-eyedropper-confirm'),
                    onPressed: () => Navigator.of(context).pop(_selected),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final canvas = constraints.biggest;
                  final rect = _imageRect(canvas);
                  return GestureDetector(
                    key: const ValueKey('color-eyedropper-canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) =>
                        _sample(details.localPosition, canvas),
                    onPanStart: (details) =>
                        _sample(details.localPosition, canvas),
                    onPanUpdate: (details) =>
                        _sample(details.localPosition, canvas),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: PickerColors.black),
                        Positioned.fromRect(
                          rect: rect,
                          child: IgnorePointer(
                            child: RawImage(
                              image: widget.image,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                        if (_point != null)
                          CustomPaint(
                            painter: _EyedropperMarkerPainter(
                              point: _point!,
                              color: selected,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                '拖动准星到页面上的目标位置，点「完成」应用颜色',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: PickerColors.white70,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _EyedropperMarkerPainter extends CustomPainter {
  const _EyedropperMarkerPainter({required this.point, required this.color});

  final Offset point;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      point,
      16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = PickerColors.black54,
    );
    canvas.drawCircle(
      point,
      16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = PickerColors.white,
    );
    canvas.drawCircle(point, 5, Paint()..color = color);
    canvas.drawLine(
      point - const Offset(24, 0),
      point - const Offset(19, 0),
      Paint()
        ..strokeWidth = 2
        ..color = PickerColors.white,
    );
    canvas.drawLine(
      point + const Offset(19, 0),
      point + const Offset(24, 0),
      Paint()
        ..strokeWidth = 2
        ..color = PickerColors.white,
    );
    canvas.drawLine(
      point - const Offset(0, 24),
      point - const Offset(0, 19),
      Paint()
        ..strokeWidth = 2
        ..color = PickerColors.white,
    );
    canvas.drawLine(
      point + const Offset(0, 19),
      point + const Offset(0, 24),
      Paint()
        ..strokeWidth = 2
        ..color = PickerColors.white,
    );
  }

  @override
  bool shouldRepaint(_EyedropperMarkerPainter oldDelegate) =>
      oldDelegate.point != point || oldDelegate.color != color;
}

final class _ColorWheel extends StatelessWidget {
  const _ColorWheel({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  void _select(Offset local, double size) {
    final extent = size;
    final radius = extent / 2;
    final delta = local - Offset(radius, radius);
    final saturation = (delta.distance / radius).clamp(0.0, 1.0);
    var hue = math.atan2(delta.dy, delta.dx) * 180 / math.pi;
    if (hue < 0) hue += 360;
    onChanged(hsv.withHue(hue).withSaturation(saturation));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = math.min(constraints.maxWidth, constraints.maxHeight);
        return GestureDetector(
          key: const ValueKey('color-wheel'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _select(details.localPosition, size),
          onPanStart: (details) => _select(details.localPosition, size),
          onPanUpdate: (details) => _select(details.localPosition, size),
          child: CustomPaint(
            size: Size.square(size),
            painter: _ColorWheelPainter(
              hsv: hsv,
              outline: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        );
      },
    );
  }
}

final class _ColorWheelPainter extends CustomPainter {
  const _ColorWheelPainter({required this.hsv, required this.outline});

  final HSVColor hsv;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    final center = size.center(Offset.zero);
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const SweepGradient(
          startAngle: 0,
          endAngle: math.pi * 2,
          colors: PickerColors.spectrum,
        ).createShader(bounds),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [PickerColors.white, Colors.transparent],
        ).createShader(bounds),
    );
    if (hsv.value < 1) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = PickerColors.black.withValues(alpha: 1 - hsv.value),
      );
    }
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = outline,
    );

    final angle = hsv.hue * math.pi / 180;
    final marker =
        center +
        Offset(
          math.cos(angle) * hsv.saturation * radius,
          math.sin(angle) * hsv.saturation * radius,
        );
    canvas.drawCircle(
      marker,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = PickerColors.black54,
    );
    canvas.drawCircle(
      marker,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = PickerColors.white,
    );
  }

  @override
  bool shouldRepaint(_ColorWheelPainter oldDelegate) =>
      oldDelegate.hsv != hsv || oldDelegate.outline != outline;
}

final class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.title,
    required this.initial,
    required this.allowClear,
    required this.showPresets,
    required this.pageImage,
  });

  final String title;
  final int? initial;
  final bool allowClear;
  final bool showPresets;
  final ui.Image? pageImage;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  final _bodyKey = GlobalKey<ColorPickerBodyState>();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: ColorPickerBody(
          key: _bodyKey,
          initial: widget.initial ?? 0xFF123E35,
          showPresets: widget.showPresets,
          pageImage: widget.pageImage,
        ),
      ),
      actions: [
        if (widget.allowClear)
          TextButton(
            key: const ValueKey('color-clear'),
            onPressed: () =>
                Navigator.of(context).pop(const ColorChoice(confirmed: true)),
            child: const Text('恢复自动'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('color-confirm'),
          onPressed: () => Navigator.of(context).pop(
            ColorChoice(confirmed: true, color: _bodyKey.currentState?.value),
          ),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// 背景色专用的实时取色弹层：上半屏保留页面预览，拖动滑杆即时回调；
/// 关闭时返回 null，由调用方清掉预览。
Future<ColorChoice?> showLiveColorPickerSheet(
  BuildContext context, {
  required String title,
  required int initial,
  ValueChanged<int>? onPreview,
}) {
  final key = GlobalKey<ColorPickerBodyState>();
  final pageImage = _capturePageForEyedropper(context);
  return showLedgerModalBottomSheet<ColorChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.transparent,
    builder: (context) {
      final theme = Theme.of(context);
      final shapes = context.ledgerShapes;
      return Padding(
        padding: EdgeInsets.only(top: MediaQuery.sizeOf(context).height * 0.38),
        child: Material(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: shapes.sheetRadius,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(title, style: theme.textTheme.titleMedium),
                      ),
                      TextButton(
                        key: const ValueKey('background-color-cancel'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        key: const ValueKey('background-color-confirm'),
                        onPressed: () => Navigator.of(context).pop(
                          ColorChoice(
                            confirmed: true,
                            color: key.currentState?.value ?? initial,
                          ),
                        ),
                        child: const Text('完成'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: ColorPickerBody(
                      key: key,
                      initial: initial,
                      showPresets: false,
                      onChanged: onPreview,
                      pageImage: pageImage,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  ).whenComplete(() => pageImage?.dispose());
}
