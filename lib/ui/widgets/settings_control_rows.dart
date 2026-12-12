import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/ledger_theme.dart';
import 'ledger_dropdown.dart';
import 'ledger_glass_adaptation.dart';

/// 设置页里的滑块行；可显示「跟随主题」并提供单项重置。
final class SliderRow extends StatelessWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.format,
    this.onReset,
    this.resetKey,
    this.following = false,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final String Function(double value)? format;
  final VoidCallback? onReset;
  final Key? resetKey;
  final bool following;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.settingsCaption?.copyWith(
      fontSize: context.ledgerType(12),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: Text(label, style: caption)),
                    if (following) ...[
                      const SizedBox(width: 6),
                      Text(
                        '跟随主题',
                        style: caption?.copyWith(
                          fontSize: context.ledgerType(10),
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Text(
                format?.call(value) ?? value.toStringAsFixed(0),
                style: caption,
                textAlign: TextAlign.end,
              ),
              if (onReset != null)
                IconButton(
                  key: resetKey,
                  tooltip: '跟随主题',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  onPressed: onReset,
                  icon: const Icon(Icons.restart_alt, size: 16),
                ),
            ],
          ),
          SizedBox(
            height: 40,
            child: GlassSlider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              label: label,
              activeColor: theme.colorScheme.primary,
              inactiveColor: theme.colorScheme.surfaceContainerHighest,
              thumbColor: theme.colorScheme.surfaceBright,
              trackHeight: 3,
              thumbRadius: 8,
              quality: ledgerGlassQualityOf(context),
              useOwnLayer: ledgerUsesLiquidGlass(context),
              settings: ledgerGlassSettingsOf(
                context,
                tint: theme.colorScheme.primary,
                opaqueRegular: false,
              ),
              semanticFormatterCallback: format,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

/// 字重下拉。
final class WeightDropdown extends StatelessWidget {
  const WeightDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.onReset,
    this.resetKey,
    this.following = false,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final VoidCallback? onReset;
  final Key? resetKey;
  final bool following;

  @override
  Widget build(BuildContext context) => DropdownRow<int>(
    label: label,
    value: value,
    items: const {
      100: '100',
      200: '200',
      300: '300',
      400: '400',
      500: '500',
      600: '600',
      700: '700',
      800: '800',
      900: '900',
    },
    onChanged: onChanged,
    onReset: onReset,
    resetKey: resetKey,
    following: following,
  );
}

/// 设置页里的下拉行；可显示「跟随主题」并提供单项重置。
final class DropdownRow<T> extends StatelessWidget {
  const DropdownRow({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.onReset,
    this.resetKey,
    this.following = false,
  });

  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;
  final VoidCallback? onReset;
  final Key? resetKey;
  final bool following;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.settingsCaption?.copyWith(
                    fontSize: context.ledgerType(12),
                  ),
                ),
                if (following)
                  Text(
                    '跟随主题',
                    style: theme.settingsCaption?.copyWith(
                      fontSize: context.ledgerType(10),
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 88, maxWidth: 128),
            child: LedgerSelect<T>(
              initialValue: value,
              items: [
                for (final entry in items.entries)
                  DropdownMenuItem<T>(
                    value: entry.key,
                    child: Text(entry.value),
                  ),
              ],
              onChanged: (next) {
                if (next != null) onChanged(next);
              },
            ),
          ),
          if (onReset != null)
            IconButton(
              key: resetKey,
              tooltip: '跟随主题',
              visualDensity: VisualDensity.compact,
              onPressed: onReset,
              icon: const Icon(Icons.restart_alt, size: 18),
            ),
        ],
      ),
    );
  }
}
