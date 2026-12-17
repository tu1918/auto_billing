import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/model/page_tool.dart';
import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';

typedef PageToolPopoverContentBuilder = Widget Function(
  BuildContext context,
  VoidCallback close,
);

extension _PageToolVisuals on PageTool {
  String get label => switch (this) {
    PageTool.openSettings => '设置',
    PageTool.filter => '筛选',
    PageTool.toggleAmounts => '金额显隐',
    PageTool.txnSummary => '汇总',
    PageTool.txnDetail => '明细',
    PageTool.notifications => '对账待办',
    PageTool.recurring => '本月周期性收支',
    PageTool.editStrips => '编辑提示条',
    PageTool.import => '导入账单',
    PageTool.batch => '批量操作',
    PageTool.themeEdit => '主题编辑',
  };

  IconData get icon => switch (this) {
    PageTool.openSettings => Icons.settings_outlined,
    PageTool.filter => Icons.tune_rounded,
    PageTool.toggleAmounts => Icons.visibility_off_outlined,
    PageTool.txnSummary => Icons.bar_chart_outlined,
    PageTool.txnDetail => Icons.receipt_long_outlined,
    PageTool.notifications => Icons.notifications_outlined,
    PageTool.recurring => Icons.event_repeat_outlined,
    PageTool.editStrips => Icons.dashboard_customize_outlined,
    PageTool.import => Icons.file_download_outlined,
    PageTool.batch => Icons.checklist_rtl,
    PageTool.themeEdit => Icons.palette_outlined,
  };
}

/// 页面工具；按钮尺寸在页面滚动时保持不变。
///
/// 每颗工具占一个 `iconSize + 2 * 13 * scale` 的正方形槽位：单枚工具因此
/// 是真正的圆，多枚工具拼成等高药丸。常用工具直接平铺，低频工具由最后
/// 一颗按钮展开；三个工具按 `1 + 2` 分成两组，四个工具按 `1 + 1 + 2` 分成
/// 三组，让常用动作更容易扫读。
final class PageToolbar extends StatelessWidget {
  const PageToolbar({
    super.key,
    required this.pinned,
    this.collapsed = const [],
    this.badgeCounts = const {},
    this.onAction,
    this.foregroundColor,
    this.id = 'page-toolbar',
    this.showScrollToTop = false,
    this.onScrollToTop,
    this.singleGroup = false,
    this.popoverItem,
    this.popoverContentBuilder,
    this.popoverWidth = 336,
  });

  final List<PageTool> pinned;
  final List<PageTool> collapsed;
  final Map<PageTool, int> badgeCounts;
  final ValueChanged<PageTool>? onAction;
  final Color? foregroundColor;
  final String id;
  final bool showScrollToTop;
  final VoidCallback? onScrollToTop;
  final bool singleGroup;

  /// 某一项由外部提供玻璃弹窗内容时，不只是回调 [onAction]，而是让整颗
  /// 工具药丸作为 [GlassPopover] 的触发器；其余工具仍各走各的点击逻辑。
  final PageTool? popoverItem;
  final PageToolPopoverContentBuilder? popoverContentBuilder;
  final double popoverWidth;

  /// 顶栏浮层控件的统一图标尺寸。
  ///
  /// iOS 原生工具栏按钮的视觉高度约 40pt、图标约 20pt；这里保留 20pt
  /// 图标，圆钮 / 药丸统一收到 44pt，既贴近原生密度，也守住 44pt 最小
  /// 命中区。页面工具栏、返回键、回顶键和规划页日期选择器都从这里取值。
  static const double buttonIconSize = 20;
  static const double buttonPadding = 12;

  static double iconSizeOf(BuildContext context) {
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    return navStyle?.iconSize ?? buttonIconSize * context.ledgerSpacing.scale;
  }

  static double itemPaddingOf(BuildContext context) =>
      buttonPadding * context.ledgerSpacing.scale;

