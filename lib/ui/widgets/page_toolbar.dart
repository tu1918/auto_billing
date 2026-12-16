import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/model/page_tool.dart';
import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';

extension _PageToolVisuals on PageTool {
  String get label => switch (this) {
    PageTool.openSettings => '设置',
    PageTool.toggleAmounts => '金额显隐',
    PageTool.txnSummary => '汇总',
    PageTool.txnDetail => '明细',
    PageTool.notifications => '对账待办',
    PageTool.recurring => '本月周期性收支',
    PageTool.editStrips => '编辑提示条',
    PageTool.import => '导入账单',
    PageTool.batch => '批量操作',
    PageTool.themeEdit => '主题编辑',
    PageTool.previousPeriod => '上一期',
    PageTool.cyclePeriod => '切换周期',
    PageTool.nextPeriod => '下一期',
  };

  IconData get icon => switch (this) {
    PageTool.openSettings => Icons.settings_outlined,
    PageTool.toggleAmounts => Icons.visibility_off_outlined,
    PageTool.txnSummary => Icons.bar_chart_outlined,
    PageTool.txnDetail => Icons.receipt_long_outlined,
    PageTool.notifications => Icons.notifications_outlined,
    PageTool.recurring => Icons.event_repeat_outlined,
    PageTool.editStrips => Icons.dashboard_customize_outlined,
    PageTool.import => Icons.file_download_outlined,
    PageTool.batch => Icons.checklist_rtl,
    PageTool.themeEdit => Icons.palette_outlined,
    PageTool.previousPeriod => Icons.chevron_left,
    PageTool.cyclePeriod => Icons.calendar_month_outlined,
    PageTool.nextPeriod => Icons.chevron_right,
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
  }) {
    return GlassButtonGroupItem(
      icon: _icon(
        context,
        item,
        key: ValueKey('page-tool-${item.name}'),
        size: iconSize,
      ),
      label: item.label,
      enabled: onAction != null,
      onTap: onAction == null ? null : () => onAction!(item),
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
    if (pinned.isEmpty && collapsed.isEmpty && !showScrollToTop) {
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
    final toolItems = [
      for (final item in pinned) _tapItem(context, item, iconSize: iconSize),
      if (collapsed.isNotEmpty)
        GlassButtonGroupItem.menu(
          icon: _triggerIcon(context, iconSize),
          label: '更多工具',
          menuAlignment: GlassMenuAlignment.topRight,
          menuItems: _menuItems(context),
          menuWidth: 230,
        ),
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

    // 左侧单组把回顶键单独拆成一枚圆钮。这样插入时尺寸、透明度和
    // 缩放能同时过渡，已有工具不会瞬移；普通工具组仍保持原来的
    // 1 + 2 / 1 + 1 + 2 分组。
    if (singleGroup) {
      final gapWidth = showScrollToTop && toolItems.isNotEmpty ? groupGap : 0.0;
      return Row(
        key: ValueKey(id),
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRect(
            child: AnimatedSize(
              key: ValueKey('$id-scrollTop-size'),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: showScrollToTop ? itemExtent : 0,
                height: itemExtent,
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: itemExtent,
                  maxWidth: itemExtent,
                  minHeight: itemExtent,
                  maxHeight: itemExtent,
                  child: IgnorePointer(
                    ignoring: !showScrollToTop,
                    child: AnimatedOpacity(
                      key: ValueKey('$id-scrollTop-opacity'),
                      opacity: showScrollToTop ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: AnimatedScale(
                        scale: showScrollToTop ? 1 : 0.82,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutBack,
                        child: buildGroup([scrollTopItem], 0),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: gapWidth,
          ),
          if (toolItems.isNotEmpty) buildGroup(toolItems, 1),
        ],
      );
    }

    final items = [if (showScrollToTop) scrollTopItem, ...toolItems];
    final groupSizes = switch (items.length) {
      4 => const [1, 1, 2],
      3 => const [1, 2],
      _ => [items.length],
    };
    final groups = <Widget>[];
    var itemOffset = 0;
    for (var groupIndex = 0; groupIndex < groupSizes.length; groupIndex++) {
      if (groupIndex > 0) groups.add(SizedBox(width: groupGap));
      final groupSize = groupSizes[groupIndex];
      groups.add(
        buildGroup(
          items.sublist(itemOffset, itemOffset + groupSize),
          groupIndex,
        ),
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
