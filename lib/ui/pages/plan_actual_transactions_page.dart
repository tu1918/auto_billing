// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/queries/plan_actual_transactions.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/txn_day_section.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txn_write_off.dart';
import '../widgets/txn_month_section.dart';

/// 计划详情里的真实收支流水；列表口径与账户详情保持一致。
final class PlanActualTransactionsPage extends StatefulWidget {
  const PlanActualTransactionsPage({
    super.key,
    required this.session,
    required this.planId,
    required this.planTitle,
  });

  final LedgerSession session;
  final String planId;
  final String planTitle;

  @override
  State<PlanActualTransactionsPage> createState() =>
      _PlanActualTransactionsPageState();
}

class _PlanActualTransactionsPageState
    extends State<PlanActualTransactionsPage> {
  final Set<DateTime> _collapsedMonths = {};

  void _toggleMonth(DateTime month) {
    setState(() {
      if (!_collapsedMonths.remove(month)) _collapsedMonths.add(month);
    });
  }

  Future<void> _openTxnDetail(Txn txn) async {
    final edit = EditTxnUseCase(session: widget.session);
    final view = widget.session.view;
    final txnsById = {for (final item in view.txnsOf()) item.id: item};
    final group = view.groups
        .where(
          (item) =>
              item.txnIds.contains(txn.id) &&
              item.txnIds.every(
                (id) => txnsById[id]?.flow == FlowKind.transfer,
              ),
        )
        .firstOrNull;
    final members = group == null
        ? const <Txn>[]
        : [for (final id in group.txnIds) ?txnsById[id]];

    await showTxnDetailSheet(
      context,
      txn: txn,
      view: view,
      transferGroup: group,
      transferMembers: members,
      actionsFor: (target) => (
        setFlow: (flow) => edit(txnId: target.id, flow: flow),
        setTransfer:
            ({
              String? fromAccountId,
              String? toAccountId,
              required bool needsRepay,
            }) => edit(
              txnId: target.id,
              flow: FlowKind.transfer,
              transferFromAccountId: fromAccountId,
              transferToAccountId: toAccountId,
              transferNeedsRepay: needsRepay,
            ),
        setAccount: (accountId) => edit(txnId: target.id, accountId: accountId),
        setCounterparty: (counterparty) =>
            edit(txnId: target.id, counterparty: counterparty),
        setDetails: ({String? title, int? amountCents, String? description}) =>
            edit(
              txnId: target.id,
              title: title,
              amountCents: amountCents,
              description: description,
            ),
        setCategory: (categoryId) => edit(
          txnId: target.id,
          categoryId: categoryId,
          clearCategory: categoryId == null,
        ),
        delete: () async {
          final delete = DeleteTxnUseCase(session: widget.session);
          await delete(target.id);
        },
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
      planLinkActions: txnPlanLinkActionsFor(widget.session),
      onWriteOff: (target) => runTxnWriteOff(
        context,
        session: widget.session,
        txnId: target.id,
        income: target.flow == FlowKind.income,
        amountCents: target.amountCents,
      ),
      onConfirmEntry: (target) => edit(txnId: target.id, completeReview: true),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = widget.session.view;
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };
    final txns = PlanActualTxnQuery(session: widget.session)(widget.planId);
    final months = groupTxnsByMonth(txns);
    final totals = txnTotals(txns);

    return Scaffold(
      appBar: LedgerAppBar(title: Text(widget.planTitle)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: LedgerGlassCard(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('实际收支', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: _AmountMetric(
                                  label: '实际收入',
                                  cents: totals.income,
                                  positive: true,
                                ),
                              ),
                              Expanded(
                                child: _AmountMetric(
                                  label: '实际支出',
                                  cents: totals.expense,
                                  positive: false,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
                  child: Row(
                    children: [
                      Text('这个计划的流水', style: theme.textTheme.titleMedium),
                      const Spacer(),
                      Text(
                        '${txns.length} 笔',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (txns.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: LedgerGlassCard(
                      child: LedgerEmptyState(
                        compact: true,
                        icon: Icons.receipt_long_outlined,
                        title: '这个计划还没有实际收支。',
                        message: '记一笔、关联已有流水或导入账单后会出现在这里。',
                        padding: EdgeInsets.all(20),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (final month in months) ...[
            SliverPersistentHeader(
              pinned: true,
              delegate: TxnMonthHeaderDelegate(
                extent: txnMonthHeaderExtent(context),
                child: TxnMonthHeader(
                  key: ValueKey(
                    'txn-month-header-${month.month.year}-${month.month.month}',
                  ),
                  month: month.month,
                  totals: txnTotals(month.txns),
                  dayCount: month.days.length,
                  txnCount: month.txns.length,
                  expanded: !_collapsedMonths.contains(month.month),
                  onTap: () => _toggleMonth(month.month),
                ),
              ),
            ),
            if (!_collapsedMonths.contains(month.month))
              SliverList.builder(
                itemCount: month.days.length,
                itemBuilder: (context, index) {
                  final entry = month.days[index];
                  return TxnDaySection(
                    key: ValueKey(entry.day),
                    day: entry.day,
                    txns: entry.txns,
                    accountNames: accountNames,
                    categories: widget.session.view.categories,
                    onTxnTap: _openTxnDetail,
                  );
                },
              ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

class _AmountMetric extends StatelessWidget {
  const _AmountMetric({
    required this.label,
    required this.cents,
    required this.positive,
  });

  final String label;
  final int cents;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final value = positive ? '+¥ ${Money(cents)}' : '-¥ ${Money(cents)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            color: cents == 0
                ? colors.onSurface
                : positive
                ? colors.primary
                : colors.error,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
