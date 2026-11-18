import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../widgets/color_field.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/settings_control_rows.dart';

const componentKindLabels = <ThemeComponentKind, String>{
  ThemeComponentKind.appBar: '顶栏',
  ThemeComponentKind.card: '卡片',
  ThemeComponentKind.button: '按钮',
  ThemeComponentKind.chip: '标签',
  ThemeComponentKind.navigation: '底部导航',
  ThemeComponentKind.input: '输入框',
  ThemeComponentKind.dialog: '对话框',
  ThemeComponentKind.sheet: '底部弹层',
  ThemeComponentKind.listTile: '列表项',
  ThemeComponentKind.money: '金额',
};

/// 单个组件的外观覆盖；保存时把 [ThemeComponentStyle] 返回给主题编辑器。
final class ComponentStylePage extends StatefulWidget {
  const ComponentStylePage({
    super.key,
    required this.kind,
    required this.style,
    required this.tokens,
    required this.dark,
  });

  final ThemeComponentKind kind;
  final ThemeComponentStyle style;
  final ThemeTokens tokens;
  final bool dark;

  @override
  State<ComponentStylePage> createState() => _ComponentStylePageState();
}

class _ComponentStylePageState extends State<ComponentStylePage> {
  late ThemeComponentStyle _draft = widget.style;

  void _update(ThemeComponentStyle Function(ThemeComponentStyle) change) {
    setState(() => _draft = change(_draft));
  }

  Key _fieldKey(String field) =>
      ValueKey('component-style-${widget.kind.name}-$field');

  Key _resetKey(String field) =>
      ValueKey('component-style-reset-${widget.kind.name}-$field');

  void _clear(String field) =>
      _update((style) => style.copyWith(clear: {field}));

  void _setColor(String field, int? value) => _update((style) {
    if (value == null) return style.copyWith(clear: {field});
    return switch (field) {
      'background' => style.copyWith(background: value),
      'foreground' => style.copyWith(foreground: value),
      'border' => style.copyWith(border: value),
      _ => style,
    };
  });

  void _setDouble(String field, double value) => _update((style) {
    return switch (field) {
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
    };
  });

