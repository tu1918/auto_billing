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
  late HSVColor _hsv;
  late final TextEditingController _hex;

  @override
  void initState() {
    super.initState();
    final seed = widget.initial ?? 0xFF123E35;
    _hsv = HSVColor.fromColor(Color(seed));
    _hex = TextEditingController(text: colorHex(seed).substring(1));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  int get _value => _hsv.toColor().toARGB32();

  void _updateHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _hex.text = colorHex(next.toColor().toARGB32()).substring(1);
    });
  }

  void _applyHex(String text) {
    final parsed = parseColorHex(text);
    if (parsed == null) return;
    setState(() => _hsv = HSVColor.fromColor(Color(parsed)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes = context.ledgerShapes;
    final color = Color(_value);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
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
                colorHex(_value),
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
              divisions: 359,
              onChanged: (value) => _updateHsv(_hsv.withHue(value)),
            ),
            _slider(
              context,
              label: '饱和度',
              value: _hsv.saturation,
              min: 0,
              max: 1,
              divisions: 100,
              onChanged: (value) => _updateHsv(_hsv.withSaturation(value)),
            ),
            _slider(
              context,
              label: '明度',
              value: _hsv.value,
              min: 0,
              max: 1,
              divisions: 100,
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
                      onTap: () {
                        setState(() {
                          _hsv = HSVColor.fromColor(Color(preset));
                          _hex.text = colorHex(preset).substring(1);
                        });
                      },
                      borderRadius: shapes.circular(20),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Color(preset),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _value == preset
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outlineVariant,
                            width: _value == preset ? 2 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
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
          onPressed: () =>
              Navigator.of(context)
                  .pop(ColorChoice(confirmed: true, color: _value)),
          child: const Text('确定'),
        ),
      ],
    );
  }

  Widget _slider(
    BuildContext context, {
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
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
            label: value.toStringAsFixed(divisions > 1 ? 0 : 2),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            value.toStringAsFixed(divisions > 1 ? 0 : 2),
            style: theme.settingsCaption,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}
