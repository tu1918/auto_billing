import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';

export '../theme/ledger_theme.dart'
    show kLedgerMenuMaxHeight, kLedgerMenuRadius;

/// 统一的取值下拉，替代直接使用 [DropdownButtonFormField] /
/// [DropdownButton]。
///
/// 菜单高度默认受控（[kLedgerMenuMaxHeight]），圆角跟随主题缩放；
/// 其余参数与 [DropdownButtonFormField] 一致，就地替换即可。
/// 不指定 [decoration] 时按内联紧凑形态渲染（无边框、无下划线）。
final class LedgerSelect<T extends Object?> extends StatelessWidget {
  const LedgerSelect({
    this.controlKey,
    required this.items,
    this.initialValue,
    this.onChanged,
    this.validator,
    this.decoration = const InputDecoration(
      isDense: true,
      border: InputBorder.none,
      contentPadding: EdgeInsets.zero,
    ),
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
  final InputDecoration decoration;
  final bool isExpanded;
  final bool? isDense;
  final double menuMaxHeight;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<T>(
      key: controlKey,
      initialValue: initialValue,
      items: items,
      onChanged: onChanged,
      validator: validator,
      decoration: decoration,
      isExpanded: isExpanded,
      isDense: isDense ?? false,
      menuMaxHeight: menuMaxHeight,
      elevation: 3,
      borderRadius: context.ledgerShapes.circular(kLedgerMenuRadius),
    );
  }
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
/// 继承自 [PopupMenuButton]，按类型取控件的老代码继续可用。
final class LedgerPopupMenu<T extends Object?> extends PopupMenuButton<T> {
  LedgerPopupMenu({
    super.key,
    required super.itemBuilder,
    super.initialValue,
    super.onSelected,
    super.enabled,
    super.tooltip,
    super.icon,
    super.iconSize,
    super.padding,
    super.child,
    super.offset,
    super.color,
    super.shape,
    super.elevation,
    super.shadowColor,
    super.surfaceTintColor,
    super.menuPadding,
    BoxConstraints? constraints,
    double menuMaxHeight = kLedgerMenuMaxHeight,
  }) : super(
         constraints:
             (constraints ?? const BoxConstraints(minWidth: 148)).copyWith(
               maxHeight: menuMaxHeight,
             ),
         position: PopupMenuPosition.under,
       );
}
