import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../core/money.dart';
import '../../domain/model/planning.dart';
import '../pages/planning_page.dart';
import '../theme/page_themes.dart';

/// 弹出当月周期性收支汇总。
Future<void> showMonthlyRecurringSheet(
  BuildContext context, {
  required LedgerSession session,
}) {
  final now = session.now;
  final start = DateTime(now.year, now.month);
  final end = DateTime(now.year, now.month + 1);
  final flows = session.planning.flowsBetween(start, end).toList()
    ..sort((a, b) {
      final aAt = _scheduledAt(a.spec);
      final bAt = _scheduledAt(b.spec);
      final byDate = aAt == null
          ? (bAt == null ? 0 : 1)
          : bAt == null
          ? -1
          : aAt.compareTo(bAt);
      return byDate != 0 ? byDate : a.spec.title.compareTo(b.spec.title);
    });

  return showLedgerModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _MonthlyRecurringSheet(
      month: start,
      flows: flows,
      onManageAll: () {
        Navigator.of(context).pop();
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlanningPage(session: session),
          ),
        );
      },
    ),
  );
}

DateTime? _scheduledAt(PlannedFlowSpec spec) =>
    spec.expectedAt ?? spec.expectedWindow?.from;

final class _MonthlyRecurringSheet extends StatelessWidget {
  const _MonthlyRecurringSheet({
    required this.month,
    required this.flows,
    required this.onManageAll,
  });

  final DateTime month;
  final List<FutureFlow> flows;
  final VoidCallback onManageAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final income = flows.fold<int>(
      0,
      (sum, flow) =>
          sum +
          (flow.spec.direction == PlanDirection.inflow
              ? flow.spec.amount.expectedCents
              : 0),
    );
    final expense = flows.fold<int>(
      0,
      (sum, flow) =>
          sum +
          (flow.spec.direction == PlanDirection.outflow
              ? flow.spec.amount.expectedCents
              : 0),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('本月周期性收支', style: theme.textTheme.titleLarge),
                ),
                TextButton(onPressed: onManageAll, child: const Text('管理全部')),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${month.year} 年 ${month.month} 月 · 收入 ¥ ${Money(income)} · 支出 ¥ ${Money(expense)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (flows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text('本月没有周期性收支', style: theme.textTheme.bodyMedium),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: flows.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: colors.outlineVariant),
                  itemBuilder: (context, index) {
                    final flow = flows[index];
                    final spec = flow.spec;
                    final at = _scheduledAt(spec);
                    final inflow = spec.direction == PlanDirection.inflow;
                    return ListTile(
                      key: ValueKey('monthly-recurring-${spec.id}'),
                      leading: CircleAvatar(
                        child: Icon(
                          inflow ? Icons.south_west : Icons.north_east,
                        ),
                      ),
                      title: Text(spec.title, maxLines: 1),
                      subtitle: Text(
                        [
                          at == null ? '日期未定' : _date(at),
                          _state(flow.state),
                          if (flow.settledCents > 0)
                            '已关联 ¥ ${Money(flow.settledCents)}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        '¥ ${Money(spec.amount.expectedCents)}',
                        style: theme.textTheme.labelLarge,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _date(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  String _state(FutureFlowState state) => switch (state) {
    FutureFlowState.planned => '计划中',
    FutureFlowState.due => '到期',
    FutureFlowState.partiallySettled => '部分结算',
    FutureFlowState.settled => '已结算',
    FutureFlowState.skipped => '已跳过',
    FutureFlowState.cancelled => '已取消',
    FutureFlowState.superseded => '旧版本',
  };
}
