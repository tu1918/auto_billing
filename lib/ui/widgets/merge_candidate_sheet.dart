import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import 'source_badge.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import './ledger_list_tile.dart';
import './ledger_help_tip.dart';

/// 用户对「疑似同一笔」的处理结果。保留时带上要留下的流水 id。
final class MergeCandidateChoice {
  const MergeCandidateChoice({required this.merge, this.keepTxnId});

  final bool merge;
  final String? keepTxnId;
}

/// 「疑似同一笔」候选列表。返回 null 表示用户直接关掉弹层。
Future<MergeCandidateChoice?> showMergeCandidateSheet(
  BuildContext context, {
  required List<Txn> candidates,
  required Map<String, String> accountNames,
  bool accountTrackingEnabled = true,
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
        (!accountTrackingEnabled || txn.accountId == first.accountId) &&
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
      accountTrackingEnabled: accountTrackingEnabled,
    ),
  );
}

class _MergeCandidateSheet extends StatefulWidget {
  const _MergeCandidateSheet({
    required this.candidates,
    required this.accountNames,
    required this.mergeable,
    required this.accountTrackingEnabled,
  });

  final List<Txn> candidates;
  final Map<String, String> accountNames;
  final bool mergeable;
  final bool accountTrackingEnabled;

  @override
  State<_MergeCandidateSheet> createState() => _MergeCandidateSheetState();
}

class _MergeCandidateSheetState extends State<_MergeCandidateSheet> {
  late String _keepId = widget.candidates.first.id;

  void _selectKeep(String id) => setState(() => _keepId = id);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('疑似同一笔', style: theme.textTheme.titleLarge),
                ),
                if (widget.mergeable)
                  LedgerHelpTip(
                    message: widget.accountTrackingEnabled
                        ? '这些流水的金额、账户与方向一致；其余流水会被移除，不再重复计入'
                        : '这些流水的金额与方向一致；其余流水会被移除，不再重复计入',
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              widget.mergeable
                  ? '选择要保留的一条，其余会被移除。'
                  : widget.accountTrackingEnabled
                  ? '下面 ${widget.candidates.length} 条流水的账户、金额、方向或时间'
                        '对不上，只保留一条会丢掉真实记录，只能分别保留。'
                  : '下面 ${widget.candidates.length} 条流水的金额、方向或时间'
                        '对不上，只保留一条会丢掉真实记录，只能分别保留。',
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
                                onTap: () => _selectKeep(txn.id),
                                leading: Radio<String>(
                                  key: ValueKey(
                                    'merge-candidate-keep-${txn.id}',
                                  ),
                                  value: txn.id,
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
                                    widget.accountTrackingEnabled
                                        ? widget.accountNames[txn.accountId]
                                        : null,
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
                                    _MergeStateBadge(keep: txn.id == _keepId),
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
                              accountName: widget.accountTrackingEnabled
                                  ? widget.accountNames[txn.accountId]
                                  : null,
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
                    onPressed: () => Navigator.of(context).pop(
                      MergeCandidateChoice(merge: true, keepTxnId: _keepId),
                    ),
                    child: const Text('保留这一条'),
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
  const _MergeStateBadge({required this.keep});

  final bool keep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: keep ? colors.primaryContainer : colors.surfaceContainerHighest,
        borderRadius: context.ledgerShapes.smallRadius,
      ),
      child: Text(
        keep ? '保留' : '移除',
        style: theme.textTheme.labelSmall?.copyWith(
          color: keep ? colors.onPrimaryContainer : colors.onSurfaceVariant,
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
