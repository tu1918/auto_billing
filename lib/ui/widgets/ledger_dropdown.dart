import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/ui_prefs.dart';
import '../theme/ledger_theme.dart';
import 'glass_effect.dart';
import 'ledger_glass_surface.dart';

export '../theme/ledger_theme.dart'
    show kLedgerMenuMaxHeight, kLedgerMenuRadius;

/// 统一的取值下拉，替代直接使用 [DropdownButtonFormField] /
/// [DropdownButton]。
///
/// 触发器始终使用同一套输入框圆角、内边距和表面层级；玻璃档位
/// 只替换材质。菜单高度默认受控（[kLedgerMenuMaxHeight]），圆角
/// 跟随主题缩放；其余参数与 [DropdownButtonFormField] 一致。
/// 不指定 [decoration] 时按内联紧凑形态渲染（无下划线）。
final class LedgerSelect<T extends Object?> extends StatelessWidget {
  const LedgerSelect({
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

  /// 落在内层表单控件上的测试/无障碍标识，避免包装层重复命中。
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inline = decoration == null;
    final sourceDecoration = decoration ?? const InputDecoration(isDense: true);
    final style = context.ledgerComponentStyle(ThemeComponentKind.input);
    final radius = style?.radius == null
        ? context.ledgerShapes.input
        : style!.radius! * context.ledgerShapes.scale;
    final borderRadius = context.ledgerShapes.exact(radius);
    final baseColor = style?.background != null
        ? Color(style!.background!)
        : theme.brightness == Brightness.dark
        ? colors.surfaceContainer
        : colors.surfaceContainerLowest;
    final side = style?.border == null && style?.borderWidth == null
        ? Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.72),
            width: 0.75,
          )
        : Border.all(
            color: style?.border == null
                ? colors.outlineVariant
                : Color(style!.border!),
            width: style?.borderWidth ?? 1,
          );
    final plainBorder = OutlineInputBorder(
      borderRadius: borderRadius,
      borderSide: BorderSide.none,
    );
    final contentPadding =
        sourceDecoration.contentPadding ??
        EdgeInsets.symmetric(
          horizontal: style?.paddingX ?? (inline ? 12 : 16),
          vertical: style?.paddingY ?? (inline ? 7 : 14),
        );
    final fieldDecoration = sourceDecoration.copyWith(
      filled: false,
      fillColor: Colors.transparent,
      contentPadding: contentPadding,
      border: plainBorder,
      enabledBorder: plainBorder,
      focusedBorder: plainBorder.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 1.25),
      ),
      errorBorder: plainBorder.copyWith(
        borderSide: BorderSide(color: colors.error),
      ),
      focusedErrorBorder: plainBorder.copyWith(
        borderSide: BorderSide(color: colors.error, width: 1.25),
      ),
    );

    return LedgerGlassSurface(
      color: baseColor,
      radius: radius,
      border: side,
      child: DropdownButtonFormField<T>(
        key: controlKey,
        initialValue: initialValue,
        items: items,
        onChanged: onChanged,
        validator: validator,
        decoration: fieldDecoration,
        isExpanded: isExpanded,
        isDense: isDense ?? inline,
        menuMaxHeight: menuMaxHeight,
        dropdownColor: _ledgerMenuSurface(context, baseColor),
        elevation: 3,
        borderRadius: context.ledgerShapes.circular(kLedgerMenuRadius),
        iconEnabledColor: colors.onSurfaceVariant,
      ),
    );
  }
}

Color _ledgerMenuSurface(BuildContext context, Color base) {
  final mode = MediaQuery.highContrastOf(context)
      ? GlassEffectMode.off
      : GlassEffectScope.maybeOf(context);
  final tuning = GlassTuningScope.maybeOf(context);
  final transparency = switch (mode) {
    GlassEffectMode.off => tuning.offTransparency,
    GlassEffectMode.frosted => tuning.blurTransparency,
    GlassEffectMode.liquid => tuning.liquidTransparency,
  };
  // 菜单是临时功能层，保留足够底色保证文字对比；滑杆仍会让它
  // 比卡片略透，视觉上与触发器的材质档位一致。
  final minAlpha = mode == GlassEffectMode.off ? 0.88 : 0.84;
  return base.withValues(alpha: (1.0 - transparency).clamp(minAlpha, 1.0));
}

/// 长按列表项弹出菜单的锚点。
///
/// 优先用按下处的全局坐标 [globalPosition]，菜单从按点向下展开；
/// 取不到坐标时退回 [context] 所在行的右下角。行容器含外边距时会
/// 横跨整屏，所以用零宽锚点而不是整行矩形。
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

/// 统一的动作菜单，替代直接使用 [PopupMenuButton]。
///
/// 菜单默认从控件下方弹出（[PopupMenuPosition.under]），高度受控、
/// 超出可滚动；圆角、底色走全局 [PopupMenuThemeData]。
/// 实际 [PopupMenuButton] 使用调用方传入的 key，按类型取控件继续可用。
final class LedgerPopupMenu<T extends Object?> extends StatelessWidget {
  const LedgerPopupMenu({
    Key? key,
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
  }) : _controlKey = key;

  final Key? _controlKey;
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final base =
        color ??
        theme.popupMenuTheme.color ??
        (theme.brightness == Brightness.dark
            ? colors.surfaceContainerLow
            : colors.surfaceContainerLowest);
    final menuShape =
        shape ??
        RoundedRectangleBorder(
          borderRadius: context.ledgerShapes.circular(kLedgerMenuRadius),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.72),
            width: 0.75,
          ),
        );
    return Theme(
      data: theme.copyWith(
        popupMenuTheme: theme.popupMenuTheme.copyWith(
          color: color ?? _ledgerMenuSurface(context, base),
          shape: menuShape,
          surfaceTintColor: Colors.transparent,
        ),
      ),
      child: PopupMenuButton<T>(
        key: _controlKey,
        itemBuilder: itemBuilder,
        initialValue: initialValue,
        onSelected: onSelected,
        enabled: enabled ?? true,
        tooltip: tooltip,
        icon: icon,
        iconSize: iconSize,
        padding: padding ?? const EdgeInsets.all(8),
        offset: offset ?? Offset.zero,
        color: color,
        shape: shape,
        elevation: elevation,
        shadowColor: shadowColor,
        surfaceTintColor: surfaceTintColor,
        menuPadding: menuPadding,
        constraints: (constraints ?? const BoxConstraints(minWidth: 148))
            .copyWith(maxHeight: menuMaxHeight),
        position: PopupMenuPosition.under,
        child: child,
      ),
    );
  }
}
