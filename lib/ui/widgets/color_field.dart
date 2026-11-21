import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import './ledger_list_tile.dart';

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
}) => showDialog<ColorChoice>(
  context: context,
  builder: (context) => _ColorPickerDialog(
    title: title,
    initial: initial,
    allowClear: allowClear,
    showPresets: showPresets,
  ),
);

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
  });

  final int initial;
  final bool showPresets;
  final ValueChanged<int>? onChanged;

  @override
  State<ColorPickerBody> createState() => ColorPickerBodyState();
}

final class ColorPickerBodyState extends State<ColorPickerBody> {
  late HSVColor _hsv;
  late final TextEditingController _hex;

  @override
  void initState() {
    super.initState();
    final seed = widget.initial;
    _hsv = HSVColor.fromColor(Color(seed));
    _hex = TextEditingController(text: colorHex(seed).substring(1));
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes = context.ledgerShapes;
    final color = Color(value);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        _slider(
          context,
          label: '色相',
          value: _hsv.hue,
          min: 0,
          max: 359,
          divisions: null,
          onChanged: (value) => _updateHsv(_hsv.withHue(value)),
        ),
        _slider(
          context,
          label: '饱和度',
          value: _hsv.saturation,
          min: 0,
          max: 1,
          divisions: null,
          decimals: 2,
          onChanged: (value) => _updateHsv(_hsv.withSaturation(value)),
        ),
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

final class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.title,
    required this.initial,
    required this.allowClear,
    required this.showPresets,
  });

  final String title;
  final int? initial;
  final bool allowClear;
  final bool showPresets;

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
  return showModalBottomSheet<ColorChoice>(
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
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
