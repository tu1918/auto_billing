import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'color_field.dart';
import 'ledger_glass_button.dart';
import 'settings_control_rows.dart';

const componentKindLabels = <ThemeComponentKind, String>{
  ThemeComponentKind.appBar: '标题栏',
  ThemeComponentKind.assetsCard: '总资产卡片',
  ThemeComponentKind.card: '卡片',
  ThemeComponentKind.reportCard: '报表卡片',
  ThemeComponentKind.accountRow: '账户行',
  ThemeComponentKind.txnRow: '流水行',
  ThemeComponentKind.button: '按钮',
  ThemeComponentKind.chip: '标签',
  ThemeComponentKind.navigation: '底部导航',
  ThemeComponentKind.input: '输入框',
  ThemeComponentKind.dialog: '对话框',
  ThemeComponentKind.sheet: '底部弹层',
  ThemeComponentKind.listTile: '列表项',
  ThemeComponentKind.money: '金额',
};

/// 单个组件的外观覆盖控件：所有可改字段直接列出。
final class ThemeComponentControls extends StatelessWidget {
  const ThemeComponentControls({
    super.key,
    required this.kind,
    required this.style,
    required this.tokens,
    required this.onChanged,
    this.keyPrefix = 'theme-editor-component',
  });

  final ThemeComponentKind kind;
  final ThemeComponentStyle style;
  final ThemeTokens tokens;
  final ValueChanged<ThemeComponentStyle> onChanged;
  final String keyPrefix;

  Key _fieldKey(String field) => ValueKey('$keyPrefix-${kind.name}-$field');

  Key _resetKey(String field) =>
      ValueKey('$keyPrefix-reset-${kind.name}-$field');

  void _clear(String field) => onChanged(style.copyWith(clear: {field}));

  void _setColor(String field, int? value) {
    if (value == null) {
      _clear(field);
      return;
    }
    onChanged(switch (field) {
      'background' => style.copyWith(background: value),
      'foreground' => style.copyWith(foreground: value),
      'border' => style.copyWith(border: value),
      _ => style,
    });
  }

  void _setDouble(String field, double value) {
    onChanged(switch (field) {
      'borderWidth' => style.copyWith(borderWidth: value),
      'radius' => style.copyWith(radius: value),
      'opacity' => style.copyWith(opacity: value),
      'blur' => style.copyWith(blur: value),
      'height' => style.copyWith(height: value),
      'paddingX' => style.copyWith(paddingX: value),
      'paddingY' => style.copyWith(paddingY: value),
      'fontSize' => style.copyWith(fontSize: value),
      'iconSize' => style.copyWith(iconSize: value),
      _ => style,
    });
  }

  void _setWeight(String field, int value) {
    if (field == 'fontWeight') onChanged(style.copyWith(fontWeight: value));
  }

  ThemeShape get _shape => tokens.shape;

  ThemeComponents get _components =>
      tokens.components ?? const ThemeComponents();

  ThemeTypography get _type => tokens.typography ?? const ThemeTypography();

