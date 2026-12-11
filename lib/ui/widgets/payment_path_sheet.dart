import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';
import './ledger_help_tip.dart';

/// 用户对「路径待确认」的处理结果：确认某一组，或判定它们不是同一次支付。
final class PathCandidateChoice {
  const PathCandidateChoice({required this.confirm, required this.txnIds});

  final bool confirm;
  final List<String> txnIds;
}

/// 让用户从多条候选路径里选一条。返回 null 表示直接关掉弹层。
Future<PathCandidateChoice?> showPaymentPathSheet(
  BuildContext context, {
  required List<List<String>> candidatePaths,
  required Map<String, Txn> txnsById,
  required Map<String, String> accountNames,
}) {
  if (candidatePaths.isEmpty) return Future.value(null);
  return showLedgerModalBottomSheet<PathCandidateChoice>(
    context: context,
    showDragHandle: true,
    builder: (context) => _PaymentPathSheet(
      candidatePaths: candidatePaths,
      txnsById: txnsById,
      accountNames: accountNames,
    ),
  );
}

class _PaymentPathSheet extends StatefulWidget {
  const _PaymentPathSheet({
    required this.candidatePaths,
    required this.txnsById,
    required this.accountNames,
  });

  final List<List<String>> candidatePaths;
  final Map<String, Txn> txnsById;
  final Map<String, String> accountNames;

  @override
  State<_PaymentPathSheet> createState() => _PaymentPathSheetState();
}

class _PaymentPathSheetState extends State<_PaymentPathSheet> {
  int _selected = 0;

  Set<String> get _allIds => {
    for (final path in widget.candidatePaths) ...path,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('路径待确认', style: theme.textTheme.titleLarge),
                ),
                const LedgerHelpTip(
                  message:
                      '这些流水金额相同、时间接近，'
                      '可能是同一次支付的订单、支付与扣款',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('选一条真正的同一次支付；不是的话点「不是同一次」。', style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: RadioGroup<int>(
                  groupValue: _selected,
                  onChanged: (value) {
                    if (value != null) setState(() => _selected = value);
                  },
                  child: Column(
                    children: [
                      for (var i = 0; i < widget.candidatePaths.length; i++)
                        _PathOption(
                          index: i,
                          txnIds: widget.candidatePaths[i],
                          txnsById: widget.txnsById,
                          accountNames: widget.accountNames,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(
                    PathCandidateChoice(
                      confirm: false,
                      txnIds: _allIds.toList()..sort(),
                    ),
                  ),
                  child: const Text('不是同一次'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(
                    PathCandidateChoice(
                      confirm: true,
                      txnIds: widget.candidatePaths[_selected],
                    ),
                  ),
                  child: const Text('确认这条路径'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PathOption extends StatelessWidget {
  const _PathOption({
    required this.index,
    required this.txnIds,
    required this.txnsById,
    required this.accountNames,
  });

  final int index;
  final List<String> txnIds;
  final Map<String, Txn> txnsById;
  final Map<String, String> accountNames;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RadioListTile<int>(
      key: ValueKey('path-candidate-$index'),
      value: index,
      contentPadding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      title: Text('候选 ${index + 1}', style: theme.textTheme.labelMedium),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final id in txnIds)
            if (txnsById[id] case final txn?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        _layerLabel(txn.layer),
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        [
                          _titleOf(txn),
                          if (accountNames[txn.accountId] != null)
                            accountNames[txn.accountId]!,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${txn.direction == Direction.inflow ? '+' : '-'}¥ ${Money(txn.amountCents)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

String _layerLabel(PaymentLayer layer) => switch (layer) {
  PaymentLayer.order => '订单',
  PaymentLayer.payment => '支付',
  PaymentLayer.leg => '资金',
};

String _titleOf(Txn txn) {
  final title = txn.displayTitle;
  return title.isEmpty ? '无对方信息' : title;
}
