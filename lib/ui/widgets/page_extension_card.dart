import 'package:flutter/material.dart';

import '../../application/usecases/page_extensions.dart';
import '../../domain/parser/page_extension.dart';
import '../../ports/device_bridge.dart';

/// 设置里的页面适配入口：默认收起到标题与份数，展开后列出已启用规则，
/// 并允许导入一份 JSON。新规则只对之后采集的页面生效，不改写历史流水。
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
  bool _busy = false;
  bool _expanded = false;

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final text = await widget.device.pickJsonFile();
      if (text == null) return;
      var result = await widget.service.import(text);
      if (!mounted) return;
      if (result.needsConfirmation) {
        final confirmed = await _confirmDuplicate(result);
        if (!mounted || confirmed != true) return;
        result = await widget.service.import(text, confirmDuplicate: true);
        if (!mounted) return;
      }
      if (result.error != null) {
        _message('导入失败：${result.error}');
      } else {
        _message(result.warning ?? '已导入 ${result.id}，仅对之后采集的页面生效');
        widget.onChanged?.call();
      }
    } catch (error) {
      if (mounted) _message('导入失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirmDuplicate(PageExtensionImport result) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('适配规则重复'),
        content: Text(
          '已有规则处理同一页面：\n${result.duplicates.join('\n')}\n\n'
          '仍要导入 ${result.id ?? '这份文件'} 吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('仍然导入'),
          ),
        ],
      ),
    );
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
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
                    '${service.extensions.length} 份',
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
                  for (final extension in service.extensions)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        '${extension.name}  ·  ${extension.id}',
                        style: theme.textTheme.bodySmall,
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
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _busy ? null : _import,
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.file_open_outlined),
                      label: const Text('导入适配文件'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
