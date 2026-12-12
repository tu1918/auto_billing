import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/fab_settings.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_fab.dart';
import '../widgets/ledger_glass_adaptation.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_app_bar.dart';

/// 右下角记一笔按钮的设置：显示开关、图标与外观。
///
/// 没有保存按钮，修改立即生效；位置在首页长按加号拖动调整，
/// 页面底部提供恢复默认。
final class FabSettingsPage extends StatefulWidget {
  const FabSettingsPage({super.key, required this.prefs, this.onSaved});

  final UiPrefsUseCase prefs;

  /// 每次修改落盘后回调，通知使用方刷新。
  final VoidCallback? onSaved;

  @override
  State<FabSettingsPage> createState() => _FabSettingsPageState();
}

class _FabSettingsPageState extends State<FabSettingsPage> {
  late FabSettings _settings = widget.prefs.fabSettings;

  /// 串行落盘：滑动等连续修改依次写入，保证最后一次生效且不乱序覆盖。
  Future<void> _queue = Future.value();

  void _update(FabSettings next) {
    setState(() => _settings = next);
    final prefs = widget.prefs;
    final onSaved = widget.onSaved;
    _queue = _queue
        .then((_) => prefs.setFabSettings(next))
        .then((_) => onSaved?.call())
        .catchError((Object error) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('保存加号设置失败：$error')));
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final fab = _settings;
    return Scaffold(
      appBar: const LedgerAppBar(title: Text('记一笔加号')),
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
              child: LedgerSwitchListTile(
                controlKey: const ValueKey('fab-enabled'),
                contentPadding: EdgeInsets.zero,
                value: fab.enabled,
                onChanged: (value) => _update(fab.copyWith(enabled: value)),
                title: const Text('显示'),
              ),
            ),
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
                          selected: fab.icon == entry.key,
                          onTap: () => _update(fab.copyWith(icon: entry.key)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _SliderRow(
                    label: '大小',
                    value: fab.size,
                    min: 40,
                    max: 96,
                    divisions: 28,
                    suffix: 'px',
                    onChanged: (value) => _update(fab.copyWith(size: value)),
                  ),
                  const SizedBox(height: 4),
                  Text('形状', style: theme.settingsItemTitle),
                  const SizedBox(height: 8),
                  LedgerSegmentedButton<FabShape>(
                    segments: const [
                      ButtonSegment(value: FabShape.circle, label: Text('圆形')),
                      ButtonSegment(value: FabShape.rounded, label: Text('圆角')),
                      ButtonSegment(value: FabShape.square, label: Text('方形')),
                    ],
                    selected: {fab.shape},
                    onSelectionChanged: (selection) =>
                        _update(fab.copyWith(shape: selection.first)),
                  ),
                  const SizedBox(height: 10),
                  Text('颜色跟随页面种子色，不单独设置', style: theme.settingsCaption),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          LedgerGlassButton(
            key: const ValueKey('fab-reset'),
            onPressed: () => _update(const FabSettings()),
            variant: LedgerGlassButtonVariant.transparent,
            foregroundColor: theme.colorScheme.primary,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.restart_alt_rounded, size: 18),
                SizedBox(width: 8),
                Text('恢复默认'),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '长按首页加号拖动即可调整位置；位置按屏幕比例保存，'
            '换设备或旋转后仍停在对应角落。',
            style: theme.settingsCaption,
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
          child: GlassSlider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: label,
            activeColor: theme.colorScheme.primary,
            inactiveColor: theme.colorScheme.surfaceContainerHighest,
            thumbColor: theme.colorScheme.surfaceBright,
            quality: ledgerGlassQualityOf(context),
            useOwnLayer: ledgerUsesLiquidGlass(context),
            settings: ledgerGlassSettingsOf(
              context,
              tint: theme.colorScheme.primary,
              opaqueRegular: false,
            ),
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