  Widget _colorField(
    BuildContext context,
    String field,
    String label,
    int? value, {
    String? caption,
  }) {
    final theme = Theme.of(context);
    return Column(
      key: _fieldKey(field),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ColorField(
                label: label,
                value: value,
                allowClear: true,
                caption: caption,
                onChanged: (color) => _setColor(field, color),
              ),
            ),
            if (value != null)
              LedgerGlassButton(
                key: _resetKey(field),
                onPressed: () => _clear(field),
                height: 40,
                variant: LedgerGlassButtonVariant.transparent,
                foregroundColor: theme.colorScheme.primary,
                child: Text('跟随主题', style: theme.settingsCaption),
              ),
          ],
        ),
      ],
    );
  }

  Widget _slider(
    String field,
    String label,
    double? value,
    double fallback,
    double min,
    double max, {
    String Function(double value)? format,
  }) {
    final range = max - min;
    final divisions = range <= 1 ? 20 : range.round().clamp(1, 100);
    return SliderRow(
      key: _fieldKey(field),
      resetKey: _resetKey(field),
      label: label,
      value: value ?? fallback,
      min: min,
      max: max,
      divisions: divisions,
      format:
          format ??
          (field == 'opacity' ? (next) => '${(next * 100).round()}%' : null),
      following: value == null,
      onChanged: (next) => _setDouble(field, next),
      onReset: value == null ? null : () => _clear(field),
    );
  }

  Widget _weight(String field, String label, int? value, int fallback) =>
      WeightDropdown(
        key: _fieldKey(field),
        resetKey: _resetKey(field),
        label: label,
        value: value ?? fallback,
        following: value == null,
        onChanged: (next) => _setWeight(field, next),
        onReset: value == null ? null : () => _clear(field),
      );

  List<Widget> _commonFields(BuildContext context) => switch (kind) {
    ThemeComponentKind.appBar => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
      _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
    ],
    ThemeComponentKind.assetsCard => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
      _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
    ],
    ThemeComponentKind.card ||
    ThemeComponentKind.reportCard ||
    ThemeComponentKind.accountRow ||
    ThemeComponentKind.txnRow => [
      _colorField(context, 'background', '背景色', style.background),
      if (kind == ThemeComponentKind.accountRow ||
          kind == ThemeComponentKind.txnRow)
        _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
      _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
    ],
    ThemeComponentKind.button => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
    ],
    ThemeComponentKind.chip => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
    ],
    ThemeComponentKind.navigation => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
      _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
    ],
    ThemeComponentKind.input => [
      _colorField(context, 'background', '背景色', style.background),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
    ],
    ThemeComponentKind.dialog => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
    ],
    ThemeComponentKind.sheet => [
      _colorField(context, 'background', '背景色', style.background),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
    ],
    ThemeComponentKind.listTile => [
      _colorField(context, 'background', '背景色', style.background),
      _colorField(context, 'foreground', '文字色', style.foreground),
      _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
      _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
    ],
    ThemeComponentKind.money => [
      _colorField(context, 'foreground', '颜色', style.foreground),
    ],
  };

  List<Widget> _advancedFields(BuildContext context) => switch (kind) {
    ThemeComponentKind.appBar => [
      _slider('height', '高度', style.height, 56, 24, 120),
      _slider('fontSize', '标题字号', style.fontSize, _type.titleSize ?? 21, 8, 72),
      _weight('fontWeight', '标题字重', style.fontWeight, 700),
      _slider('radius', '圆角', style.radius, 0, 0, 48),
    ],
    ThemeComponentKind.assetsCard => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider('radius', '圆角', style.radius, _shape.panelRadius, 0, 48),
    ],
    ThemeComponentKind.card ||
    ThemeComponentKind.reportCard ||
    ThemeComponentKind.accountRow ||
    ThemeComponentKind.txnRow => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider(
        'radius',
        '圆角',
        style.radius,
        kind == ThemeComponentKind.accountRow ||
                kind == ThemeComponentKind.txnRow
            ? _shape.tileRadius
            : _shape.cardRadius,
        0,
        48,
      ),
    ],
    ThemeComponentKind.button => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider('radius', '圆角', style.radius, _shape.buttonRadius, 0, 48),
      _slider(
        'height',
        '最小高度',
        style.height,
        _components.buttonMinHeight,
        24,
        120,
      ),
      _slider(
        'paddingX',
        '横向内边距',
        style.paddingX,
        _components.buttonPaddingX,
        0,
        48,
      ),
      _slider(
        'paddingY',
        '纵向内边距',
        style.paddingY,
        _components.buttonPaddingY,
        0,
        48,
      ),
      _slider('fontSize', '文字字号', style.fontSize, _type.labelSize ?? 14, 8, 72),
      _weight('fontWeight', '文字字重', style.fontWeight, 600),
    ],
    ThemeComponentKind.chip => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider('radius', '圆角', style.radius, _shape.chipRadius, 0, 48),
      _slider('paddingX', '横向内边距', style.paddingX, 10, 0, 48),
      _slider('paddingY', '纵向内边距', style.paddingY, 8, 0, 48),
      _slider('fontSize', '文字字号', style.fontSize, 12, 8, 72),
    ],
    ThemeComponentKind.navigation => [
      _slider('radius', '圆角', style.radius, _shape.navigationRadius, 0, 48),
      _slider('height', '高度', style.height, 82, 24, 120),
      _slider('iconSize', '图标大小', style.iconSize, 24, 8, 48),
      _slider('fontSize', '文字字号', style.fontSize, 11, 8, 72),
    ],
    ThemeComponentKind.input => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider('radius', '圆角', style.radius, _shape.inputRadius, 0, 48),
      _slider('paddingX', '横向内边距', style.paddingX, 16, 0, 48),
      _slider('paddingY', '纵向内边距', style.paddingY, 15, 0, 48),
    ],
    ThemeComponentKind.dialog => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider('radius', '圆角', style.radius, _shape.dialogRadius, 0, 48),
      _slider('paddingX', '横向内边距', style.paddingX, 20, 0, 48),
      _slider('paddingY', '纵向内边距', style.paddingY, 20, 0, 48),
    ],
    ThemeComponentKind.sheet => [
      _colorField(context, 'border', '边框色', style.border),
      _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
      _slider('radius', '圆角', style.radius, _shape.sheetRadius, 0, 48),
      _slider('paddingX', '横向内边距', style.paddingX, 20, 0, 48),
      _slider('paddingY', '纵向内边距', style.paddingY, 24, 0, 48),
    ],
    ThemeComponentKind.listTile => [
      _slider('radius', '圆角', style.radius, _shape.tileRadius, 0, 48),
      _slider('paddingX', '横向内边距', style.paddingX, 16, 0, 48),
      _slider('paddingY', '纵向内边距', style.paddingY, 4, 0, 48),
    ],
    ThemeComponentKind.money => [
      _slider('fontSize', '字号', style.fontSize, _type.displaySize ?? 34, 8, 72),
      _weight('fontWeight', '字重', style.fontWeight, 700),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final field in _commonFields(context))
          Padding(padding: const EdgeInsets.only(bottom: 4), child: field),
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Text('细节', style: theme.settingsSection),
        ),
        for (final field in _advancedFields(context))
          Padding(padding: const EdgeInsets.only(bottom: 4), child: field),
      ],
    );
  }
}
