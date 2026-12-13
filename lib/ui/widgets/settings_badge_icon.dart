import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';

/// 设置行左侧统一彩色徽标：29pt 圆角方块 + 18pt 白色图标。
/// 颜色只表达设置项的业务语义，避免同一个页面混用多种图标容器。
final class SettingsBadgeIcon extends StatelessWidget {
  const SettingsBadgeIcon(this.icon, this.color, {super.key});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 29,
      height: 29,
      decoration: BoxDecoration(
        color: color,
        borderRadius: context.ledgerShapes.circular(7),
      ),
      child: Icon(
        icon,
        size: 18,
        color: Theme.of(context).colorScheme.onPrimary,
      ),
    );
  }
}
