import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import 'txn_day_section.dart';

typedef TxnMonth = ({DateTime month, List<Txn> txns, List<TxnDay> days});

typedef TxnTotals = ({int income, int expense});

/// 有效流水的收入与支出合计。资金转移只在行内显示正负号，不计入账本
/// 合计；[includeTransfers] 为 true 时按方向计入账户自己的收支合计。
TxnTotals txnTotals(
  Iterable<Txn> txns, {
  bool includeTransfers = false,
  StatsBasis basis = StatsBasis.economic,
}) {
  var income = 0;
  var expense = 0;
  for (final txn in txns) {
    final isIncome = includeTransfers
        ? txn.countsAsAccountIncome
        : txn.countsAsIncomeUnder(basis);
    final isExpense = includeTransfers
        ? txn.countsAsAccountExpense
        : txn.countsAsExpenseUnder(basis);
    if (isIncome) {
      income += txn.amountCents;
    } else if (isExpense) {
      expense += txn.amountCents;
    }
  }
  return (income: income, expense: expense);
}

/// 先按自然日倒序，再按月归拢；月内日的顺序保持不变。
List<TxnMonth> groupTxnsByMonth(Iterable<Txn> txns) {
  final days = groupTxnsByDay(txns);
  final grouped = <DateTime, List<TxnDay>>{};
  for (final day in days) {
    final month = DateTime(day.day.year, day.day.month);
    grouped.putIfAbsent(month, () => []).add(day);
  }
  final months = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final month in months)
      (
        month: month,
        days: grouped[month]!,
        txns: [for (final day in grouped[month]!) ...day.txns],
      ),
  ];
}

/// 月头是 pinned sliver，高度必须固定；随系统字号一起放大。
double txnMonthHeaderExtent(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return 20 + scaler.scale(28) + 2 + scaler.scale(14);
}

/// 月份页签：左边月号，中间年月与天数，右边当月收支。
/// 整条可点，收起后只留这一条摘要。
class TxnMonthHeader extends StatelessWidget {
  const TxnMonthHeader({
    super.key,
    required this.month,
    required this.totals,
    required this.dayCount,
    required this.txnCount,
    required this.expanded,
    required this.onTap,
  });

  final DateTime month;
  final TxnTotals totals;
  final int dayCount;
  final int txnCount;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final metaStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: context.ledgerType(10.5),
      height: 1.35,
      letterSpacing: 0.3,
      color: colors.onSurfaceVariant,
    );
    final amountStyle = ledgerMoneyStyle(
      context,
      size: 12,
      weight: FontWeight.w600,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
          child: Row(
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${month.month}',
                      style: ledgerMoneyStyle(
                        context,
                        size: 26,
                        weight: FontWeight.w700,
                      ).copyWith(height: 1, letterSpacing: -1),
                    ),
                    TextSpan(
                      text: '月',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${month.year}', style: metaStyle),
                    Text(
                      '$dayCount 天 · $txnCount 笔',
                      style: metaStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '收 ¥ ${Money(totals.income)}',
                    style: amountStyle.copyWith(
                      color: totals.income > 0
                          ? colors.primary
                          : colors.outline,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '支 ¥ ${Money(totals.expense)}',
                    style: amountStyle.copyWith(
                      color: totals.expense > 0
                          ? colors.onSurface
                          : colors.outline,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 2),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 吸顶月头。滚动时当月页签留在顶部，换月时被下一个月推走。
class TxnMonthHeaderDelegate extends SliverPersistentHeaderDelegate {
  const TxnMonthHeaderDelegate({required this.extent, required this.child});

  final double extent;
  final Widget child;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: SizedBox(height: extent, child: child),
    );
  }

  @override
  bool shouldRebuild(covariant TxnMonthHeaderDelegate oldDelegate) =>
      oldDelegate.extent != extent || oldDelegate.child != child;
}
