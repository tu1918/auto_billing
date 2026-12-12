import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';

export '../theme/ledger_theme.dart'
    show kLedgerMenuMaxHeight, kLedgerMenuRadius;

/// 宽形玻璃触发器统一用胶囊形，避免默认椭圆在横向拉长后变形。
const LiquidRoundedSuperellipse _ledgerCapsuleShape = LiquidRoundedSuperellipse(
  borderRadius: 1000,
);

/// 统一的取值下拉。
///
/// Trigger 和弹出菜单都使用 `liquid_glass_widgets`。液态模式使用完整光学
/// 参数；常规模式保留同一套按压、弹簧和形变，但关闭折射、模糊和光照。
final class LedgerSelect<T extends Object?> extends StatefulWidget {
  const LedgerSelect({
    super.key,
    this.controlKey,
    required this.items,
    this.initialValue,
    this.onChanged,
    this.validator,
    this.decoration,
    this.isExpanded = true,
    this.isDense,
    this.menuMaxHeight = kLedgerMenuMaxHeight,
  });

  /// 落在触发器上的测试/无障碍标识。
  final Key? controlKey;
  final List<DropdownMenuItem<T>> items;
  final T? initialValue;
  final ValueChanged<T?>? onChanged;
  final String? Function(T?)? validator;
  final InputDecoration? decoration;
  final bool isExpanded;
  final bool? isDense;
  final double menuMaxHeight;

  @override
  State<LedgerSelect<T>> createState() => _LedgerSelectState<T>();
}

class _LedgerSelectState<T extends Object?> extends State<LedgerSelect<T>> {
  late T? _value = widget.initialValue;

  @override
  void didUpdateWidget(covariant LedgerSelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue) {
      _value = widget.initialValue;
    }
  }

  DropdownMenuItem<T>? get _selected {
    for (final item in widget.items) {
      if (item.value == _value) return item;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final inline = widget.decoration == null;
    return FormField<T>(
      initialValue: _value,
      validator: widget.validator,
      builder: (field) {
        final colors = Theme.of(context).colorScheme;
        final liquid = ledgerUsesLiquidGlass(context);
        final selected = _selected;
        final label = widget.decoration?.labelText;
        final hint = widget.decoration?.hintText;
        final content =
            selected?.child ??
            Text(
              hint ?? label ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.onSurfaceVariant),
            );
        final trigger = GlassPopover(
          popoverWidth: _popoverWidth(),
          popoverBorderRadius: kLedgerMenuRadius,
          quality: ledgerGlassQualityOf(context),
          settings: ledgerGlassSettingsOf(
            context,
            tint: colors.surfaceContainerLow,
          ),
          glowIntensity: ledgerUsesLiquidGlass(context) ? 0.35 : 0,
          triggerBuilder: (context, toggle) => GlassButton.custom(
            key: widget.controlKey,
            onTap: toggle,
            enabled: widget.onChanged != null,
            width: widget.isExpanded ? double.infinity : null,
            height: inline ? 36 : null,
            shape: _ledgerCapsuleShape,
            style: GlassButtonStyle.filled,
            surfaceStyle: ledgerGlassButtonStyleOf(context),
            color: liquid ? null : colors.surfaceContainerLow,
            tintColor: colors.primary,
            quality: liquid ? ledgerGlassQualityOf(context) : null,
            useOwnLayer: liquid,
            settings: liquid
                ? ledgerGlassSettingsOf(
                    context,
                    tint: colors.surfaceContainerLow,
                  )
                : null,
            stretch: liquid ? 0.32 : 0.16,
            interactionScale: liquid ? 1.03 : 1.015,
            child: InputDecorator(
              isEmpty: selected == null,
              decoration: (widget.decoration ?? const InputDecoration())
                  .copyWith(
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    errorText: field.errorText,
                    contentPadding: inline
                        ? const EdgeInsets.symmetric(horizontal: 12)
                        : const EdgeInsets.fromLTRB(14, 8, 10, 8),
                    suffixIcon: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: colors.primary,
                    ),
                  ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: content,
              ),
            ),
          ),
          contentBuilder: (context, close) => Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.menuMaxHeight),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in widget.items)
                      _LedgerPopoverOption(
                        key: item.key,
                        enabled: item.enabled,
                        selected: item.value == _value,
                        onTap: () {
                          if (!item.enabled) return;
                          item.onTap?.call();
                          setState(() => _value = item.value);
                          field.didChange(item.value);
                          widget.onChanged?.call(item.value);
                          close();
                        },
                        child: item.child,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        if (widget.onChanged == null) {
          return Opacity(opacity: 0.55, child: trigger);
        }
        return trigger;
      },
    );
  }

  double _popoverWidth() {
    final available = MediaQuery.sizeOf(context).width - 24;
    return math.min(math.max(220.0, available), 360.0);
  }
}

