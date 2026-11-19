import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/fab_settings.dart';
import '../theme/ledger_theme.dart';
import '../widgets/color_field.dart';
import '../widgets/ledger_fab.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_app_bar.dart';

/// 右下角记一笔按钮：显示方式、拖动位置预览、图标与外观。
final class FabSettingsPage extends StatefulWidget {
  const FabSettingsPage({super.key, required this.prefs, this.onSaved});

  final UiPrefsUseCase prefs;
  final VoidCallback? onSaved;

  @override
  State<FabSettingsPage> createState() => _FabSettingsPageState();
}

class _FabSettingsPageState extends State<FabSettingsPage> {
  late FabSettings _draft = widget.prefs.fabSettings;
  bool _saving = false;

  void _update(FabSettings next) => setState(() => _draft = next);

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.prefs.setFabSettings(_draft);
      widget.onSaved?.call();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存加号设置失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('记一笔加号'),
        actions: [
          TextButton(
            key: const ValueKey('fab-reset'),
            onPressed: _saving ? null : () => _update(const FabSettings()),
            child: const Text('恢复默认'),
          ),
        ],
      ),
      body: ListView(
        key: const ValueKey('fab-settings-list'),
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          32,
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: EdgeInsets.all(spacing.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('显示方式', style: theme.settingsCardTitle),
                  const SizedBox(height: 6),
                  Text(
                    '跟随骨架时，紧凑骨架显示浮动加号，托盘与 iOS 骨架使用自带入口。',
                    style: theme.settingsCaption,
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<FabVisibility>(
                    key: const ValueKey('fab-visibility'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: FabVisibility.followShell,
                        label: Text('跟随骨架'),
                      ),
                      ButtonSegment(
                        value: FabVisibility.always,
                        label: Text('始终显示'),
                      ),
                      ButtonSegment(
                        value: FabVisibility.hidden,
                        label: Text('隐藏'),
                      ),
                    ],
                    selected: {_draft.visibility},
                    onSelectionChanged: (selection) =>
                        _update(_draft.copyWith(visibility: selection.first)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _FabPreview(
            settings: _draft,
            onMoved: (x, y) => _update(_draft.copyWith(x: x, y: y)),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: Padding(
              padding: EdgeInsets.all(spacing.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('外观', style: theme.settingsCardTitle),
                  const SizedBox(height: 10),
                  Text('图标', style: theme.settingsItemTitle),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in fabIconChoices.entries)
                        _IconChoice(
                          name: entry.key,
                          icon: entry.value,
                          selected: _draft.icon == entry.key,
                          onTap: () =>
                              _update(_draft.copyWith(icon: entry.key)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _SliderRow(
                    label: '大小',
                    value: _draft.size,
                    min: 40,
                    max: 96,
                    divisions: 28,
                    suffix: 'px',
                    onChanged: (value) => _update(_draft.copyWith(size: value)),
                  ),
                  const SizedBox(height: 4),
                  Text('形状', style: theme.settingsItemTitle),
                  const SizedBox(height: 8),
                  SegmentedButton<FabShape>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: FabShape.circle, label: Text('圆形')),
                      ButtonSegment(value: FabShape.rounded, label: Text('圆角')),
                      ButtonSegment(value: FabShape.square, label: Text('方形')),
                    ],
                    selected: {_draft.shape},
                    onSelectionChanged: (selection) =>
                        _update(_draft.copyWith(shape: selection.first)),
                  ),
                  const SizedBox(height: 8),
                  ColorField(
                    label: '按钮颜色',
                    value: _draft.background,
                    allowClear: true,
                    caption: '未设置时跟随主题主色',
                    onChanged: (value) => _update(
                      value == null
                          ? _draft.copyWith(clearBackground: true)
                          : _draft.copyWith(background: value),
                    ),
                  ),
                  ColorField(
                    label: '图标颜色',
                    value: _draft.foreground,
                    allowClear: true,
                    caption: '未设置时跟随主题前景色',
                    onChanged: (value) => _update(
                      value == null
                          ? _draft.copyWith(clearForeground: true)
                          : _draft.copyWith(foreground: value),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('fab-save'),
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? '正在保存…' : '保存位置与外观'),
          ),
          const SizedBox(height: 10),
          Text(
            '拖动预览里的加号到想要的位置，再点保存。位置按屏幕比例保存，'
            '换设备或旋转后仍然停在对应角落。',
            style: theme.settingsCaption,
          ),
        ],
      ),
    );
  }
}

