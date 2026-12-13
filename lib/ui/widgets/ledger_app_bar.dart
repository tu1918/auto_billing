import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';
import 'ledger_glass_surface.dart';
import 'theme_edit_target.dart';

/// 统一顶栏：标题居中，返回 / 回顶与页面工具是独立液态玻璃控件。
///
/// 顶栏本身不再画整条玻璃背景；液态动效只属于每颗浮层控件，避免
/// 控件嵌进整条组件表面后失去按压反馈，也避免长按命中串到整条栏。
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
    this.showScrollToTop = false,
  }) : super(kind: ThemeComponentKind.appBar);

  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool? centerTitle;
  final PreferredSizeWidget? bottom;
  final double? toolbarHeight;
  final bool automaticallyImplyLeading;
  final bool primary;

  /// 根页签滚动后显示回顶钮；返回按钮优先级更高。
  final bool showScrollToTop;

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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appBarTheme = theme.appBarTheme;
    final horizontalInset = 20 * context.ledgerSpacing.scale;
    final foreground = style?.foreground == null
        ? appBarTheme.foregroundColor ?? colors.onSurface
        : Color(style!.foreground!);

    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? colors.surfaceContainerLowest
        : Color(navStyle!.background!);

    final appBar = AppBar(
      key: const ValueKey('ledger-app-bar'),
      title: _buildTitle(context, foreground),
      leading: _buildLeading(context, foreground),
      automaticallyImplyLeading: false,
      centerTitle: widget.centerTitle ?? true,
      actions: [?_buildActions(context)],
      bottom: widget.bottom,
      toolbarHeight: widget.toolbarHeight,
      primary: widget.primary,
      backgroundColor: Colors.transparent,
      foregroundColor: foreground,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: horizontalInset,
      leadingWidth: horizontalInset * 2 + 48,
      actionsPadding: EdgeInsets.only(right: horizontalInset),
    );

    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: LedgerGlassSurface(
              key: const ValueKey('ledger-app-bar-blur'),
              color: navColor,
              radius: 0,
              opacity: 0.24,
              blurSigma: 24,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        appBar,
      ],
    );
  }

  Widget? _buildTitle(BuildContext context, Color foreground) {
    final title = widget.title;
    if (title == null) return null;
    final style = context.ledgerComponentStyle(ThemeComponentKind.appBar);
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: foreground,
        fontSize: style?.fontSize == null
            ? context.ledgerType(17)
            : style!.fontSize! * context.ledgerSpacing.scale,
        fontWeight: style?.fontWeight == null
            ? FontWeight.w600
            : FontWeight.values[style!.fontWeight! ~/ 100 - 1],
      ),
      child: title,
    );
  }

  Widget? _buildLeading(BuildContext context, Color foreground) {
    final Widget? button;
    if (widget.leading != null) {
      button = widget.leading;
    } else if (!widget.automaticallyImplyLeading) {
      button = widget.showScrollToTop
          ? _CircleGlassButton(
              tooltip: '返回顶部',
              foregroundColor: foreground,
              onPressed: () => _scrollToTop(context),
              child: const Icon(Icons.vertical_align_top_rounded, size: 18),
            )
          : null;
    } else {
      final canPop = ModalRoute.of(context)?.canPop ?? false;
      button = canPop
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
          : widget.showScrollToTop
          ? _CircleGlassButton(
              tooltip: '返回顶部',
              foregroundColor: foreground,
              onPressed: () => _scrollToTop(context),
              child: const Icon(Icons.vertical_align_top_rounded, size: 18),
            )
          : null;
    }

    final horizontalInset = 20 * context.ledgerSpacing.scale;
    return Padding(
      padding: EdgeInsets.only(left: horizontalInset),
      child: SizedBox.square(
        dimension: 48,
        child: AnimatedSwitcher(
          key: const ValueKey('ledger-app-bar-leading-switcher'),
          duration: _chromeDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.topLeft,
            children: [
              ...previousChildren,
              if (currentChild != null) currentChild,
            ],
          ),
          transitionBuilder: (child, animation) {
            final curved = animation.drive(
              CurveTween(curve: Curves.easeOutCubic),
            );
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                alignment: Alignment.topLeft,
                scale: Tween<double>(begin: 0.88, end: 1).animate(curved),
                child: child,
              ),
            );
          },
          child:
              button ??
              const SizedBox.shrink(
                key: ValueKey('ledger-app-bar-leading-empty'),
              ),
        ),
      ),
    );
  }

  Widget? _buildActions(BuildContext context) {
    final actions = widget.actions;
    if (actions == null || actions.isEmpty) return null;
    return Row(mainAxisSize: MainAxisSize.min, children: actions);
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

const _chromeDuration = Duration(milliseconds: 220);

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
        width: 48,
        height: 48,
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
