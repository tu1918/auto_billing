import 'dart:async';

import 'package:flutter/foundation.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/tray_page.dart';
import 'page_toolbar.dart';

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

/// 把页面右上角「更多操作」的内容转成液态玻璃操作层的菜单项（规范 §3.4）。
///
/// 菜单只放当前页面自己的动作；管理页的「加入 / 移出托盘」固定排在最后，
/// 用勾选状态表达当前是否已在托盘里，标签仍然写清点下去会发生什么。
/// 触发按钮由 [PageToolbar] 在收起项或菜单项非空时自动生成，这里不再
/// 另起 Material 菜单，保证展开 / 收起与首页是同一套玻璃动效。
List<PageToolMenuItem> pageMoreMenuItems({
  required TrayPage page,
  UiPrefsUseCase? prefs,
  VoidCallback? onChanged,
  List<PageMoreAction> actions = const [],
}) {
  final pinned = prefs?.trayPages.contains(page) ?? false;
  return [
    for (final action in actions)
      PageToolMenuItem(
        key: action.key,
        label: action.label,
        onTap: action.onSelected,
      ),
    if (prefs != null)
      PageToolMenuItem(
        key: ValueKey('page-tray-toggle-${page.name}'),
        label: pinned ? '移出托盘' : '加入托盘',
        checked: pinned,
        onTap: () => unawaited(_toggleTray(page, prefs, onChanged)),
      ),
  ];
}

Future<void> _toggleTray(
  TrayPage page,
  UiPrefsUseCase prefs,
  VoidCallback? onChanged,
) async {
  await prefs.toggleTrayPage(page);
  onChanged?.call();
}
