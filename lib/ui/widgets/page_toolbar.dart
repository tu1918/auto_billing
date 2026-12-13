import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/model/page_tool.dart';
import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';

extension _PageToolVisuals on PageTool {
  String get label => switch (this) {
    PageTool.toggleAmounts => '金额显隐',
    PageTool.txnSummary => '汇总',
    PageTool.txnDetail => '明细',
    PageTool.notifications => '对账待办',
    PageTool.recurring => '本月周期性收支',
    PageTool.editStrips => '编辑提示条',
    PageTool.import => '导入账单',
    PageTool.filters => '筛选',
    PageTool.clearFilters => '清除筛选',
    PageTool.batch => '批量操作',
    PageTool.themeEdit => '主题编辑',
    PageTool.previousPeriod => '上一期',
    PageTool.cyclePeriod => '切换周期',
    PageTool.nextPeriod => '下一期',
    PageTool.managePlanning => '管理未来收支',
    PageTool.manageBudget => '管理预算',
  };

  IconData get icon => switch (this) {
    PageTool.toggleAmounts => Icons.visibility_off_outlined,
    PageTool.txnSummary => Icons.bar_chart_outlined,
    PageTool.txnDetail => Icons.receipt_long_outlined,
    PageTool.notifications => Icons.notifications_outlined,
    PageTool.recurring => Icons.event_repeat_outlined,
    PageTool.editStrips => Icons.dashboard_customize_outlined,
    PageTool.import => Icons.file_download_outlined,
    PageTool.filters => Icons.tune,
    PageTool.clearFilters => Icons.filter_alt_off_outlined,
    PageTool.batch => Icons.checklist_rtl,
    PageTool.themeEdit => Icons.palette_outlined,
    PageTool.previousPeriod => Icons.chevron_left,
    PageTool.cyclePeriod => Icons.calendar_month_outlined,
    PageTool.nextPeriod => Icons.chevron_right,
    PageTool.managePlanning => Icons.event_repeat_outlined,
    PageTool.manageBudget => Icons.savings_outlined,
  };
}

/// 页面工具；按钮尺寸在页面滚动时保持不变。
///
/// 常用工具直接平铺，低频工具由最后一颗按钮展开。三个工具按 `1 + 2`
/// 分成两组，四个工具按 `1 + 1 + 2` 分成三组，让常用动作更容易扫读。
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
    final scale = context.ledgerSpacing.scale;
    final navColor = navStyle?.background == null
        ? Theme.of(context).colorScheme.surfaceContainerLowest
        : Color(navStyle!.background!);
    final iconSize = navStyle?.iconSize ?? 22 * scale;
    final items = [
      if (showScrollToTop)
        GlassButtonGroupItem(
          icon: _scrollTopIcon(context, iconSize),
          label: '返回顶部',
          enabled: onScrollToTop != null,
          onTap: onScrollToTop,
        ),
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

    final groupSizes = singleGroup
        ? [items.length]
        : switch (items.length) {
            4 => const [1, 1, 2],
            3 => const [1, 2],
            _ => [items.length],
          };
    final itemPadding = EdgeInsets.symmetric(
      horizontal: 12 * scale,
      vertical: 13 * scale,
    );
    final groups = <Widget>[];
    var itemOffset = 0;
    for (var groupIndex = 0; groupIndex < groupSizes.length; groupIndex++) {
      if (groupIndex > 0) groups.add(SizedBox(width: 8 * scale));
      final groupSize = groupSizes[groupIndex];
      groups.add(
        GlassButtonGroup.icons(
          key: ValueKey('$id-group-$groupIndex-$groupSize'),
          items: items.sublist(itemOffset, itemOffset + groupSize),
          borderRadius: 1000,
          iconSize: iconSize,
          itemPadding: itemPadding,
          settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
          quality: ledgerGlassQualityOf(context),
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
