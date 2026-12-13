import 'package:flutter/material.dart';

import '../../domain/model/page_tool.dart';
import '../theme/ledger_theme.dart';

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

/// 主层顶栏右侧的页面工具栏。
///
/// 顶栏没有图标和标题，只承载当前页签真正需要的工具；超过两个低频项
/// 收进溢出菜单，保持顶部轻量。
final class PageToolbar extends StatelessWidget {
  const PageToolbar({
    super.key,
    required this.pinned,
    this.collapsed = const [],
    this.badgeCounts = const {},
    this.onAction,
  });

  final List<PageTool> pinned;
  final List<PageTool> collapsed;
  final Map<PageTool, int> badgeCounts;
  final ValueChanged<PageTool>? onAction;

  Widget _icon(PageTool item) {
    final count = badgeCounts[item] ?? 0;
    final icon = Icon(item.icon, size: 21);
    if (count <= 0) return icon;
    return Badge(
      isLabelVisible: true,
      label: Text(count > 99 ? '99+' : '$count'),
      child: icon,
    );
  }

  PopupMenuEntry<PageTool> _menuItem(PageTool item) => PopupMenuItem<PageTool>(
    key: ValueKey('page-tool-item-${item.name}'),
    value: item,
    height: 44,
    child: Row(
      children: [
        Icon(item.icon, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(item.label)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in pinned)
          IconButton(
            key: ValueKey('page-tool-${item.name}'),
            tooltip: item.label,
            onPressed: onAction == null ? null : () => onAction!(item),
            icon: _icon(item),
          ),
        if (collapsed.isNotEmpty)
          PopupMenuButton<PageTool>(
            key: const ValueKey('page-tool-trigger'),
            tooltip: '更多工具',
            onSelected: onAction,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            elevation: 4,
            constraints: const BoxConstraints(
              minWidth: 0,
              maxHeight: kLedgerMenuMaxHeight,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: context.ledgerShapes.circular(kLedgerMenuRadius),
            ),
            itemBuilder: (_) => [for (final item in collapsed) _menuItem(item)],
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
      ],
    );
  }
}
