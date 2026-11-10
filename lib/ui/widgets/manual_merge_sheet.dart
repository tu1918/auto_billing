import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import 'source_badge.dart';

/// 选择要与当前流水合并的另一笔。返回 null 表示取消。
Future<Txn?> showTxnPickerSheet(
  BuildContext context, {
  required List<Txn> candidates,
  required Map<String, String> accountNames,
}) {
  final sorted = [...candidates]
    ..sort((a, b) {
      final byTime = b.occurredAt.compareTo(a.occurredAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  if (sorted.isEmpty) return Future.value(null);

  return showModalBottomSheet<Txn>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _TxnPickerSheet(
      candidates: sorted,
      accountNames: accountNames,
    ),
  );
}

class _TxnPickerSheet extends StatefulWidget {
  const _TxnPickerSheet({
    required this.candidates,
    required this.accountNames,
  });

  final List<Txn> candidates;
  final Map<String, String> accountNames;

  @override
  State<_TxnPickerSheet> createState() => _TxnPickerSheetState();
}

class _TxnPickerSheetState extends State<_TxnPickerSheet> {
  final _query = TextEditingController();
  String _keyword = '';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<Txn> get _filtered {
    final keyword = _keyword.trim().toLowerCase();
    if (keyword.isEmpty) return widget.candidates;
    return [
      for (final txn in widget.candidates)
        if (_searchText(txn, widget.accountNames).contains(keyword)) txn,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = _filtered;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('选择要合并的另一笔', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              '合并后只保留你指定的一笔，另一条的来源会并入；金额、账户与时间以保留的那笔为准。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _query,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索对方、说明、金额或账户',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _keyword = value),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          '没有匹配的流水',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final txn = filtered[index];
                        return _TxnChoiceRow(
                          txn: txn,
                          accountName: widget.accountNames[txn.accountId],
                          onTap: () => Navigator.of(context).pop(txn),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 二次确认：明确选择保留哪一笔后才写合并决定。返回保留的流水 id。
Future<String?> showManualMergeConfirm(
  BuildContext context, {
  required Txn first,
  required Txn second,
  required Map<String, String> accountNames,
}) {
  final sorted = [first, second]..sort((a, b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  return showDialog<String>(
    context: context,
    builder: (context) => _ManualMergeConfirmDialog(
      candidates: sorted,
      accountNames: accountNames,
    ),
  );
}

class _ManualMergeConfirmDialog extends StatefulWidget {
  const _ManualMergeConfirmDialog({
    required this.candidates,
    required this.accountNames,
  });

  final List<Txn> candidates;
  final Map<String, String> accountNames;

  @override
  State<_ManualMergeConfirmDialog> createState() =>
      _ManualMergeConfirmDialogState();
}

class _ManualMergeConfirmDialogState extends State<_ManualMergeConfirmDialog> {
  late String _keepId = widget.candidates.first.id;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('确认合并为同一笔'),
      content: SizedBox(
        width: 420,
        child: RadioGroup<String>(
          groupValue: _keepId,
          onChanged: (value) {
            if (value != null) setState(() => _keepId = value);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '合并后只保留下面选中的一笔，另一条不再单独显示。'
                '金额、账户与时间以保留的那笔为准。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              for (final txn in widget.candidates)
                RadioListTile<String>(
                  key: ValueKey('merge-keep-${txn.id}'),
                  value: txn.id,
                  contentPadding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  title: Text(
                    _titleOf(txn),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    _detailOf(txn, widget.accountNames[txn.accountId]),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_keepId),
          child: const Text('确认合并'),
        ),
      ],
    );
  }
}

class _TxnChoiceRow extends StatelessWidget {
  const _TxnChoiceRow({
    required this.txn,
    required this.accountName,
    required this.onTap,
  });

  final Txn txn;
  final String? accountName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sign = txn.direction == Direction.inflow ? '+¥' : '-¥';
    return ListTile(
      key: ValueKey('merge-pick-${txn.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text(
        _titleOf(txn),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        _detailOf(txn, accountName),
        style: theme.textTheme.bodySmall,
      ),
      trailing: Text(
        '$sign ${Money(txn.amountCents)}',
        style: theme.textTheme.titleSmall,
      ),
      onTap: onTap,
    );
  }
}

String _titleOf(Txn txn) {
  if (txn.counterparty.trim().isNotEmpty) return txn.counterparty.trim();
  if (txn.description.trim().isNotEmpty) return txn.description.trim();
  return '无对方信息';
}

String _detailOf(Txn txn, String? accountName) {
  final sources = sourcesLabel(txn.sources);
  return [
    _timeLabel(txn.occurredAt),
    ?accountName,
    if (sources.isNotEmpty) sources,
  ].join(' · ');
}

String _searchText(Txn txn, Map<String, String> accountNames) => [
  _titleOf(txn),
  txn.description,
  txn.counterparty,
  Money(txn.amountCents).toString(),
  accountNames[txn.accountId] ?? '',
  _timeLabel(txn.occurredAt),
].join(' ').toLowerCase();

String _timeLabel(DateTime at) {
  final month = at.month.toString().padLeft(2, '0');
  final day = at.day.toString().padLeft(2, '0');
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '${at.year}-$month-$day $hour:$minute';
}
