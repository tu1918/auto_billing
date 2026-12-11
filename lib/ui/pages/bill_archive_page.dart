import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/usecases/bill_archive.dart';
import '../../core/money.dart';
import '../../domain/model/bill_archive.dart';
import '../../domain/model/draft.dart';
import '../ledger_reveal.dart';
import '../widgets/source_badge.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_dropdown.dart';
import '../theme/page_themes.dart';

/// 导入历史：解析成功的账单带着当时的解压码与流水明细留档。
/// 删除 / 清空只动归档记录，原始附件与已导入流水不受影响。
final class BillArchivePage extends StatefulWidget {
  const BillArchivePage({super.key, required this.archive});

  final BillArchive archive;

  @override
  State<BillArchivePage> createState() => _BillArchivePageState();
}

class _BillArchivePageState extends State<BillArchivePage> {
  late List<BillArchiveEntry> _entries = widget.archive.entries;
  String? _expandedId;

  Future<void> _delete(BillArchiveEntry entry) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条导入记录？'),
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
    if (mounted) {
      setState(() {
        _entries = widget.archive.entries;
        if (_expandedId == entry.id) _expandedId = null;
      });
    }
  }

  Future<void> _clear() async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空导入历史？'),
        content: const Text('只清空导入历史，原始账单与已导入流水不受影响。'),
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
    if (mounted) {
      setState(() {
        _entries = widget.archive.entries;
        _expandedId = null;
      });
    }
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

  /// 把本批流水带回首页：关闭导入链路，让流水页定位到那一天并高亮。
  void _reveal(Set<String> txnIds) {
    if (txnIds.isEmpty) return;
    Navigator.of(context).pop(LedgerReveal(txnIds: txnIds));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('导入历史'),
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
                    Text('还没有导入历史', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      '解析成功的账单会带着解压码与流水明细出现在这里。',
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
                LedgerGlassCard(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final entry in _entries)
                        _ArchiveTile(
                          entry: entry,
                          expanded: _expandedId == entry.id,
                          onToggle: () => setState(() {
                            _expandedId = _expandedId == entry.id
                                ? null
                                : entry.id;
                          }),
                          onCopy: entry.password == null
                              ? null
                              : () => _copyPassword(entry),
                          onDelete: () => _delete(entry),
                          onReveal: _reveal,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '导入历史只记录文件名、解压码与流水明细；原始账单仍保存在本机。',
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
    required this.expanded,
    required this.onToggle,
    required this.onCopy,
    required this.onDelete,
    required this.onReveal,
  });

  final BillArchiveEntry entry;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback? onCopy;
  final VoidCallback onDelete;
  final void Function(Set<String> txnIds) onReveal;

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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LedgerListTile(
          onTap: onToggle,
          leading: Icon(
            Icons.inventory_2_outlined,
            color: theme.colorScheme.primary,
          ),
          title: Text(
            entry.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(detail, style: theme.textTheme.bodySmall),
          isThreeLine: true,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 20,
                color: theme.colorScheme.outline,
              ),
              LedgerPopupMenu<String>(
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
            ],
          ),
        ),
        if (expanded) _ArchiveDetail(entry: entry, onReveal: onReveal),
      ],
    );
  }
}

class _ArchiveDetail extends StatelessWidget {
  const _ArchiveDetail({required this.entry, required this.onReveal});

  final BillArchiveEntry entry;
  final void Function(Set<String> txnIds) onReveal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasAnything = entry.newTxns > 0 || entry.merged > 0;
    final newIds = {for (final txn in entry.newItems) ?txn.txnId};
    return Padding(
      padding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!hasAnything)
            Text('这次没有新增或合并流水。', style: theme.textTheme.bodySmall)
          else ...[
            if (newIds.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: TextButton.icon(
                  onPressed: () => onReveal(newIds),
                  icon: const Icon(Icons.pin_drop_outlined, size: 18),
                  label: Text('去流水页对账 ${newIds.length} 笔'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            _SectionLabel('新增 ${entry.newTxns} 笔'),
            if (entry.newItems.isEmpty)
              Text('这条旧记录只保留了笔数，没有明细。', style: theme.textTheme.bodySmall)
            else
              for (final txn in entry.newItems)
                _ArchiveTxnRow(
                  txn: txn,
                  onLocate: txn.txnId == null
                      ? null
                      : () => onReveal({txn.txnId!}),
                ),
            if (entry.merged > 0) ...[
              const SizedBox(height: 8),
              _MergedSection(entry: entry, onReveal: onReveal),
            ],
          ],
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 合并的流水默认收起：多数时候用户只关心这次新增了什么。
class _MergedSection extends StatefulWidget {
  const _MergedSection({required this.entry, required this.onReveal});

  final BillArchiveEntry entry;
  final void Function(Set<String> txnIds) onReveal;

  @override
  State<_MergedSection> createState() => _MergedSectionState();
}

class _MergedSectionState extends State<_MergedSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Text(
                  '合并 ${entry.merged} 笔',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: theme.colorScheme.outline,
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          if (entry.mergedItems.isEmpty)
            Text('这条旧记录只保留了笔数，没有明细。', style: theme.textTheme.bodySmall)
          else
            for (final txn in entry.mergedItems)
              _ArchiveTxnRow(
                txn: txn,
                merged: true,
                onLocate: txn.txnId == null
                    ? null
                    : () => widget.onReveal({txn.txnId!}),
              ),
      ],
    );
  }
}

class _ArchiveTxnRow extends StatelessWidget {
  const _ArchiveTxnRow({required this.txn, this.merged = false, this.onLocate});

  final BillArchiveTxn txn;

  /// 这一行是这次没有新建、账本里已有的一笔。
  final bool merged;

  /// 账本里还能找到这条流水时，带到流水页定位。
  final VoidCallback? onLocate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = txn.title;
    final description = txn.description.trim();
    final detail = [
      _formatTime(txn.occurredAt),
      if (description.isNotEmpty && description != title) description,
    ].join(' · ');
    final inflow = txn.direction == Direction.inflow;
    final kept = merged && txn.txnId != null ? _keptLabel(txn) : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: context.ledgerType(11.5),
                  ),
                ),
                if (kept != null)
                  Text(
                    '已存在：$kept',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: context.ledgerType(11.5),
                      color: colors.primary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${inflow ? '+¥' : '-¥'} ${Money(txn.amountCents)}',
            style: theme.textTheme.titleSmall?.copyWith(
              color: inflow ? colors.primary : null,
            ),
          ),
          if (onLocate != null)
            IconButton(
              onPressed: onLocate,
              tooltip: '在流水页定位',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              icon: const Icon(Icons.my_location, size: 17),
            ),
        ],
      ),
    );
  }
}

/// 合并行说明保留的是哪一笔、它来自哪里。
String _keptLabel(BillArchiveTxn txn) {
  final title = txn.keptTitle.trim();
  final sources = fullSourcesLabel(txn.keptSources);
  if (title.isEmpty && sources.isEmpty) return '账本里已有的那条';
  if (title.isEmpty) return sources;
  return sources.isEmpty ? title : '$title（$sources）';
}

String _formatTime(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}';
}
