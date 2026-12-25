import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_surface.dart';
import 'theme_edit_target.dart';

/// 与 [ListTile] 同参的列表项。主题给列表项配了背景 / 组件图 / 毛玻璃时，
/// 在文字和点击层下面铺一层表面；没有覆盖时行为与原生完全一致。
final class LedgerListTile extends StatefulWidget {
  const LedgerListTile({
    super.key,
    this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.onLongPressAt,
    this.leading,
    this.contentPadding,
    this.dense,
    this.visualDensity,
    this.isThreeLine,
    this.tileColor,
    this.minVerticalPadding,
    this.horizontalTitleGap,
    this.minLeadingWidth,
    this.themed = true,
    this.kind = ThemeComponentKind.listTile,
    this.styleKind,
  });

  final Widget? title;
  final Widget? subtitle;
  final Widget? trailing;
  final GestureTapCallback? onTap;
  final GestureLongPressCallback? onLongPress;

  /// 带按下坐标的长按回调，下拉菜单按它定位；传入后替代 [onLongPress]。
  /// 坐标是按下时的全局位置，长按触发时用来锚定弹出菜单。
  final void Function(Offset? globalPosition)? onLongPressAt;

  final Widget? leading;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;
  final VisualDensity? visualDensity;
  final bool? isThreeLine;
  final Color? tileColor;
  final double? minVerticalPadding;
  final double? horizontalTitleGap;
  final double? minLeadingWidth;

  /// 表单里的布局行可以关掉组件背景图，避免颜色选择器也铺图。
  final bool themed;

  /// 编辑态里注册的组件类别；null 表示由外层目标接管，不重复注册。
  final ThemeComponentKind? kind;

  /// 读取哪个类别的文字 / 表面样式；缺省跟随 [kind]。
  final ThemeComponentKind? styleKind;

  @override
  State<LedgerListTile> createState() => _LedgerListTileState();
}

class _LedgerListTileState extends State<LedgerListTile> {
  /// 最近一次按下的全局坐标；长按回调里用它当菜单锚点。
  Offset? _pointerDownPosition;

  @override
  Widget build(BuildContext context) {
    final styleKind = widget.styleKind ?? widget.kind;
    final style = styleKind == null
        ? null
        : context.ledgerComponentStyle(styleKind);
    final image = widget.themed && widget.kind != null && styleKind != null
        ? context.ledgerComponentImage(styleKind)
        : null;
    final hasSurface =
        widget.kind != null &&
        (image != null ||
            (style != null &&
                (style.background != null ||
                    style.blur != null ||
                    style.opacity != null ||
                    style.border != null ||
                    style.radius != null)));
    final foreground = style?.foreground == null
        ? null
        : Color(style!.foreground!);
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.bodyLarge;
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final tile = ListTile(
      title: widget.title,
      subtitle: widget.subtitle,
      titleTextStyle: foreground == null
          ? titleStyle
          : titleStyle?.copyWith(color: foreground),
      subtitleTextStyle: foreground == null
          ? subtitleStyle
          : subtitleStyle?.copyWith(color: foreground),
      trailing: widget.trailing,
      onTap: widget.onTap,
      onLongPress: widget.onLongPressAt == null
          ? widget.onLongPress
          : () => widget.onLongPressAt!(_pointerDownPosition),
      leading: widget.leading,
      contentPadding: widget.contentPadding,
      dense: widget.dense,
      visualDensity: widget.visualDensity,
      isThreeLine: widget.isThreeLine,
      tileColor: hasSurface ? Colors.transparent : widget.tileColor,
      textColor: foreground,
      iconColor: foreground,
      minVerticalPadding: widget.minVerticalPadding,
      horizontalTitleGap: widget.horizontalTitleGap,
      minLeadingWidth: widget.minLeadingWidth,
    );
    final Widget content;
    if (!hasSurface) {
      content = tile;
    } else {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final shape = theme.listTileTheme.shape;
      final radius = style?.radius != null
          ? style!.radius! * context.ledgerShapes.scale
          : shape is RoundedRectangleBorder &&
                shape.borderRadius is BorderRadius
          ? (shape.borderRadius as BorderRadius).topLeft.x
          : context.ledgerShapes.tile;
      final side = style?.border == null && style?.borderWidth == null
          ? null
          : Border.all(
              color: style?.border == null
                  ? colors.outlineVariant
                  : Color(style!.border!),
              width: style?.borderWidth ?? 1,
            );
      content = LedgerGlassSurface(
        color: style?.background == null
            ? (widget.tileColor ?? colors.surfaceContainerLowest)
            : Color(style!.background!),
        radius: radius,
        opacity: style?.opacity ?? 1,
        blurSigma: style?.blur ?? 0,
        image: image,
        imageKind: widget.kind == null ? null : styleKind,
        border: side,
        child: Material(type: MaterialType.transparency, child: tile),
      );
    }
    final themedContent = widget.kind == null
        ? content
        : ThemeEditTarget(kind: widget.kind!, child: content);
    if (widget.onLongPressAt == null) return themedContent;
    // 只记录按下坐标，不参与手势竞争：长按仍由 ListTile 自己识别（保留按压反馈）。
    return Listener(
      onPointerDown: (event) => _pointerDownPosition = event.position,
      child: themedContent,
    );
  }
}