  /// 单枚工具占的方形边长，也是独立圆钮的直径。
  ///
  /// 顶栏要为左侧工具预留宽度，必须和这里真正渲染出的药丸完全一致，
  /// 所以把槽位几何收在一个地方，避免两处各自算 `iconSize + padding`。
  static double itemExtentOf(BuildContext context) =>
      iconSizeOf(context) + 2 * itemPaddingOf(context);

  /// [itemExtentOf] 之间的分桶间距；只有拆成多颗控件时才存在。
  static double groupGapOf(BuildContext context) =>
      8 * context.ledgerSpacing.scale;

  Widget _icon(BuildContext context, PageTool item, {Key? key, double? size}) {
    final count = badgeCounts[item] ?? 0;
    final color =
        foregroundColor ??
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onSurface;
    final icon = Icon(item.icon, size: size, color: color);
    if (count <= 0) {
      return _ToolIcon(key: key, size: size, color: color, child: icon);
    }
    return _ToolIcon(
      key: key,
      size: size,
      color: color,
      child: Badge(
        isLabelVisible: true,
        label: Text(count > 99 ? '99+' : '$count'),
        child: icon,
      ),
    );
  }

  Widget _triggerIcon(BuildContext context, double size) {
    final color =
        foregroundColor ??
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onSurface;
    return _ToolIcon(
      key: const ValueKey('page-tool-trigger'),
      size: size,
      color: color,
      child: Icon(Icons.more_horiz_rounded, size: size, color: color),
    );
  }

  Widget _scrollTopIcon(BuildContext context, double size) {
    final color =
        foregroundColor ??
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onSurface;
    return Tooltip(
      message: '返回顶部',
      child: _ToolIcon(
        key: const ValueKey('page-tool-scrollTop'),
        size: size,
        color: color,
        child: Icon(Icons.vertical_align_top_rounded, size: size, color: color),
      ),
    );
  }

  GlassButtonGroupItem _tapItem(
    BuildContext context,
    PageTool item, {
    required double iconSize,
    VoidCallback? popoverToggle,
  }) {
    final opensPopover = item == popoverItem;
    final action = opensPopover
        ? popoverToggle
        : onAction == null
        ? null
        : () => onAction!(item);
    return GlassButtonGroupItem(
      icon: _icon(
        context,
        item,
        key: ValueKey('page-tool-${item.name}'),
        size: iconSize,
      ),
      label: item.label,
      enabled: action != null,
      onTap: action,
    );
  }