final class _FabPreview extends StatelessWidget {
  const _FabPreview({required this.settings, required this.onMoved});

  final FabSettings settings;
  final void Function(double x, double y) onMoved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shapes = context.ledgerShapes;
    final colors = theme.colorScheme;
    const inset = 12.0;
    return LedgerGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                Text('位置预览', style: theme.settingsCardTitle),
                const Spacer(),
                Text('拖动即可调整', style: theme.settingsCaption),
              ],
            ),
          ),
          SizedBox(
            height: 380,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxX = constraints.maxWidth - inset * 2 - settings.size;
                final maxY = constraints.maxHeight - inset * 2 - settings.size;
                final travelX = maxX > 0 ? maxX : 0.0;
                final travelY = maxY > 0 ? maxY : 0.0;
                return Stack(
                  children: [
                    Positioned.fill(
                      child: Container(
                        color: colors.surface,
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: shapes.panelRadius,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '总资产',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: colors.onPrimary.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '¥ 1,280.00',
                                    style: ledgerMoneyStyle(
                                      context,
                                      color: colors.onPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            for (var i = 0; i < 4; i++) ...[
                              Container(
                                height: 46,
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: BoxDecoration(
                                  color: colors.surfaceContainerLowest,
                                  borderRadius: shapes.tileRadius,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: inset + travelX * settings.x,
                      top: inset + travelY * settings.y,
                      child: Draggable<String>(
                        data: 'fab',
                        dragAnchorStrategy: childDragAnchorStrategy,
                        feedback: LedgerFab(
                          settings: settings,
                          onPressed: () {},
                        ),
                        childWhenDragging: SizedBox(
                          width: settings.size,
                          height: settings.size,
                        ),
                        onDragEnd: (details) {
                          if (travelX <= 0 || travelY <= 0) return;
                          final box = context.findRenderObject();
                          if (box is! RenderBox) return;
                          final local = box.globalToLocal(details.offset);
                          onMoved(
                            ((local.dx - inset) / travelX).clamp(0.0, 1.0),
                            ((local.dy - inset) / travelY).clamp(0.0, 1.0),
                          );
                        },
                        child: LedgerFab(settings: settings, onPressed: () {}),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      bottom: 8,
                      child: Text(
                        '位置 ${(settings.x * 100).round()}% · '
                        '${(settings.y * 100).round()}%',
                        style: theme.settingsCaption,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

final class _IconChoice extends StatelessWidget {
  const _IconChoice({
    required this.name,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shapes = context.ledgerShapes;
    return Semantics(
      button: true,
      selected: selected,
      label: '$name 图标',
      child: InkWell(
        key: ValueKey('fab-icon-$name'),
        onTap: onTap,
        borderRadius: shapes.circular(12),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: selected ? colors.primaryContainer : colors.surface,
            borderRadius: shapes.circular(12),
            border: Border.all(
              color: selected ? colors.primary : colors.outlineVariant,
            ),
          ),
          child: Icon(
            icon,
            size: 22,
            color: selected ? colors.onPrimaryContainer : colors.onSurface,
          ),
        ),
      ),
    );
  }
}

final class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.suffix = '',
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        SizedBox(width: 58, child: Text(label, style: theme.settingsCaption)),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            '${value.toStringAsFixed(0)}$suffix',
            style: theme.settingsCaption,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}