/// 统一的动作菜单。
///
/// 保留现有 `PopupMenuItem` 的自定义内容，但触发器和菜单表面、开合形变
/// 改由 `liquid_glass_widgets` 提供。
final class LedgerPopupMenu<T extends Object?> extends StatelessWidget {
  const LedgerPopupMenu({
    super.key,
    required this.itemBuilder,
    this.initialValue,
    this.onSelected,
    this.enabled,
    this.tooltip,
    this.icon,
    this.iconSize,
    this.padding,
    this.child,
    this.offset,
    this.color,
    this.shape,
    this.elevation,
    this.shadowColor,
    this.surfaceTintColor,
    this.menuPadding,
    this.constraints,
    this.menuMaxHeight = kLedgerMenuMaxHeight,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final T? initialValue;
  final PopupMenuItemSelected<T>? onSelected;
  final bool? enabled;
  final String? tooltip;
  final Widget? icon;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;
  final Widget? child;
  final Offset? offset;
  final Color? color;
  final ShapeBorder? shape;
  final double? elevation;
  final Color? shadowColor;
  final Color? surfaceTintColor;
  final EdgeInsetsGeometry? menuPadding;
  final BoxConstraints? constraints;
  final double menuMaxHeight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final liquid = ledgerUsesLiquidGlass(context);
    final width = constraints?.maxWidth;
    final popoverColor = color ?? colors.surfaceContainerLow;
    final roundedShape = shape;
    final popoverRadius =
        roundedShape is RoundedRectangleBorder &&
            roundedShape.borderRadius is BorderRadius
        ? (roundedShape.borderRadius as BorderRadius).topLeft.x
        : kLedgerMenuRadius;
    final screenPadding = switch (menuPadding) {
      final EdgeInsets value => value,
      _ => const EdgeInsets.all(12),
    };
    final triggerPadding =
        padding ?? (child != null ? EdgeInsets.zero : const EdgeInsets.all(8));
    final triggerChild =
        child ??
        IconTheme.merge(
          data: IconThemeData(size: iconSize),
          child: icon ?? const Icon(Icons.more_horiz),
        );
    final button = GlassPopover(
      popoverWidth: width != null && width.isFinite
          ? width.clamp(148.0, 360.0)
          : 248,
      popoverBorderRadius: popoverRadius,
      screenPadding: screenPadding,
      quality: ledgerGlassQualityOf(context),
      settings: ledgerGlassSettingsOf(context, tint: popoverColor),
      glowIntensity: ledgerUsesLiquidGlass(context) ? 0.35 : 0,
      triggerBuilder: (context, toggle) => GlassButton.custom(
        onTap: toggle,
        enabled: enabled ?? true,
        shape: _ledgerCapsuleShape,
        style: GlassButtonStyle.transparent,
        surfaceStyle: ledgerGlassButtonStyleOf(context),
        color: liquid ? null : Colors.transparent,
        tintColor: popoverColor,
        quality: liquid ? ledgerGlassQualityOf(context) : null,
        useOwnLayer: liquid,
        settings: liquid
            ? ledgerGlassSettingsOf(context, tint: popoverColor)
            : null,
        stretch: liquid ? 0.24 : 0.12,
        interactionScale: liquid ? 1.03 : 1.015,
        child: Padding(padding: triggerPadding, child: triggerChild),
      ),
      contentBuilder: (context, close) {
        final items = itemBuilder(context);
        return Material(
          type: MaterialType.transparency,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: menuMaxHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in items)
                    if (item is PopupMenuItem<T>)
                      _LedgerPopoverOption(
                        key: item.key,
                        enabled: item.enabled,
                        selected: item.value == initialValue,
                        showCheck: false,
                        height: item.height,
                        padding: item.padding,
                        onTap: () {
                          if (!item.enabled) return;
                          item.onTap?.call();
                          onSelected?.call(item.value as T);
                          close();
                        },
                        child: item.child ?? const SizedBox.shrink(),
                      )
                    else if (item is PopupMenuDivider)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Divider(
                          height: item.height,
                          color: colors.outlineVariant.withValues(alpha: 0.5),
                        ),
                      ),
                ],
              ),
            ),
          ),
        );
      },
    );
    final labelled = tooltip == null
        ? button
        : Tooltip(message: tooltip!, child: button);
    if (enabled ?? true) return labelled;
    return Opacity(opacity: 0.55, child: labelled);
  }
}