  List<Widget> _menuItems(BuildContext context) => [
    for (final item in collapsed)
      GlassMenuItem(
        key: ValueKey('page-tool-item-${item.name}'),
        title: item.label,
        icon: Icon(item.icon, size: 20),
        onTap: () => onAction?.call(item),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    if (!singleGroup &&
        pinned.isEmpty &&
        collapsed.isEmpty &&
        !showScrollToTop) {
      return const SizedBox.shrink();
    }
    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? Theme.of(context).colorScheme.surfaceContainerLowest
        : Color(navStyle!.background!);
    final iconSize = PageToolbar.iconSizeOf(context);
    // 横向内距必须与纵向相等，否则单枚工具会变成椭圆而不是圆。
    final itemPadding = EdgeInsets.all(PageToolbar.itemPaddingOf(context));
    final itemExtent = PageToolbar.itemExtentOf(context);
    final groupGap = PageToolbar.groupGapOf(context);
    final scrollTopItem = GlassButtonGroupItem(
      icon: _scrollTopIcon(context, iconSize),
      label: '返回顶部',
      enabled: onScrollToTop != null,
      onTap: onScrollToTop,
    );
    List<(PageTool?, GlassButtonGroupItem)> itemSpecs(
      VoidCallback? popoverToggle,
    ) => [
      if (showScrollToTop) (null, scrollTopItem),
      for (final item in pinned)
        (
          item,
          _tapItem(
            context,
            item,
            iconSize: iconSize,
            popoverToggle: popoverToggle,
          ),
        ),
      if (collapsed.isNotEmpty)
        (
          null,
          GlassButtonGroupItem.menu(
            icon: _triggerIcon(context, iconSize),
            label: '更多工具',
            menuAlignment: GlassMenuAlignment.topRight,
            menuItems: _menuItems(context),
            menuWidth: 230,
          ),
        ),
    ];

    List<GlassButtonGroupItem> toolItems([VoidCallback? popoverToggle]) => [
      for (final spec in itemSpecs(popoverToggle).skip(showScrollToTop ? 1 : 0))
        spec.$2,
    ];

    Widget buildGroup(List<GlassButtonGroupItem> groupItems, int index) {
      return GlassButtonGroup.icons(
        key: ValueKey('$id-group-$index-${groupItems.length}'),
        items: groupItems,
        borderRadius: 1000,
        iconSize: iconSize,
        itemPadding: itemPadding,
        settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
        quality: ledgerGlassQualityOf(context),
      );
    }

    Widget wrapPopover(
      BuildContext context,
      Widget Function(VoidCallback toggle) triggerBuilder,
    ) {
      final contentBuilder = popoverContentBuilder;
      if (contentBuilder == null) return triggerBuilder(() {});
      final width = math.min(
        popoverWidth,
        MediaQuery.sizeOf(context).width - 24,
      );
      return GlassPopover(
        popoverWidth: width,
        popoverBorderRadius: 28,
        autoAdjustToScreen: true,
        quality: ledgerGlassQualityOf(context),
        settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
        glowIntensity: ledgerUsesLiquidGlass(context) ? 0.35 : 0,
        semanticLabel: popoverItem?.label ?? '更多',
        triggerBuilder: (context, toggle) => triggerBuilder(toggle),
        contentBuilder: contentBuilder,
      );
    }

    // 左侧工具始终共用一颗玻璃药丸：回顶键出现时只把同一颗药丸向右
    // 展开，按压时整颗药丸一起膨胀，不会出现两片独立玻璃互相压盖。
    if (singleGroup) {
      Widget buildSinglePill(VoidCallback? popoverToggle) =>
          _AnimatedSinglePill(
            key: ValueKey(id),
            id: id,
            showScrollTop: showScrollToTop,
            scrollTopIcon: _scrollTopIcon(context, iconSize),
            onScrollToTop: onScrollToTop,
            toolItems: toolItems(popoverToggle),
            iconSize: iconSize,
            itemPadding: itemPadding,
            itemExtent: itemExtent,
            settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
            quality: ledgerGlassQualityOf(context),
          );
      final opensPopover =
          popoverItem != null &&
          popoverContentBuilder != null &&
          pinned.contains(popoverItem);
      return opensPopover
          ? wrapPopover(context, (toggle) => buildSinglePill(toggle))
          : buildSinglePill(null);
    }

    final itemCount = itemSpecs(null).length;
    final groupSizes = switch (itemCount) {
      4 => const [1, 1, 2],
      3 => const [1, 2],
      _ => [itemCount],
    };
    final groups = <Widget>[];
    var itemOffset = 0;
    for (var groupIndex = 0; groupIndex < groupSizes.length; groupIndex++) {
      if (groupIndex > 0) groups.add(SizedBox(width: groupGap));
      final groupSize = groupSizes[groupIndex];
      final start = itemOffset;
      final end = start + groupSize;
      Widget buildAt(VoidCallback? popoverToggle) => buildGroup([
        for (final spec in itemSpecs(popoverToggle).sublist(start, end))
          spec.$2,
      ], groupIndex);
      final opensPopover =
          popoverItem != null &&
          popoverContentBuilder != null &&
          itemSpecs(null)
              .sublist(start, end)
              .any((spec) => spec.$1 == popoverItem);
      groups.add(
        opensPopover
            ? wrapPopover(context, (toggle) => buildAt(toggle))
            : buildAt(null),
      );
      itemOffset += groupSize;
    }

    return Row(
      key: ValueKey(id),
      mainAxisSize: MainAxisSize.min,
      children: groups,
    );
  }
}

/// 单颗玻璃药丸，回顶键在右侧按需展开。
///
/// 回顶键与常用工具始终属于同一颗 [GlassButtonGroup]，所以按压时膨胀的是
/// 一整片玻璃，而不是相邻的两片独立玻璃。展开/收起时只改变药丸的可见宽度，
/// 完成后不再裁切，按压膨胀可以画出槽位。
final class _AnimatedSinglePill extends StatefulWidget {
  const _AnimatedSinglePill({
    super.key,
    required this.id,
    required this.showScrollTop,
    required this.scrollTopIcon,
    required this.onScrollToTop,
    required this.toolItems,
    required this.iconSize,
    required this.itemPadding,
    required this.itemExtent,
    required this.settings,
    required this.quality,
  });

