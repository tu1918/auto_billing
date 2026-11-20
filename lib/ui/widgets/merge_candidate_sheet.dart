import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import 'source_badge.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import './ledger_list_tile.dart';

/// 用户对「疑似同一笔」的处理结果。合并时带上明确选择保留的流水 id。
final class MergeCandidateChoice {
  const MergeCandidateChoice({
    required this.merge,
    this.keepTxnId,
    this.txnIds = const [],
  });

  final bool merge;
  final String? keepTxnId;

  /// 本次只合并这些流水；未勾选的候选留到下一轮确认。
  final List<String> txnIds;
}

/// 「疑似同一笔」候选列表。返回 null 表示用户直接关掉弹层。
Future<MergeCandidateChoice?> showMergeCandidateSheet(
  BuildContext context, {
  required List<Txn> candidates,
  required Map<String, String> accountNames,
}) {
  final sorted = [...candidates]
    ..sort((a, b) {
      final byTime = a.occurredAt.compareTo(b.occurredAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  if (sorted.length < 2) return Future.value(null);

  final first = sorted.first;
  final mergeable = sorted.every(
    (txn) =>
        txn.accountId == first.accountId &&
        txn.amountCents == first.amountCents &&
        txn.direction == first.direction &&
        _timeCompatible(first, txn),
  );

  return showLedgerModalBottomSheet<MergeCandidateChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _MergeCandidateSheet(
      candidates: sorted,
      accountNames: accountNames,
      mergeable: mergeable,
    ),
  );
}

class _MergeCandidateSheet extends StatefulWidget {
  const _MergeCandidateSheet({
    required this.candidates,
    required this.accountNames,
    required this.mergeable,
  });

  final List<Txn> candidates;
  final Map<String, String> accountNames;
  final bool mergeable;

  @override
  State<_MergeCandidateSheet> createState() => _MergeCandidateSheetState();
}

class _MergeCandidateSheetState extends State<_MergeCandidateSheet> {
  late String _keepId = widget.candidates.first.id;
  late final Set<String> _selectedIds = {
    for (final txn in widget.candidates) txn.id,
  };

  void _toggleSelected(String id, bool selected) {
    setState(() {
      if (selected) {
        _selectedIds.add(id);
        if (!_selectedIds.contains(_keepId)) _keepId = id;
      } else {
        _selectedIds.remove(id);
        if (_keepId == id && _selectedIds.isNotEmpty) {
          _keepId = _selectedIds.first;
        }
      }
    });
  }

  void _selectKeep(String id) {
    setState(() {
      _keepId = id;
      _selectedIds.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedCount = _selectedIds.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('疑似同一笔', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              widget.mergeable
                  ? '下面 ${widget.candidates.length} 条流水的金额、账户与方向一致。'
                        '勾选属于同一笔的流水；未勾选的会留到下一轮确认。'
                        '合并后只保留你选中的一笔，来源合并，不再重复计入。'
                  : '下面 ${widget.candidates.length} 条流水的账户、金额、方向或时间'
                        '对不上，合并会丢掉一条真实记录，只能分别保留。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                child: widget.mergeable
                    ? RadioGroup<String>(
                        groupValue: _keepId,
                        onChanged: (value) {
                          if (value != null) _selectKeep(value);
                        },
                        child: Column(
                          children: [
                            for (final txn in widget.candidates)
                              LedgerListTile(
                                key: ValueKey('merge-candidate-row-${txn.id}'),
                                contentPadding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                                leading: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                      key: ValueKey(
                                        'merge-candidate-select-${txn.id}',
                                      ),
                                      value: _selectedIds.contains(txn.id),
                                      onChanged: (value) => _toggleSelected(
                                        txn.id,
                                        value ?? false,
                                      ),
                                    ),
                                    Radio<String>(
                                      key: ValueKey(
                                        'merge-candidate-keep-${txn.id}',
                                      ),
                                      value: txn.id,
                                    ),
                                  ],
                                ),
                                title: Text(
                                  _titleOf(txn),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                subtitle: Text(
                                  _detailOf(
                                    txn,
                                    widget.accountNames[txn.accountId],
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                                trailing: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      _amountOf(txn),
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 4),
                                    _MergeStateBadge(
                                      keep:
                                          txn.id == _keepId &&
                                          _selectedIds.contains(txn.id),
                                      selected: _selectedIds.contains(txn.id),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      )
                    : Column(
                        children: [
                          for (final txn in widget.candidates)
                            _PlainCandidateRow(
                              txn: txn,
                              accountName: widget.accountNames[txn.accountId],
                            ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () =>
                      Navigator.of(context)
                          .pop(const MergeCandidateChoice(merge: false)),
                  child: const Text('不是同一笔'),
                ),
                const SizedBox(width: 8),
                if (widget.mergeable)
                  FilledButton(
                    onPressed: selectedCount < 2
                        ? null
                        : () => Navigator.of(context).pop(
                            MergeCandidateChoice(
                              merge: true,
                              keepTxnId: _keepId,
                              txnIds: _selectedIds.toList()..sort(),
                            ),
                          ),
                    child: Text(
                      selectedCount < 2
                          ? '至少选 2 条'
                          : selectedCount == widget.candidates.length
                          ? '合并为一笔'
                          : '合并选中的 $selectedCount 条',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MergeStateBadge extends StatelessWidget {
  const _MergeStateBadge({required this.keep, required this.selected});

  final bool keep;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final background = keep
        ? colors.primaryContainer
        : selected
        ? colors.tertiaryContainer
        : colors.surfaceContainerHighest;
    final foreground = keep
        ? colors.onPrimaryContainer
        : selected
        ? colors.onTertiaryContainer
        : colors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: context.ledgerShapes.smallRadius,
      ),
      child: Text(
        keep
            ? '保留'
            : selected
            ? '将合并'
            : '不合并',
        style: theme.textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _PlainCandidateRow extends StatelessWidget {
  const _PlainCandidateRow({required this.txn, required this.accountName});

  final Txn txn;
  final String? accountName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _titleOf(txn),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  _detailOf(txn, accountName),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(_amountOf(txn), style: theme.textTheme.titleSmall),
        ],
      ),
    );
  }
}

/// 两笔都有置信时间区间时必须重叠；没有区间的旧记录不挡合并。
/// 两份原文都只给到点时留十分钟，和对账候选的口径一致。
bool _timeCompatible(Txn left, Txn right) {
  final a = left.timeWindow;
  final b = right.timeWindow;
  if (a == null || b == null) return true;
  if (a.compatible(b)) return true;
  if (!a.isPoint || !b.isPoint) return false;
  return a.from.difference(b.from).abs() <= const Duration(minutes: 10);
}

String _titleOf(Txn txn) {
  final title = txn.displayTitle;
  return title.isEmpty ? '无对方信息' : title;
}

String _detailOf(Txn txn, String? accountName) {
  final sources = sourcesLabel(txn.sources);
  return [
    _timeLabel(txn.occurredAt),
    ?accountName,
    if (sources.isNotEmpty) sources,
  ].join(' · ');
}

String _amountOf(Txn txn) {
  final sign = txn.direction == Direction.inflow ? '+¥' : '-¥';
  return '$sign ${Money(txn.amountCents)}';
}

String _timeLabel(DateTime at) {
  final month = at.month.toString().padLeft(2, '0');
  final day = at.day.toString().padLeft(2, '0');
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '${at.year}-$month-$day $hour:$minute';
}
