import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/usecases/bill_archive.dart';
import '../../domain/model/bill_archive.dart';

/// 历史压缩包：解析成功的账单带着当时的解压码留档。
/// 删除 / 清空只动归档记录，原始附件与已导入流水不受影响。
final class BillArchivePage extends StatefulWidget {
  const BillArchivePage({super.key, required this.archive});

  final BillArchive archive;

  @override
  State<BillArchivePage> createState() => _BillArchivePageState();
}

class _BillArchivePageState extends State<BillArchivePage> {
  late List<BillArchiveEntry> _entries = widget.archive.entries;

  Future<void> _delete(BillArchiveEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条归档？'),
        content: Text(
          '「${entry.fileName}」的历史记录会被移除，'
          '原始账单与已导入流水不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.archive.remove(entry.id);
    } catch (error) {
      if (mounted) _showMessage('删除失败：$error');
      return;
    }
    if (mounted) setState(() => _entries = widget.archive.entries);
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空历史压缩包？'),
        content: const Text('只清空归档记录，原始账单与已导入流水不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.archive.clear();
    } catch (error) {
      if (mounted) _showMessage('清空失败：$error');
      return;
    }
    if (mounted) setState(() => _entries = widget.archive.entries);
  }

  Future<void> _copyPassword(BillArchiveEntry entry) async {
    final password = entry.password;
    if (password == null) return;
    await Clipboard.setData(ClipboardData(text: password));
    if (mounted) _showMessage('解压码已复制');
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('历史压缩包'),
        actions: [
          IconButton(
            tooltip: '清空',
            onPressed: _entries.isEmpty ? null : _clear,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: _entries.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 40,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text('还没有历史压缩包', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      '解析成功的账单会带着解压码出现在这里。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final entry in _entries)
                        _ArchiveTile(
                          entry: entry,
                          onCopy: entry.password == null
                              ? null
                              : () => _copyPassword(entry),
                          onDelete: () => _delete(entry),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '归档只记录文件名与解压码；原始账单仍保存在本机。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
    );
  }
}

class _ArchiveTile extends StatelessWidget {
  const _ArchiveTile({
    required this.entry,
    required this.onCopy,
    required this.onDelete,
  });

  final BillArchiveEntry entry;
  final VoidCallback? onCopy;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = [
      '${entry.sourceLabel} · ${_formatTime(entry.parsedAt)}',
      entry.password == null
          ? (entry.fileName.toLowerCase().endsWith('.zip') ? '解压码未记录' : '无需解压码')
          : '解压码 ${entry.password}',
      '新增 ${entry.newTxns} 笔 · 合并 ${entry.merged} 笔',
    ].join('\n');

    return ListTile(
      leading: Icon(
        Icons.inventory_2_outlined,
        color: theme.colorScheme.primary,
      ),
      title: Text(entry.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(detail, style: theme.textTheme.bodySmall),
      isThreeLine: true,
      trailing: PopupMenuButton<String>(
        tooltip: '更多操作',
        onSelected: (value) {
          if (value == 'copy') onCopy?.call();
          if (value == 'delete') onDelete();
        },
        itemBuilder: (context) => [
          if (onCopy != null)
            const PopupMenuItem(value: 'copy', child: Text('复制解压码')),
          const PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      ),
    );
  }
}

String _formatTime(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}';
}