  final String id;
  final bool showScrollTop;
  final Widget scrollTopIcon;
  final VoidCallback? onScrollToTop;
  final List<GlassButtonGroupItem> toolItems;
  final double iconSize;
  final EdgeInsetsGeometry itemPadding;
  final double itemExtent;
  final LiquidGlassSettings settings;
  final GlassQuality quality;

  @override
  State<_AnimatedSinglePill> createState() => _AnimatedSinglePillState();
}

final class _AnimatedSinglePillState extends State<_AnimatedSinglePill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _iconOpacity;
  late final CurvedAnimation _iconScaleCurve;
  late final Animation<double> _iconScale;
  late bool _scrollTopMounted;

  @override
  void initState() {
    super.initState();
    _scrollTopMounted = widget.showScrollTop;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.showScrollTop ? 1 : 0,
    )..addStatusListener(_handleStatus);
    _iconOpacity = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _iconScaleCurve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutBack,
    );
    _iconScale = Tween<double>(begin: 0.82, end: 1).animate(_iconScaleCurve);
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _scrollTopMounted &&
        !widget.showScrollTop) {
      setState(() => _scrollTopMounted = false);
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedSinglePill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showScrollTop == oldWidget.showScrollTop) return;
    if (widget.showScrollTop) {
      setState(() => _scrollTopMounted = true);
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _iconOpacity.dispose();
    _iconScaleCurve.dispose();
    _controller.dispose();
    super.dispose();
  }

  GlassButtonGroupItem _scrollTopItem() {
    return GlassButtonGroupItem(
      icon: FadeTransition(
        opacity: _iconOpacity,
        child: ScaleTransition(scale: _iconScale, child: widget.scrollTopIcon),
      ),
      label: '返回顶部',
      enabled: widget.onScrollToTop != null,
      onTap: widget.onScrollToTop,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      ...widget.toolItems,
      if (_scrollTopMounted) _scrollTopItem(),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final collapsedWidth = widget.itemExtent * widget.toolItems.length;
    final expandedWidth = widget.itemExtent * (widget.toolItems.length + 1);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final progress = Curves.easeOutCubic.transform(_controller.value);
        final width = lerpDouble(collapsedWidth, expandedWidth, progress)!;
        final group = GlassButtonGroup.icons(
          key: ValueKey('${widget.id}-group-${items.length}'),
          items: items,
          borderRadius: 1000,
          iconSize: widget.iconSize,
          itemPadding: widget.itemPadding,
          settings: widget.settings,
          quality: widget.quality,
        );
        Widget content = OverflowBox(
          alignment: Alignment.centerLeft,
          maxWidth: double.infinity,
          child: group,
        );
        // 只在展开/收起过程中裁切；静止后放开裁切，让按压膨胀画出槽位。
        if (_controller.isAnimating) {
          content = ClipRect(child: content);
        }
        return SizedBox(
          width: width,
          height: widget.itemExtent,
          child: content,
        );
      },
    );
  }
}

/// 保持旧测试与辅助技术的稳定 key，同时作为玻璃托盘里的轻量图标槽。
final class _ToolIcon extends StatelessWidget {
  const _ToolIcon({
    super.key,
    required this.child,
    required this.color,
    required this.size,
  });

  final Widget child;
  final Color color;
  final double? size;

  @override
  Widget build(BuildContext context) {
    return IconTheme.merge(
      data: IconThemeData(color: color, size: size ?? 21),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: color),
        child: child,
      ),
    );
  }
}
