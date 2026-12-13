import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';
import 'ledger_glass_surface.dart';
import 'theme_edit_target.dart';

/// 统一顶栏：左侧返回 / 回顶钮，右侧工具收纳在同一颗托盘材质里。
///
/// 没有主题背景图时，浮层控件直接使用托盘材质；有背景图的旧主题包
/// 仍保留整条组件表面，避免破坏用户自定义的绘制意图。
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
  Widget buildContent(BuildContext context) => _LedgerBar(widget: this);
}

final class _LedgerBar extends StatelessWidget {
  const _LedgerBar({required this.widget});

  final LedgerAppBar widget;

  @override
  Widget build(BuildContext context) {
    final style = context.ledgerComponentStyle(ThemeComponentKind.appBar);
    final image = context.ledgerComponentImage(ThemeComponentKind.appBar);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appBarTheme = theme.appBarTheme;
    final foreground = style?.foreground == null
        ? appBarTheme.foregroundColor ?? colors.onSurface
        : Color(style!.foreground!);
    final hasImage = image != null;
    final hasComponentSurface =
        !hasImage &&
        style != null &&
        (style.background != null ||
            style.opacity != null ||
            style.blur != null ||
            style.radius != null);

    final appBar = AppBar(
      key: const ValueKey('ledger-app-bar'),
      title: widget.title,
      leading: _buildLeading(context, foreground),
      automaticallyImplyLeading: false,
      centerTitle: widget.centerTitle ?? false,
      actions: _buildActions(context, foreground),
      bottom: widget.bottom,
      toolbarHeight: widget.toolbarHeight,
      primary: widget.primary,
      backgroundColor: Colors.transparent,
      foregroundColor: foreground,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 6,
      leadingWidth: 56,
      actionsPadding: const EdgeInsets.only(right: 8),
    );

    final Widget content;
    if (hasImage) {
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
    } else if (hasComponentSurface) {
      final radius = style.radius == null
          ? 0.0
          : style.radius! * context.ledgerShapes.scale;
      final color = style.background == null
          ? (appBarTheme.backgroundColor ?? colors.surface)
          : Color(style.background!);
      content = LedgerGlassSurface(
        color: color,
        radius: radius,
        opacity: style.opacity ?? 1,
        blurSigma: style.blur ?? 0,
        child: appBar,
      );
    } else {
      content = appBar;
    }
    return content;
  }

  Widget? _buildLeading(BuildContext context, Color foreground) {
    if (widget.leading != null) return widget.leading;
    if (!widget.automaticallyImplyLeading) {
      return _CircleGlassButton(
        tooltip: '返回顶部',
        foregroundColor: foreground,
        onPressed: () => _scrollToTop(context),
        child: const Icon(Icons.vertical_align_top_rounded, size: 21),
      );
    }
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    return canPop
        ? _CircleGlassButton(
            tooltip: '返回',
            foregroundColor: foreground,
            onPressed: () => Navigator.of(context).maybePop(),
            child: SizedBox.square(
              dimension: 20,
              child: FittedBox(
                child: BackButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
          )
        : _CircleGlassButton(
            tooltip: '返回顶部',
            foregroundColor: foreground,
            onPressed: () => _scrollToTop(context),
            child: const Icon(Icons.vertical_align_top_rounded, size: 21),
          );
  }

  List<Widget>? _buildActions(BuildContext context, Color foreground) {
    final actions = widget.actions;
    if (actions == null || actions.isEmpty) return null;
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? Theme.of(context).colorScheme.surfaceContainerLowest
        : Color(navStyle!.background!);
    return [
      GlassContainer(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        shape: const LiquidRoundedSuperellipse(borderRadius: 1000),
        settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
        quality: ledgerGlassQualityOf(context),
        child: IconTheme.merge(
          data: IconThemeData(color: foreground, size: 21),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: foreground),
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          ),
        ),
      ),
    ];
  }

  void _scrollToTop(BuildContext context) {
    final controller = PrimaryScrollController.maybeOf(context);
    if (controller != null && controller.hasClients) {
      controller.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }
}

/// 独立圆钮与右侧工具包共用托盘材质。
final class _CircleGlassButton extends StatelessWidget {
  const _CircleGlassButton({
    required this.child,
    required this.tooltip,
    required this.foregroundColor,
    this.onPressed,
  });

  final Widget child;
  final String tooltip;
  final Color foregroundColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? Theme.of(context).colorScheme.surfaceContainerLowest
        : Color(navStyle!.background!);
    return Tooltip(
      message: tooltip,
      child: GlassButton.custom(
        width: 40,
        height: 40,
        onTap: onPressed ?? () {},
        enabled: onPressed != null,
        shape: const LiquidOval(),
        settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
        quality: ledgerGlassQualityOf(context),
        child: IconTheme.merge(
          data: IconThemeData(color: foregroundColor, size: 20),
          child: child,
        ),
      ),
    );
  }
}
