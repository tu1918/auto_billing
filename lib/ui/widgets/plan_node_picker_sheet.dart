import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../theme/page_themes.dart';
import 'ledger_modal_sheet.dart';
import 'txn_plan_link.dart';

/// 选计划的结果：null 表示取消，`clear` 为 true 表示取消关联。
typedef PlanNodeChoice = ({String? nodeId, bool clear});

/// 计划节点选择器。返回 null 表示用户没有做出选择。
Future<PlanNodeChoice?> showPlanNodePicker(
  BuildContext context, {
  required List<TxnPlanCandidate> candidates,
  required String title,
  String? selectedNodeId,
  String emptyHint = '没有可选的计划',
}) {
  return showLedgerModalBottomSheet<PlanNodeChoice>(
    context: context,
    showDragHandle: true,
    builder: (_) => _PlanNodePickerSheet(
      candidates: candidates,
      title: title,
      selectedNodeId: selectedNodeId,
      emptyHint: emptyHint,
    ),
  );
}

class _PlanNodePickerSheet extends StatelessWidget {
  const _PlanNodePickerSheet({
    required this.candidates,
    required this.title,
    required this.selectedNodeId,
    required this.emptyHint,
  });

  final List<TxnPlanCandidate> candidates;
  final String title;
  final String? selectedNodeId;
  final String emptyHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerModalSheet(
      title: title,
      maxHeightFactor: 0.72,
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          const Spacer(),
        ],
      ),
      child: candidates.isEmpty
          ? Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                emptyHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (selectedNodeId != null)
                  ListTile(
                    key: const ValueKey('plan-node-option-clear'),
                    leading: const Icon(Icons.link_off, size: 20),
                    title: const Text('不关联计划'),
                    onTap: () =>
                        Navigator.of(context).pop((nodeId: null, clear: true)),
                  ),
                for (final candidate in candidates)
                  ListTile(
                    key: ValueKey('plan-node-option:${candidate.nodeId}'),
                    selected: candidate.nodeId == selectedNodeId,
                    title: Text(candidate.title),
                    subtitle: Text(
                      '${candidate.direction == PlanBudgetDirection.inflow ? '收入计划' : '支出预算'} · '
                      '${_date(candidate.periodStart)} – '
                      '${candidate.periodEnd == null ? '长期' : _date(candidate.periodEnd!)} · '
                      '已结 ¥ ${Money(candidate.settledCents)} / '
                      '额度 ¥ ${Money(candidate.amountCents)}',
                    ),
                    onTap: () =>
                        Navigator.of(context)
                            .pop((nodeId: candidate.nodeId, clear: false)),
                  ),
              ],
            ),
    );
  }

  static String _date(DateTime value) =>
      '${value.month.toString().padLeft(2, '0')}.'
      '${value.day.toString().padLeft(2, '0')}';
}
