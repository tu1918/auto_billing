import 'package:flutter/material.dart';

import '../../domain/model/home_toolbar.dart';
import 'ledger_dropdown.dart';

/// 首页右上角工具栏：常驻动作直接显示图标，收起菜单也只显示图标。
final class HomeToolbar extends StatelessWidget {
  static const int maxPinned = 4;
  static const int maxCollapsed = 6;

  const HomeToolbar({
    super.key,
    required this.settings,
    required this.onAction,
    this.unreadCount = 0,
  });

  final HomeToolbarSettings settings;
  final ValueChanged<HomeToolbarItem> onAction;
  final int unreadCount;

  static const Map<HomeToolbarItem, String> _labels = {
    HomeToolbarItem.notifications: '通知',
    HomeToolbarItem.themeEdit: '主题编辑',
    HomeToolbarItem.recurring: '本月周期性收支',
    HomeToolbarItem.batch: '批量操作',
  };

  static String labelOf(HomeToolbarItem item) => _labels[item]!;

  static IconData iconOf(HomeToolbarItem item) => _icons[item]!;

  static const Map<HomeToolbarItem, IconData> _icons = {
    HomeToolbarItem.notifications: Icons.notifications_outlined,
    HomeToolbarItem.themeEdit: Icons.palette_outlined,
    HomeToolbarItem.recurring: Icons.event_repeat_outlined,
    HomeToolbarItem.batch: Icons.checklist_rtl,
  };

  Widget _icon(HomeToolbarItem item) {
    final showBadge = item == HomeToolbarItem.notifications && unreadCount > 0;
    final icon = Icon(_icons[item]!);
    return showBadge
        ? Badge(
            isLabelVisible: unreadCount > 0,
            label: Text(unreadCount > 99 ? '99+' : '$unreadCount'),
            child: icon,
          )
        : icon;
  }

  PopupMenuEntry<HomeToolbarItem> _menuItem(HomeToolbarItem item) =>
      PopupMenuItem<HomeToolbarItem>(
        key: ValueKey('home-toolbar-item-${item.name}'),
        value: item,
        height: 44,
        child: Tooltip(
          message: _labels[item]!,
          child: Icon(_icons[item]!, size: 20),
        ),
      );

  Widget _buildFlat(BuildContext context) {
    // 常驻项最多直接显示 4 个；收起项最多进溢出菜单 6 个。
    final direct = settings.pinned.take(maxPinned);
    final overflow = settings.collapsed.take(maxCollapsed);
    final showOverflowBadge =
        overflow.contains(HomeToolbarItem.notifications) && unreadCount > 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in direct)
          IconButton(
            key: ValueKey('home-toolbar-flat-${item.name}'),
            tooltip: _labels[item]!,
            onPressed: () => onAction(item),
            icon: _icon(item),
          ),
        if (overflow.isNotEmpty)
          LedgerPopupMenu<HomeToolbarItem>(
            key: const ValueKey('home-toolbar-trigger'),
            tooltip: '更多工具',
            onSelected: (item) => onAction(item),
            icon: Badge(
              isLabelVisible: showOverflowBadge,
              label: Text(unreadCount > 99 ? '99+' : '$unreadCount'),
              child: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
            constraints: const BoxConstraints(
              minWidth: 0,
              maxHeight: kLedgerMenuMaxHeight,
            ),
            itemBuilder: (_) => [for (final item in overflow) _menuItem(item)],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => _buildFlat(context);
}
