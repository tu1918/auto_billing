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
      accountNames: {
        for (final account in session.view.accounts)
          account.id: account.displayName,
      },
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
    required this.accountNames,
    required this.onManageAll,
  });

  final DateTime month;
  final List<FutureFlow> flows;

  /// 账户 id → 显示名，用于转移行的「转出 → 转入」。
  final Map<String, String> accountNames;
  final VoidCallback onManageAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 汇总按类型分开：资金转移和归还的本金不并入收入、支出。
    final income = flows.fold<int>(
      0,
      (sum, flow) =>
          sum +
          (flow.spec.kind == PlanKind.income
              ? flow.spec.amount.expectedCents
              : 0),
    );
    final expense = flows.fold<int>(
      0,
      (sum, flow) =>
          sum +
          (flow.spec.kind == PlanKind.expense
              ? flow.spec.amount.expectedCents
              : 0),
    );
    final transfer = flows.fold<int>(
      0,
      (sum, flow) =>
          sum +
          (flow.spec.kind == PlanKind.transfer
              ? flow.spec.amount.expectedCents
              : 0),
    );
    final repayment = flows.fold<int>(
      0,
      (sum, flow) => sum + (flow.spec.kind.isAdvance
          ? flow.spec.principalOf(flow.spec.amount.expectedCents)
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
              '${month.year} 年 ${month.month} 月 · '
              '收入 ¥ ${Money(income)} · 支出 ¥ ${Money(expense)} · '
              '转移 ¥ ${Money(transfer)} · 归还 ¥ ${Money(repayment)}',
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
                    final kind = spec.kind;
                    final neutral = kind == PlanKind.transfer || kind.isAdvance;
                    final icon = switch (kind) {
                      PlanKind.income || PlanKind.receivable => Icons.south_west,
                      PlanKind.expense || PlanKind.payable => Icons.north_east,
                      PlanKind.transfer => Icons.swap_horiz,
                    };
                    final amountColor = neutral
                        ? colors.onSurface
                        : kind == PlanKind.income
                        ? colors.primary
                        : colors.error;
                    return ListTile(
                      key: ValueKey('monthly-recurring-${spec.id}'),
                      leading: CircleAvatar(child: Icon(icon)),
                      title: Text(spec.title, maxLines: 1),
                      subtitle: Text(
                        [
                          at == null ? '日期未定' : _date(at),
                          if (kind == PlanKind.transfer) _transferRoute(spec),
                          _state(flow.state),
                          if (flow.settledCents > 0)
                            '已关联 ¥ ${Money(flow.settledCents)}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        '¥ ${Money(spec.amount.expectedCents)}',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: amountColor,
                        ),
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

  String _transferRoute(PlannedFlowSpec spec) {
    String name(String? id) =>
        id == null ? '?' : accountNames[id] ?? id.replaceFirst('acct:', '');
    return '${name(spec.fromAccountId)} → ${name(spec.toAccountId)}';
  }

  String _date(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  String _state(FutureFlowState state) => switch (state) {
    FutureFlowState.planned => '计划中',
    FutureFlowState.due => '到期',
    FutureFlowState.overdue => '待确认',
    FutureFlowState.partiallySettled => '部分结算',
    FutureFlowState.settled => '已结算',
    FutureFlowState.skipped => '已跳过',
    FutureFlowState.cancelled => '已取消',
    FutureFlowState.superseded => '旧版本',
  };
}
