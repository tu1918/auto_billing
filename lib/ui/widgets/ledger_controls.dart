import 'package:flutter/cupertino.dart'
    show CupertinoSlidingSegmentedControl, CupertinoSwitch;
import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import 'ledger_glass_surface.dart';
import './ledger_list_tile.dart';

/// 全局统一的玻璃开关。
///
/// 轨道在三种玻璃档位下始终使用同一尺寸、圆角、边框与滑块几何；
/// 档位只替换轨道的材质参数。测试和无障碍标识仍落在内部的
/// [CupertinoSwitch] 上。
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
      width: 59,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: 51,
            height: 31,
            child: LedgerGlassSurface(
              color: trackColor,
              radius: 15.5,
              border: Border.all(
                color: (value ? colors.primary : colors.outlineVariant)
                    .withValues(alpha: 0.52),
                width: 0.75,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          CupertinoSwitch(
            key: controlKey,
            value: value,
            onChanged: onChanged,
            activeTrackColor: Colors.transparent,
            inactiveTrackColor: Colors.transparent,
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
            thumbColor: thumbColor,
          ),
        ],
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
    if (!context.ledgerComponents.usesCupertinoControls) {
      return SegmentedButton<T>(
        key: controlKey,
        showSelectedIcon: showSelectedIcon,
        style: style,
        segments: segments,
        selected: selected,
        onSelectionChanged: onSelectionChanged,
      );
    }

    final theme = Theme.of(context);
    final disabled = {
      for (final segment in segments)
        if (!segment.enabled) segment.value,
    };
    return CupertinoSlidingSegmentedControl<T>(
      key: controlKey,
      groupValue: selected.isEmpty ? null : selected.first,
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
      thumbColor: theme.colorScheme.surface,
      children: {
        for (final segment in segments)
          segment.value: segment.label ?? const SizedBox.shrink(),
      },
      onValueChanged: (value) {
        if (value == null || disabled.contains(value)) return;
        onSelectionChanged?.call({value});
      },
    );
  }
}
