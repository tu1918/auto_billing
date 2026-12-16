import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';
import 'ledger_glass_surface.dart';
import 'page_toolbar.dart';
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
    this.leadingToolbar,
    this.leadingWidth,
    this.centerTitle,
    this.bottom,
    this.toolbarHeight,
    this.automaticallyImplyLeading = true,
    this.primary = true,
  }) : super(kind: ThemeComponentKind.appBar);

  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final Widget? leadingToolbar;
  final double? leadingWidth;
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
  Widget buildContent(BuildContext context) => _LedgerBar(bar: this);
}

final class _LedgerBar extends StatefulWidget {
  const _LedgerBar({required this.bar});

  final LedgerAppBar bar;

  @override
  State<_LedgerBar> createState() => _LedgerBarState();
}

final class _LedgerBarState extends State<_LedgerBar> {
  /// 上一次真正渲染出来的 leading 宽度。回顶键出现 / 消失时用它作为
  /// 动画起点；`TweenAnimationBuilder` 只比较 tween.end，直接把当前目标
  /// 同时写进 begin/end 会让宽度瞬间跳变。
  double? _renderedLeadingWidth;

  LedgerAppBar get bar => widget.bar;

  /// 当前帧真正生效的 leading 槽宽，由 TweenAnimationBuilder 写入。
  double _slotWidth = 0;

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

    final targetLeadingWidth =
        bar.leadingWidth ??
        horizontalInset * 2 + PageToolbar.itemExtentOf(context);
    final beginLeadingWidth = _renderedLeadingWidth ?? targetLeadingWidth;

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
        // AppBar 的 leadingWidth 是布局属性，无法被子控件自己的尺寸动画
        // 带动。这里让标题让位与回顶钮的展开同步，避免按钮出现时标题
        // 和右侧工具瞬移。
        TweenAnimationBuilder<double>(
          tween: Tween<double>(
            begin: beginLeadingWidth,
            end: targetLeadingWidth,
          ),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, animatedLeadingWidth, _) {
            _renderedLeadingWidth = animatedLeadingWidth;
            _slotWidth = animatedLeadingWidth;
            return AppBar(
              key: const ValueKey('ledger-app-bar'),
              title: _buildTitle(context, foreground),
              leading: _buildLeading(context, foreground),
              automaticallyImplyLeading: false,
              centerTitle: bar.centerTitle ?? true,
              actions: [?_buildActions(context)],
              bottom: bar.bottom,
              toolbarHeight: bar.toolbarHeight,
              primary: bar.primary,
              backgroundColor: Colors.transparent,
              foregroundColor: foreground,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              // 工具栏自带内距，中间不再额外留白：标题能否精确居中取决于
              // `leadingWidth + titleSpacing` 不超过半宽减去标题半径，左侧
              // 三枚圆钮时这段余量只有几 px，必须由工具栏自己算准。
              titleSpacing: bar.leadingToolbar == null ? horizontalInset : 0.0,
              leadingWidth: animatedLeadingWidth,
              actionsPadding: EdgeInsets.only(right: horizontalInset),
            );
          },
        ),
      ],
    );
  }

  Widget? _buildTitle(BuildContext context, Color foreground) {
    final title = bar.title;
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
    if (bar.leadingToolbar != null) {
      final horizontalInset = 20 * context.ledgerSpacing.scale;
      // leadingWidth 是 AppBar 的布局属性，整槽让位；工具自己按同样的
      // duration/curve 展开。工具按自然宽度排布在槽位左侧，允许按压膨胀
      // 画出槽位边界：玻璃按钮点按时会向外长 17pt，若裁在槽宽内，圆钮
      // 就会被切出一条直边。这里的 OverflowBox 只负责布局松弛，不裁剪。
      return SizedBox(
        width: _slotWidth - horizontalInset,
        child: Padding(
          padding: EdgeInsets.only(left: horizontalInset),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              child: bar.leadingToolbar,
            ),
          ),
        ),
      );
    } else if (bar.leading != null) {
      button = bar.leading;
    } else if (!bar.automaticallyImplyLeading) {
      button = null;
    } else {
      final canPop = ModalRoute.of(context)?.canPop ?? false;
      button = canPop
          ? _CircleGlassButton(
              tooltip: '返回',
              foregroundColor: foreground,
              onPressed: () => Navigator.of(context).maybePop(),
              // 直接用统一尺寸的图标，避免 BackButton 的 48pt 命中区被
              // FittedBox 整体缩小后，箭头只剩 10pt。
              child: const Icon(Icons.arrow_back_ios_new_rounded),
            )
          : null;
    }

    if (button == null) return null;
    final horizontalInset = 20 * context.ledgerSpacing.scale;
    // AppBar 的 leading 槽是紧约束；直接放 SizedBox.square 会被拉满整槽，
    // 圆钮就被压成椭圆。用 Align 放松约束，让按钮保持与页面工具一致的圆形。
    return Padding(
      padding: EdgeInsets.only(left: horizontalInset),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox.square(
          dimension: PageToolbar.itemExtentOf(context),
          child: button,
        ),
      ),
    );
  }

  Widget? _buildActions(BuildContext context) {
    final actions = bar.actions;
    if (actions == null || actions.isEmpty) return null;
    // 页面直接用 IconButton 声明顶栏动作时，也收进同一套 44pt / 20pt
    // 几何，避免 Material 默认 48pt 命中区比页面工具高出一截。
    final extent = PageToolbar.itemExtentOf(context);
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: Size.square(extent),
          maximumSize: Size.square(extent),
          padding: EdgeInsets.zero,
          iconSize: PageToolbar.iconSizeOf(context),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: actions),
    );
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
    final extent = PageToolbar.itemExtentOf(context);
    return Tooltip(
      message: tooltip,
      child: GlassButton.custom(
        width: extent,
        height: extent,
        onTap: onPressed ?? () {},
        enabled: onPressed != null,
        shape: const LiquidOval(),
        settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
        quality: ledgerGlassQualityOf(context),
        child: IconTheme.merge(
          data: IconThemeData(
            color: foregroundColor,
            size: PageToolbar.iconSizeOf(context),
          ),
          child: child,
        ),
      ),
    );
  }
}
