import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import 'source_badge.dart';

/// 「疑似同一笔」候选列表。返回 true 表示合并为一笔，false 表示不是同一笔，
/// null 表示用户直接关掉弹层。
Future<bool?> showMergeCandidateSheet(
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
        txn.direction == first.direction,
  );

  return showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (context) => _MergeCandidateSheet(
      candidates: sorted,
      accountNames: accountNames,
      mergeable: mergeable,
    ),
  );
}

class _MergeCandidateSheet extends StatelessWidget {
  const _MergeCandidateSheet({
    required this.candidates,
    required this.accountNames,
    required this.mergeable,
  });

  final List<Txn> candidates;
  final Map<String, String> accountNames;
  final bool mergeable;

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
            Text('疑似同一笔', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              mergeable
                  ? '下面 ${candidates.length} 条流水的金额、账户与方向一致。'
                        '合并后只保留最早一条，来源合并，不再重复计入。'
                  : '下面 ${candidates.length} 条流水的账户、金额或方向不一致，'
                        '合并会丢掉一条真实记录，只能分别保留。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final txn in candidates)
                      _CandidateRow(
                        txn: txn,
                        accountName: accountNames[txn.accountId],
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
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('不是同一笔'),
                ),
                const SizedBox(width: 8),
                if (mergeable)
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('合并为一笔'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.txn, required this.accountName});

  final Txn txn;
  final String? accountName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = txn.counterparty.trim().isNotEmpty
        ? txn.counterparty
        : txn.description.trim().isNotEmpty
        ? txn.description
        : '无对方信息';
    final sources = sourcesLabel(txn.sources);
    final subtitle = [
      _timeLabel(txn.occurredAt),
      ?accountName,
      if (sources.isNotEmpty) sources,
    ].join(' · ');
    final sign = txn.direction == Direction.inflow ? '+¥' : '-¥';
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
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '$sign ${Money(txn.amountCents)}',
            style: theme.textTheme.titleSmall,
          ),
        ],
      ),
    );
  }
}

String _timeLabel(DateTime at) {
  final month = at.month.toString().padLeft(2, '0');
  final day = at.day.toString().padLeft(2, '0');
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '${at.year}-$month-$day $hour:$minute';
}