final class _LedgerPopoverOption extends StatefulWidget {
  const _LedgerPopoverOption({
    super.key,
    required this.enabled,
    required this.selected,
    required this.onTap,
    required this.child,
    this.height,
    this.padding,
    this.showCheck = true,
  });

  final bool enabled;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final bool showCheck;

  @override
  State<_LedgerPopoverOption> createState() => _LedgerPopoverOptionState();
}

class _LedgerPopoverOptionState extends State<_LedgerPopoverOption> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = context.ledgerShapes.circular(16);
    return AnimatedScale(
      scale: _pressed && !reduceMotion ? 0.985 : 1,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: Material(
        color: widget.selected
            ? colors.primary.withValues(alpha: 0.1)
            : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: widget.enabled ? widget.onTap : null,
          onTapDown: widget.enabled
              ? (_) => setState(() => _pressed = true)
              : null,
          onTapCancel: widget.enabled
              ? () => setState(() => _pressed = false)
              : null,
          onTapUp: widget.enabled
              ? (_) => setState(() => _pressed = false)
              : null,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.height ?? 44),
            child: Padding(
              padding:
                  widget.padding ??
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Opacity(
                opacity: widget.enabled ? 1 : 0.5,
                child: Row(
                  children: [
                    Expanded(child: widget.child),
                    if (widget.selected && widget.showCheck) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: colors.primary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 长按列表项弹出菜单的锚点。
RelativeRect ledgerMenuAnchor(BuildContext context, Offset? globalPosition) {
  const fallback = RelativeRect.fromLTRB(16, 200, 16, 200);
  final overlayBox =
      Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
  if (overlayBox == null) return fallback;
  if (globalPosition != null) {
    final anchor = overlayBox.globalToLocal(globalPosition);
    return RelativeRect.fromRect(
      Rect.fromLTWH(anchor.dx, anchor.dy, 0, 0),
      Offset.zero & overlayBox.size,
    );
  }
  final rowBox = context.findRenderObject();
  if (rowBox is! RenderBox || !rowBox.attached) return fallback;
  final rowRect = Rect.fromPoints(
    rowBox.localToGlobal(Offset.zero, ancestor: overlayBox),
    rowBox.localToGlobal(
      rowBox.size.bottomRight(Offset.zero),
      ancestor: overlayBox,
    ),
  );
  return RelativeRect.fromRect(
    Rect.fromLTRB(rowRect.right, rowRect.bottom, rowRect.right, rowRect.bottom),
    Offset.zero & overlayBox.size,
  );
}
