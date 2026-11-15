import 'package:flutter/material.dart';

import '../../application/usecases/page_extensions.dart';
import '../../ports/device_bridge.dart';
import '../pages/page_extension_manage_page.dart';

/// 设置里的页面适配入口：默认收起到标题与份数，展开后列出规则名称，
/// 右下角进入管理页。列表只显示规则名，不把内部 id 或文件名当作标题。
final class PageExtensionCard extends StatefulWidget {
  const PageExtensionCard({
    super.key,
    required this.service,
    required this.device,
    this.onChanged,
  });

  final PageExtensionService service;
  final DeviceBridge device;
  final VoidCallback? onChanged;

  @override
  State<PageExtensionCard> createState() => _PageExtensionCardState();
}

class _PageExtensionCardState extends State<PageExtensionCard> {
  bool _expanded = false;

  Future<void> _manage() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PageExtensionManagePage(
          service: widget.service,
          device: widget.device,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (changed == true) widget.onChanged?.call();
  }

  Future<void> _restart() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重启应用？'),
        content: const Text('重启后会重新加载页面适配文件，当前页面会关闭。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('重启'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.device.restartApp();
    } catch (error) {
      if (mounted) _message('重启失败：$error');
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = widget.service;
    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(
                    Icons.extension_outlined,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('页面适配', style: theme.textTheme.titleSmall),
                  ),
                  Text(
                    '${service.entries.length} 份',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in service.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.label,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          if (entry.error != null)
                            Icon(
                              Icons.error_outline,
                              size: 16,
                              color: theme.colorScheme.error,
                            )
                          else if (!entry.enabled)
                            Text(
                              '已停用',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            )
                          else if (!entry.active)
                            Text(
                              '未生效',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (service.errors.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final error in service.errors)
                      Text(
                        error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (service.needsRestart)
                        FilledButton.icon(
                          onPressed: _restart,
                          icon: const Icon(Icons.restart_alt, size: 18),
                          label: const Text('重启应用'),
                        ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _manage,
                        icon: const Icon(Icons.tune, size: 18),
                        label: const Text('管理'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
