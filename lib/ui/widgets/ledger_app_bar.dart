import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'glass_effect.dart';
import 'ledger_glass_surface.dart';
import 'theme_edit_target.dart';

/// 标题栏统一入口。没有组件覆盖时就是原生 [AppBar]；
/// 配了背景图 / 模糊 / 圆角后换成可绘制表面的版本。
final class LedgerAppBar extends EditableComponent
    implements PreferredSizeWidget {
  const LedgerAppBar({
    super.key,
    this.title,
    this.actions,
    this.leading,
    this.centerTitle,
    this.bottom,
    this.toolbarHeight,
    this.automaticallyImplyLeading = true,
    this.primary = true,
  }) : super(kind: ThemeComponentKind.appBar);

  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool? centerTitle;
  final PreferredSizeWidget? bottom;
  final double? toolbarHeight;
  final bool automaticallyImplyLeading;
  final bool primary;

  @override
  Size get preferredSize => Size.fromHeight(
    (toolbarHeight ?? kToolbarHeight) + (bottom?.preferredSize.height ?? 0),
  );

  @override
  Widget buildContent(BuildContext context) {
    final style = context.ledgerComponentStyle(ThemeComponentKind.appBar);
    final image = context.ledgerComponentImage(ThemeComponentKind.appBar);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appBarTheme = theme.appBarTheme;
    final hasSurface =
        image != null ||
        (style != null &&
            (style.background != null ||
                style.opacity != null ||
                style.blur != null ||
                style.radius != null)) ||
        ledgerGlassSurfaceRequested(context);
    final appBar = AppBar(
      title: title,
      actions: actions,
      leading: leading,
      centerTitle: centerTitle,
      bottom: bottom,
      toolbarHeight: toolbarHeight,
      automaticallyImplyLeading: automaticallyImplyLeading,
      primary: primary,
      backgroundColor: hasSurface ? Colors.transparent : null,
      foregroundColor: style?.foreground == null
          ? null
          : Color(style!.foreground!),
      surfaceTintColor: Colors.transparent,
      elevation: hasSurface ? 0 : null,
      scrolledUnderElevation: hasSurface ? 0 : null,
    );
    final Widget content;
    if (!hasSurface) {
      content = appBar;
    } else {
      final radius = style?.radius == null
          ? 0.0
          : style!.radius! * context.ledgerShapes.scale;
      final color = style?.background == null
          ? (appBarTheme.backgroundColor ?? colors.surface)
          : Color(style!.background!);
      content = ClipRRect(
        borderRadius: context.ledgerShapes.exact(radius),
        child: Stack(
          children: [
            Positioned.fill(
              child: LedgerGlassSurface(
                color: color,
                radius: 0,
                opacity: style?.opacity ?? 1,
                blurSigma: style?.blur ?? 0,
                image: image,
                imageKind: ThemeComponentKind.appBar,
                child: const SizedBox.expand(),
              ),
            ),
            appBar,
          ],
        ),
      );
    }
    return content;
  }
}
