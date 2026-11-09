import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';

typedef TxnDay = ({DateTime day, List<Txn> txns});

/// 按自然日分组，日期与组内流水都按时间倒序。
List<TxnDay> groupTxnsByDay(Iterable<Txn> txns) {
  final grouped = <DateTime, List<Txn>>{};
  for (final txn in txns) {
    final day = DateTime(
      txn.occurredAt.year,
      txn.occurredAt.month,
      txn.occurredAt.day,
    );
    grouped.putIfAbsent(day, () => []).add(txn);
  }

  final days = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final day in days)
      (
        day: day,
        txns: grouped[day]!
          ..sort((a, b) {
            final byTime = b.occurredAt.compareTo(a.occurredAt);
            return byTime != 0 ? byTime : b.id.compareTo(a.id);
          }),
      ),
  ];
}

/// 一天的可折叠流水块，流水页与账户详情页共用。
class TxnDaySection extends StatelessWidget {
  const TxnDaySection({
    super.key,
    required this.day,
    required this.txns,
    required this.accountNames,
    this.showAccountName = true,
  });

  final DateTime day;
  final List<Txn> txns;
  final Map<String, String> accountNames;

  /// 账户详情页里所有流水都属于同一个账户，不再重复显示账户名。
  final bool showAccountName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final income = txns
        .where(
          (txn) =>
              txn.isEffective &&
              (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome),
        )
        .fold(0, (sum, txn) => sum + txn.amountCents);
    final expense = txns
        .where((txn) => txn.isEffective && txn.flow == FlowKind.expense)
        .fold(0, (sum, txn) => sum + txn.amountCents);

    final summary = [
      if (income > 0) '收入 ¥ ${Money(income)}',
      if (expense > 0) '支出 ¥ ${Money(expense)}',
    ];
    if (summary.isEmpty) summary.add('无收支，仅转账或校准');

    return ExpansionTile(
      initiallyExpanded: true,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      title: Text(
        _dayLabel(day),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(summary.join(' · '), style: theme.textTheme.bodySmall),
      children: [
        for (final txn in txns)
          _TxnTile(
            txn: txn,
            accountName: showAccountName ? accountNames[txn.accountId] : null,
          ),
      ],
    );
  }
}

class _TxnTile extends StatelessWidget {
  const _TxnTile({required this.txn, required this.accountName});

  final Txn txn;
  final String? accountName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = txn.counterparty.trim().isNotEmpty
        ? txn.counterparty
        : txn.description.trim().isNotEmpty
        ? txn.description
        : '无对方信息';

    final flow = _flowLabel(txn);
    final details = [
      if (txn.counterparty.trim().isNotEmpty &&
          txn.description.trim().isNotEmpty)
        txn.description,
      ?accountName,
      ?flow,
      _sourcesLabel(txn.sources),
      if (txn.isRefunded) '已退款',
      if (txn.isClosed) '已关闭',
    ];

    final amountColor = _amountColor(txn, colors);
    final platformBadge = _platformBadge(txn, theme);
    return ListTile(
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: colors.surfaceContainerHighest,
        child: Icon(
          _iconOf(txn),
          size: 18,
          color: amountColor ?? colors.onSurface,
        ),
      ),
      title: Row(
        children: [
          if (platformBadge != null) ...[
            platformBadge,
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: txn.isEffective
                  ? null
                  : const TextStyle(color: Colors.grey),
            ),
          ),
        ],
      ),
      subtitle: Text(
        details.join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        _amountText(txn),
        style: theme.textTheme.titleSmall?.copyWith(
          color: amountColor,
          decoration: txn.isEffective ? null : TextDecoration.lineThrough,
        ),
      ),
    );
  }
}

String _dayLabel(DateTime day) {
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return '${day.month}月${day.day}日 ${weekdays[day.weekday - 1]}';
}

String _amountText(Txn txn) {
  final amount = Money(txn.amountCents);
  if (txn.flow == FlowKind.transfer ||
      txn.flow == FlowKind.investmentIn ||
      txn.flow == FlowKind.investmentOut ||
      txn.flow == FlowKind.adjustment) {
    return '¥ $amount';
  }
  return txn.direction == Direction.inflow ? '+¥ $amount' : '-¥ $amount';
}

Color? _amountColor(Txn txn, ColorScheme colors) {
  if (!txn.isEffective) return colors.onSurfaceVariant;
  if (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome) {
    return colors.primary;
  }
  if (txn.flow == FlowKind.transfer ||
      txn.flow == FlowKind.investmentIn ||
      txn.flow == FlowKind.investmentOut ||
      txn.flow == FlowKind.adjustment) {
    return colors.onSurfaceVariant;
  }
  return null;
}

String txnPlatformLabel(TxnPlatform platform) => switch (platform) {
  TxnPlatform.wechat => '微信',
  TxnPlatform.alipay => '支付宝',
  TxnPlatform.jd => '京东',
  TxnPlatform.meituan => '美团',
  TxnPlatform.bank => '银行',
  TxnPlatform.manual => '手动',
};

Widget? _platformBadge(Txn txn, ThemeData theme) {
  if (txn.platforms.isEmpty) return null;
  final platforms = txn.platforms.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  final color = _platformColor(platforms.first, theme.colorScheme);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      platforms.map(txnPlatformLabel).join('+'),
      style: theme.textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

Color _platformColor(TxnPlatform platform, ColorScheme colors) =>
    switch (platform) {
      TxnPlatform.wechat => const Color(0xFF07C160),
      TxnPlatform.alipay => const Color(0xFF1677FF),
      TxnPlatform.jd => const Color(0xFFE1251B),
      TxnPlatform.meituan => const Color(0xFFFFB300),
      TxnPlatform.bank => colors.onSurfaceVariant,
      TxnPlatform.manual => colors.tertiary,
    };

String? _flowLabel(Txn txn) => switch (txn.flow) {
  FlowKind.transfer => '转账',
  FlowKind.investmentIn => '理财赎回',
  FlowKind.investmentOut => '理财申购',
  FlowKind.yieldIncome => '收益',
  FlowKind.adjustment => '余额校准',
  FlowKind.income || FlowKind.expense => null,
};

String _sourcesLabel(Set<TxnSource> sources) {
  final labels = [
    for (final source in sources)
      switch (source) {
        TxnSource.csv => '账单',
        TxnSource.pouch => '小荷包',
        TxnSource.marketplace => '平台订单',
        TxnSource.sms => '短信',
        TxnSource.notify => '通知',
        TxnSource.manual => '手动',
        TxnSource.page => '页面',
      },
  ]..sort();
  return labels.join('+');
}

IconData _iconOf(Txn txn) => switch (txn.flow) {
  FlowKind.transfer => Icons.swap_horiz,
  FlowKind.investmentIn || FlowKind.investmentOut => Icons.trending_up,
  FlowKind.yieldIncome => Icons.savings_outlined,
  FlowKind.adjustment => Icons.tune,
  FlowKind.income || FlowKind.expense =>
    txn.direction == Direction.inflow ? Icons.south_west : Icons.north_east,
};
