// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/tray_page.dart';

/// 「更多操作」里的一项本页动作。
final class PageMoreAction {
  const PageMoreAction({
    required this.key,
    required this.label,
    required this.onSelected,
  });

  final Key key;
  final String label;
  final VoidCallback onSelected;
}

/// 页面右上角的「更多操作」：只放当前页面自己的动作。
///
/// 管理页的「加入 / 移出托盘」也是对这一页的操作，固定排在最后；
/// 页面入口与全局设置不放进这个菜单。
final class PageMoreMenuButton extends StatelessWidget {
  const PageMoreMenuButton({
    super.key,
    required this.page,
    required this.prefs,
    this.onChanged,
    this.actions = const [],
  });

  final TrayPage page;
  final UiPrefsUseCase? prefs;
  final VoidCallback? onChanged;
  final List<PageMoreAction> actions;

  Future<void> _togglePin() async {
    final prefs = this.prefs;
    if (prefs == null) return;
    await prefs.toggleTrayPage(page);
    onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pinned = prefs?.trayPages.contains(page) ?? false;
    final actions = this.actions;
    return PopupMenuButton<String>(
      key: ValueKey('page-more-actions-${page.name}'),
      tooltip: '更多操作',
      onSelected: (value) {
        if (value == 'tray') {
          _togglePin();
          return;
        }
        final index = int.tryParse(value.replaceFirst('action:', ''));
        if (index == null || index < 0 || index >= actions.length) return;
        actions[index].onSelected();
      },
      itemBuilder: (context) => [
        for (var index = 0; index < actions.length; index++)
          PopupMenuItem<String>(
            key: actions[index].key,
            value: 'action:$index',
            child: Text(actions[index].label),
          ),
        if (actions.isNotEmpty) const PopupMenuDivider(),
        CheckedPopupMenuItem<String>(
          key: ValueKey('page-tray-toggle-${page.name}'),
          value: 'tray',
          checked: pinned,
          child: Text(pinned ? '移出托盘' : '加入托盘'),
        ),
      ],
    );
  }
}
