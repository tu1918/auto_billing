import 'package:flutter/material.dart';

import '../../application/usecases/theme_extensions.dart';
import '../../ports/device_bridge.dart';
import '../../ports/theme_extensions.dart';
import '../pages/theme_pack_page.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_card.dart';
import './ledger_list_tile.dart';

/// 设置里的主题包入口：显示当前主题名，点进去管理、预览与导入。
final class ThemePackCard extends StatelessWidget {
  const ThemePackCard({
    super.key,
    required this.service,
    required this.device,
    required this.onSelected,
    this.currentId,
    this.dataDirectory,
    this.resolveFont,
    this.onChanged,
  });

  final ThemeExtensionService service;
  final DeviceBridge device;
  final Future<bool> Function(String? id) onSelected;
  final String? currentId;
  final String? dataDirectory;
  final ThemeFontResolver? resolveFont;
  final VoidCallback? onChanged;

  String get _currentName => service.entryOf(currentId)?.label ?? '默认外观';

  Future<void> _open(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ThemePackPage(
          service: service,
          device: device,
          currentId: currentId,
          onSelected: onSelected,
          dataDirectory: dataDirectory,
          resolveFont: resolveFont,
        ),
      ),
    );
    onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: LedgerListTile(
        key: const ValueKey('theme-pack-entry'),
        leading: Icon(Icons.palette_outlined, color: theme.colorScheme.primary),
        title: Text('主题包', style: theme.settingsCardTitle),
        subtitle: Text(_currentName, style: theme.settingsCaption),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('管理', style: theme.settingsCaption),
            const Icon(Icons.chevron_right),
          ],
        ),
        onTap: () => _open(context),
      ),
    );
  }
}