  void _setWeight(String field, int value) => _update((style) {
    return field == 'fontWeight' ? style.copyWith(fontWeight: value) : style;
  });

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
        ColorField(
          label: label,
          value: value,
          allowClear: true,
          caption: caption,
          onChanged: (color) => _setColor(field, color),
        ),
        Row(
          children: [
            Text(value == null ? '跟随主题' : '已覆盖', style: theme.settingsCaption),
            const Spacer(),
            if (value != null)
              TextButton(
                key: _resetKey(field),
                onPressed: () => _clear(field),
                child: const Text('跟随主题'),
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
    final divisions = (max - min).round().clamp(1, 100);
    return SliderRow(
      key: _fieldKey(field),
      resetKey: _resetKey(field),
      label: label,
      value: value ?? fallback,
      min: min,
      max: max,
      divisions: divisions,
      format: format,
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

  List<Widget> _fields(BuildContext context) {
    final style = _draft;
    final shapes = context.ledgerShapes;
    final text = Theme.of(context).textTheme;
    final components = widget.tokens.components ?? const ThemeComponents();
    final base = switch (widget.kind) {
      ThemeComponentKind.appBar => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'foreground', '文字色', style.foreground),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('height', '高度', style.height, 56, 24, 120),
        _slider(
          'fontSize',
          '标题字号',
          style.fontSize,
          text.titleLarge?.fontSize ?? 21,
          8,
          72,
        ),
        _weight('fontWeight', '标题字重', style.fontWeight, 700),
      ],
      ThemeComponentKind.card => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'border', '边框色', style.border),
        _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
        _slider('radius', '圆角', style.radius, shapes.card, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
      ],
      ThemeComponentKind.button => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'foreground', '文字色', style.foreground),
        _colorField(context, 'border', '边框色', style.border),
        _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
        _slider('radius', '圆角', style.radius, shapes.button, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider(
          'height',
          '最小高度',
          style.height,
          components.buttonMinHeight,
          24,
          120,
        ),
        _slider(
          'paddingX',
          '横向内边距',
          style.paddingX,
          components.buttonPaddingX,
          0,
          48,
        ),
        _slider(
          'paddingY',
          '纵向内边距',
          style.paddingY,
          components.buttonPaddingY,
          0,
          48,
        ),
        _slider(
          'fontSize',
          '文字字号',
          style.fontSize,
          text.labelLarge?.fontSize ?? 14,
          8,
          72,
        ),
        _weight('fontWeight', '文字字重', style.fontWeight, 600),
      ],
      ThemeComponentKind.chip => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'foreground', '文字色', style.foreground),
        _colorField(context, 'border', '边框色', style.border),
        _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
        _slider('radius', '圆角', style.radius, shapes.chip, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('paddingX', '横向内边距', style.paddingX, 10, 0, 48),
        _slider('paddingY', '纵向内边距', style.paddingY, 8, 0, 48),
        _slider(
          'fontSize',
          '文字字号',
          style.fontSize,
          text.labelMedium?.fontSize ?? 12,
          8,
          72,
        ),
      ],
      ThemeComponentKind.navigation => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'foreground', '文字色', style.foreground),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('blur', '毛玻璃模糊', style.blur, 0, 0, 40),
        _slider('radius', '圆角', style.radius, shapes.navigation, 0, 48),
        _slider('height', '高度', style.height, 82, 24, 120),
        _slider('iconSize', '图标大小', style.iconSize, 24, 8, 48),
        _slider('fontSize', '文字字号', style.fontSize, 11, 8, 72),
      ],
      ThemeComponentKind.input => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'border', '边框色', style.border),
        _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
        _slider('radius', '圆角', style.radius, shapes.input, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('paddingX', '横向内边距', style.paddingX, 16, 0, 48),
        _slider('paddingY', '纵向内边距', style.paddingY, 15, 0, 48),
      ],
      ThemeComponentKind.dialog => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'foreground', '文字色', style.foreground),
        _colorField(context, 'border', '边框色', style.border),
        _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
        _slider('radius', '圆角', style.radius, shapes.dialog, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('paddingX', '横向内边距', style.paddingX, 20, 0, 48),
        _slider('paddingY', '纵向内边距', style.paddingY, 20, 0, 48),
      ],
      ThemeComponentKind.sheet => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'border', '边框色', style.border),
        _slider('borderWidth', '边框宽度', style.borderWidth, 0, 0, 8),
        _slider('radius', '圆角', style.radius, shapes.sheet, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('paddingX', '横向内边距', style.paddingX, 20, 0, 48),
        _slider('paddingY', '纵向内边距', style.paddingY, 24, 0, 48),
      ],
      ThemeComponentKind.listTile => [
        _colorField(context, 'background', '背景色', style.background),
        _colorField(context, 'foreground', '文字色', style.foreground),
        _slider('radius', '圆角', style.radius, shapes.tile, 0, 48),
        _slider('opacity', '透明度', style.opacity, 1, 0.2, 1),
        _slider('paddingX', '横向内边距', style.paddingX, 16, 0, 48),
        _slider('paddingY', '纵向内边距', style.paddingY, 4, 0, 48),
      ],
      ThemeComponentKind.money => [
        _colorField(context, 'foreground', '颜色', style.foreground),
        _slider(
          'fontSize',
          '字号',
          style.fontSize,
          text.headlineMedium?.fontSize ?? 34,
          8,
          72,
        ),
        _weight('fontWeight', '字重', style.fontWeight, 700),
      ],
    };
    return [
      for (final field in base)
        Padding(padding: const EdgeInsets.only(bottom: 6), child: field),
    ];
  }

  Widget _preview(ThemeComponentKind kind) {
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final shapes = context.ledgerShapes;
        return switch (kind) {
          ThemeComponentKind.appBar => Container(
            height: theme.appBarTheme.toolbarHeight ?? 56,
            color:
                theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface,
            alignment: Alignment.center,
            child: Text('页面标题', style: theme.appBarTheme.titleTextStyle),
          ),
          ThemeComponentKind.card => LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text('卡片内容', style: theme.textTheme.bodyMedium),
            ),
          ),
          ThemeComponentKind.button => Wrap(
            spacing: 10,
            children: [
              FilledButton(onPressed: () {}, child: const Text('按钮')),
              OutlinedButton(onPressed: () {}, child: const Text('次要')),
            ],
          ),
          ThemeComponentKind.chip => const Wrap(
            spacing: 8,
            children: [
              Chip(label: Text('标签')),
              Chip(label: Text('餐饮')),
            ],
          ),
          ThemeComponentKind.navigation => Container(
            height: 64,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(shapes.navigation),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Icon(Icons.receipt_long_outlined),
                Icon(Icons.account_balance_wallet_outlined),
                Icon(Icons.insights_outlined),
                Icon(Icons.settings_outlined),
              ],
            ),
          ),
          ThemeComponentKind.input => const TextField(
            decoration: InputDecoration(hintText: '输入内容'),
          ),
          ThemeComponentKind.dialog => Dialog(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('标题', style: theme.dialogTheme.titleTextStyle),
                  const SizedBox(height: 6),
                  Text('内容', style: theme.dialogTheme.contentTextStyle),
                ],
              ),
            ),
          ),
          ThemeComponentKind.sheet => Container(
            height: 90,
            decoration: BoxDecoration(
              color:
                  theme.bottomSheetTheme.backgroundColor ??
                  theme.colorScheme.surface,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(shapes.sheet),
              ),
            ),
            alignment: Alignment.center,
            child: Text('底部弹层', style: theme.textTheme.bodyMedium),
          ),
          ThemeComponentKind.listTile => const Card(
            child: ListTile(
              leading: Icon(Icons.circle_outlined),
              title: Text('列表项'),
              subtitle: Text('说明文字'),
            ),
          ),
          ThemeComponentKind.money => Text(
            '¥ 128.00',
            style: ledgerMoneyStyle(context),
          ),
        };
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final previewTheme = buildLedgerTheme(
      widget.dark ? Brightness.dark : Brightness.light,
      widget.tokens.replaceComponentStyle(
        widget.kind,
        _draft,
        dark: widget.dark,
      ),
    );
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        title: Text('${componentKindLabels[widget.kind] ?? '组件'}样式'),
        actions: [
          TextButton(
            key: const ValueKey('component-style-reset'),
            onPressed: () =>
                setState(() => _draft = const ThemeComponentStyle()),
            child: const Text('恢复默认'),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          context.ledgerSpacing.pagePadding,
          8,
          context.ledgerSpacing.pagePadding,
          32,
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: EdgeInsets.all(context.ledgerSpacing.cardPadding),
              child: Theme(data: previewTheme, child: _preview(widget.kind)),
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: EdgeInsets.all(context.ledgerSpacing.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _fields(context),
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            key: const ValueKey('component-style-done'),
            onPressed: () => Navigator.of(context).pop(_draft),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }
}
