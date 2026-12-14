import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'ledger_glass_adaptation.dart';

enum LedgerGlassButtonVariant { filled, prominent, transparent }

/// Shared action control with the package's press spring in both glass modes.
final class LedgerGlassButton extends StatelessWidget {
  const LedgerGlassButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.tooltip,
    this.width,
    this.height = 44,
    this.size = GlassButtonSize.medium,
    this.variant = LedgerGlassButtonVariant.filled,
    this.tintColor,
    this.foregroundColor,
    this.semanticLabel,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final String? tooltip;
  final double? width;
  final double height;

  /// 文本按钮走 package 的 native 尺寸预设；否则 `GlassButton.custom`
  /// 会回落到 legacy oval，中文标签看起来不像 Liquid Glass 按钮。
  final GlassButtonSize size;
  final LedgerGlassButtonVariant variant;
  final Color? tintColor;
  final Color? foregroundColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final liquid = ledgerUsesLiquidGlass(context);
    final tint = tintColor ?? colors.primary;
    // 液态玻璃的彩色填充很容易显塑料感：普通按钮保持无色玻璃，
    // 语义色交给图标 / 文案自己承载。常规模式仍沿用原来的淡色底。
    final neutralLiquid = liquid && variant == LedgerGlassButtonVariant.filled;
    final content = foregroundColor == null
        ? child
        : DefaultTextStyle.merge(
            style: TextStyle(color: foregroundColor),
            child: IconTheme.merge(
              data: IconThemeData(color: foregroundColor),
              child: child,
            ),
          );
    final button = GlassButton.custom(
      width: width,
      height: height,
      size: size,
      onTap: onPressed ?? () {},
      enabled: onPressed != null,
      label: semanticLabel ?? '',
      style: switch (variant) {
        LedgerGlassButtonVariant.filled => GlassButtonStyle.filled,
        LedgerGlassButtonVariant.prominent => GlassButtonStyle.prominent,
        LedgerGlassButtonVariant.transparent => GlassButtonStyle.transparent,
      },
      surfaceStyle: ledgerGlassButtonStyleOf(context),
      color: liquid ? null : tint.withValues(alpha: 0.08),
      tintColor: neutralLiquid ? null : tint,
      quality: liquid ? ledgerGlassQualityOf(context) : null,
      useOwnLayer: liquid,
      settings: liquid
          ? ledgerGlassSettingsOf(
              context,
              tint: neutralLiquid ? colors.surfaceContainerHigh : tint,
            )
          : null,
      stretch: liquid ? 0.38 : 0.18,
      interactionScale: liquid ? 1.04 : 1.02,
      child: content,
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
