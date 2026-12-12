import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'ledger_glass_adaptation.dart';
import './ledger_list_tile.dart';

/// 全局统一的玻璃开关。
///
/// 轨道在三种玻璃档位下始终使用同一尺寸、圆角、边框与滑块几何；
/// 档位只替换轨道的材质参数；按压、拖拽和回弹由包内控件负责。
final class LedgerSwitch extends StatelessWidget {
  const LedgerSwitch({
    super.key,
    this.controlKey,
    required this.value,
    required this.onChanged,
  });

  final Key? controlKey;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final trackColor = value ? colors.primary : colors.surfaceContainerHighest;
    final thumbColor = value ? colors.onPrimary : colors.surfaceBright;
    return SizedBox(
      width: 67,
      height: 44,
      child: Center(
        child: GlassSwitch(
          key: controlKey,
          value: value,
          onChanged: onChanged,
          width: 63,
          height: 28,
          activeColor: trackColor,
          inactiveColor: colors.surfaceContainerHighest,
          thumbColor: thumbColor,
          quality: ledgerGlassQualityOf(context),
          useOwnLayer: ledgerUsesLiquidGlass(context),
          settings: ledgerGlassSettingsOf(
            context,
            tint: trackColor,
            opaqueRegular: false,
          ),
          enableHaptics: true,
        ),
      ),
    );
  }
}

/// 带标题与说明的开关行。
///
/// 行本身与开关都走同一套主题排版和玻璃材质，Material / Cupertino
/// 主题不再产生两种不同的开关外观。
final class LedgerSwitchListTile extends StatelessWidget {
  const LedgerSwitchListTile({
    super.key,
    this.controlKey,
    this.contentPadding,
    this.dense,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
  });

  final Key? controlKey;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) {
    return LedgerListTile(
      contentPadding: contentPadding,
      dense: dense ?? false,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: LedgerSwitch(
        controlKey: controlKey,
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// 单选的 SegmentedButton；Cupertino 主题下换成滑动分段控件。
final class LedgerSegmentedButton<T extends Object> extends StatelessWidget {
  const LedgerSegmentedButton({
    super.key,
    this.controlKey,
    this.showSelectedIcon = true,
    this.style,
    required this.segments,
    required this.selected,
    required this.onSelectionChanged,
  });

  final Key? controlKey;
  final bool showSelectedIcon;
  final ButtonStyle? style;
  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedIndex = segments.indexWhere(
      (segment) => selected.contains(segment.value),
    );
    final glassSegments = [
      for (final segment in segments)
        GlassSegment(
          label: _segmentLabel(segment.label),
          semanticLabel: _segmentLabel(segment.label),
          enabled: segment.enabled,
        ),
    ];
    final control = segments.length > 6
        ? GlassSegmentedControl.scrollable(
            key: controlKey,
            segments: glassSegments,
            selectedIndex: selectedIndex < 0 ? 0 : selectedIndex,
            onSegmentSelected: onSelectionChanged == null
                ? (_) {}
                : (index) {
                    if (!segments[index].enabled) return;
                    onSelectionChanged!({segments[index].value});
                  },
            height: 36,
            backgroundKey: null,
            quality: ledgerGlassQualityOf(context),
            useOwnLayer: ledgerUsesLiquidGlass(context),
            enabled: onSelectionChanged != null,
          )
        : GlassSegmentedControl(
            key: controlKey,
            segments: glassSegments,
            selectedIndex: selectedIndex < 0 ? 0 : selectedIndex,
            onSegmentSelected: onSelectionChanged == null
                ? (_) {}
                : (index) {
                    if (!segments[index].enabled) return;
                    onSelectionChanged!({segments[index].value});
                  },
            height: 36,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            indicatorColor: theme.colorScheme.surfaceBright,
            activeSelectedColor: theme.colorScheme.onSurface,
            quality: ledgerGlassQualityOf(context),
            useOwnLayer: ledgerUsesLiquidGlass(context),
            settings: ledgerGlassSettingsOf(
              context,
              tint: theme.colorScheme.surfaceContainerHighest,
            ),
            indicatorSettings: ledgerGlassSettingsOf(
              context,
              tint: theme.colorScheme.surfaceBright,
            ),
            enabled: onSelectionChanged != null,
          );
    if (selectedIndex < 0 || onSelectionChanged == null) {
      return Opacity(opacity: 0.55, child: control);
    }
    return control;
  }

  String _segmentLabel(Widget? widget) {
    if (widget is Text) {
      return widget.data ?? widget.textSpan?.toPlainText() ?? '';
    }
    return '选项';
  }
}
