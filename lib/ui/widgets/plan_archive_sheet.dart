import 'package:flutter/material.dart';

import '../planning/planning_ledger.dart';
import '../theme/page_themes.dart';
import 'planning_unified_list.dart';

/// 弹出已完成的计划归档。
///
/// 已完成的计划不再占统一列表的主区，但历史仍可查：归档只影响展示，
/// 结算记录与账本事实都不动。
Future<void> showPlanArchiveSheet(
  BuildContext context, {
  required PlanningLedger ledger,
  required ValueChanged<PlanningEntry> onEntryTap,
}) {
  return showLedgerModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _PlanArchiveSheet(
      ledger: ledger,
      onEntryTap: onEntryTap,
    ),
  );
}

final class _PlanArchiveSheet extends StatelessWidget {
  const _PlanArchiveSheet({required this.ledger, required this.onEntryTap});

  final PlanningLedger ledger;
  final ValueChanged<PlanningEntry> onEntryTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = ledger.archivedEntries;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '已完成归档',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '这些计划已经完成，不再占主列表；点开仍可查看明细。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: PlanningUnifiedPlanList(
                  entries: entries,
                  ledger: ledger,
                  onEntryTap: (entry) {
                    Navigator.of(context).pop();
                    onEntryTap(entry);
                  },
                  emptyMessage: '这个区间没有已完成的计划。',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
