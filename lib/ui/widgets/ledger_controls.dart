import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    this.liquid = false,
  });

  final Key? controlKey;
  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 设置里的重要开关固定使用包内原生液态玻璃外观。
  final bool liquid;

  @override
  Widget build(BuildContext context) {
    final liquid = this.liquid || ledgerUsesLiquidGlass(context);
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 67,
      height: 44,
      child: Center(
        child: _GlassSwitchInteraction(
          key: controlKey,
          value: value,
          onChanged: onChanged,
          // 液态态不覆盖任何视觉参数，保留包内原生 iOS 抬升透镜和默认配色；
          // 常规态仍用包控件，只把表面映射到主题实心色。
          child: liquid
              ? GlassSwitch(
                  value: value,
                  onChanged: onChanged,
                  width: 63,
                  height: 28,
                  quality: ledgerGlassQualityOf(context),
                  useOwnLayer: true,
                  enableHaptics: false,
                )
              : GlassSwitch(
                  value: value,
                  onChanged: onChanged,
                  width: 63,
                  height: 28,
                  activeColor: colors.primary,
                  inactiveColor: colors.surfaceContainerHighest,
                  thumbColor: colors.surfaceBright,
                  quality: ledgerGlassQualityOf(context),
                  useOwnLayer: false,
                  enableHaptics: false,
                ),
        ),
      ),
    );
  }
}

/// GlassSwitch 在 iOS 真机上可能出现焦点反馈但不完成手势。这里接管点击 /
/// 横向拖动，仅保留包控件绘制玻璃轨道和滑块。
final class _GlassSwitchInteraction extends StatefulWidget {
  const _GlassSwitchInteraction({
    super.key,
    required this.value,
    required this.onChanged,
    required this.child,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget child;

  @override
  State<_GlassSwitchInteraction> createState() =>
      _GlassSwitchInteractionState();
}

final class _GlassSwitchInteractionState
    extends State<_GlassSwitchInteraction> {
  bool _dragReachedOpposite = false;

  void _toggle() {
    if (widget.onChanged == null) return;
    unawaited(HapticFeedback.lightImpact());
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onChanged == null) {
      return Opacity(opacity: 0.5, child: IgnorePointer(child: widget.child));
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggle,
      onHorizontalDragStart: (_) => _dragReachedOpposite = false,
      onHorizontalDragUpdate: (details) {
        // 视觉仍以受控 value 为准；拖过中线后立即交给宿主更新。
        if (!_dragReachedOpposite &&
            (widget.value
                ? details.localPosition.dx < 31.5
                : details.localPosition.dx > 31.5)) {
          _dragReachedOpposite = true;
          _toggle();
        }
      },
      onHorizontalDragEnd: (_) => _dragReachedOpposite = false,
      onHorizontalDragCancel: () => _dragReachedOpposite = false,
      child: IgnorePointer(child: widget.child),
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
    this.leading,
    this.liquid = false,
  });

  final Key? controlKey;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final Widget? leading;

  /// 传给 [LedgerSwitch]；重要设置固定保留原生液态玻璃开关。
  final bool liquid;

  @override
  Widget build(BuildContext context) {
    // ListTile.onTap 会把开关也变成整行按钮的手势竞争区。文案侧单独接管，
    // 开关保持自己的 Tap/Drag 手势，避免触屏上被整行选中而不回调。
    Widget? textControl(Widget? child) {
      if (child == null || onChanged == null) return child;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged!(!value),
        child: child,
      );
    }

    return LedgerListTile(
      // 开关行是表单控件，不是主题编辑的可选组件。若继续注册成
      // listTile target，编辑态外层的 AbsorbPointer 会拦掉开关点击。
      kind: null,
      contentPadding: contentPadding,
      dense: dense ?? false,
      leading: leading,
      title: textControl(title),
      subtitle: textControl(subtitle),
      onTap: null,
      trailing: LedgerSwitch(
        controlKey: controlKey,
        value: value,
        onChanged: onChanged,
        liquid: liquid,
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
