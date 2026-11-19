import 'package:flutter/cupertino.dart'
    show CupertinoSlidingSegmentedControl, CupertinoSwitch;
import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import './ledger_list_tile.dart';

/// 按主题 token 在 Material 与 Cupertino 之间切换的开关。
/// [controlKey] 落在实际控件上，测试与无障碍标识仍指向原生控件。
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
    if (context.ledgerComponents.usesCupertinoControls) {
      return CupertinoSwitch(
        key: controlKey,
        value: value,
        onChanged: onChanged,
        activeTrackColor: Theme.of(context).colorScheme.primary,
      );
    }
    return Switch(key: controlKey, value: value, onChanged: onChanged);
  }
}

/// 带标题与说明的开关行，形态跟随主题 token。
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
    if (context.ledgerComponents.usesCupertinoControls) {
      return LedgerListTile(
        key: controlKey,
        contentPadding: contentPadding,
        dense: dense ?? false,
        title: title,
        subtitle: subtitle,
        trailing: CupertinoSwitch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: Theme.of(context).colorScheme.primary,
        ),
      );
    }
    return SwitchListTile(
      key: controlKey,
      contentPadding: contentPadding,
      dense: dense ?? false,
      value: value,
      onChanged: onChanged,
      title: title,
      subtitle: subtitle,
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
