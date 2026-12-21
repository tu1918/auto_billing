// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/tray_page.dart';

/// 管理页右上角的「更多操作」：把这一页加入 / 移出常驻托盘。
///
/// 首页与规划固定常驻，不显示这颗按钮；可加入托盘的只有「我的」里的
/// 几个管理页，它们共用同一套菜单与文案。
final class TrayPinMenuButton extends StatelessWidget {
  const TrayPinMenuButton({
    super.key,
    required this.page,
    required this.prefs,
    this.onChanged,
  });

  final TrayPage page;
  final UiPrefsUseCase? prefs;
  final VoidCallback? onChanged;

  Future<void> _toggle() async {
    final prefs = this.prefs;
    if (prefs == null) return;
    await prefs.toggleTrayPage(page);
    onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pinned = prefs?.trayPages.contains(page) ?? false;
    return PopupMenuButton<String>(
      key: ValueKey('page-more-actions-${page.name}'),
      tooltip: '更多操作',
      onSelected: (_) => _toggle(),
      itemBuilder: (context) => [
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
