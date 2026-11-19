import 'package:flutter/material.dart';

import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../ports/device_bridge.dart';
import '../pages/page_extension_manage_page.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_card.dart';
import './ledger_list_tile.dart';

/// 设置里的无障碍识别入口：只显示标题与一句说明，点进去按应用与页面启停。
final class PageExtensionCard extends StatefulWidget {
  const PageExtensionCard({
    super.key,
    required this.service,
    required this.device,
    this.prefs,
    this.onChanged,
  });

  final PageExtensionService service;
  final DeviceBridge device;
  final UiPrefsUseCase? prefs;
  final VoidCallback? onChanged;

  @override
  State<PageExtensionCard> createState() => _PageExtensionCardState();
}

class _PageExtensionCardState extends State<PageExtensionCard> {
  Future<void> _open() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PageExtensionManagePage(
          service: widget.service,
          device: widget.device,
          prefs: widget.prefs,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      child: LedgerListTile(
        key: const ValueKey('page-recognition-entry'),
        leading: Icon(
          Icons.extension_outlined,
          color: theme.colorScheme.primary,
        ),
        title: Text('无障碍识别管理', style: theme.settingsCardTitle),
        subtitle: Text(
          widget.service.needsRestart ? '已保存，重启应用后生效' : '按应用管理页面文字与截图识别',
          style: theme.settingsCaption,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _open,
      ),
    );
  }
}
