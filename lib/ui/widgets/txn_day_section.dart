import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import 'source_badge.dart';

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
    this.mergeGroups = const {},
    this.pathGroups = const {},
    this.transferGroups = const {},
    this.onTxnTap,
    this.onMergeTap,
    this.onPathTap,
    this.onSetFlow,
    this.onMergeWith,
    this.onDelete,
  });

  final DateTime day;
  final List<Txn> txns;
  final Map<String, String> accountNames;

  /// 账户详情页里所有流水都属于同一个账户，不再重复显示账户名。
  final bool showAccountName;

  /// 每个候选流水 id → 整组候选（含自己）。空表示没有疑似同一笔。
  final Map<String, List<Txn>> mergeGroups;

  /// 每个路径候选流水 id → 整组候选路径。
  final Map<String, List<List<String>>> pathGroups;

  /// 每个已配对流水 id → 它所属的转账组；两侧齐全时折叠成一行。
  final Map<String, TransferGroup> transferGroups;

  /// 点一行流水时交给调用方查看详情；为空时行不可点。
  final void Function(Txn txn)? onTxnTap;

  /// 点「疑似同一笔」时把整组候选交给调用方。
  final void Function(List<Txn> candidates)? onMergeTap;

  /// 点「路径待确认」时把整组候选路径交给调用方。
  final void Function(List<List<String>> candidatePaths)? onPathTap;

  /// 行内「修改状态」菜单选中后回调；为空时不显示状态项。
  final void Function(Txn txn, FlowKind flow)? onSetFlow;

  /// 行内「与其他流水合并…」选中后回调；为空时不显示合并项。
  final void Function(Txn txn)? onMergeWith;

  /// 行内「删除流水…」选中后回调；为空时不显示删除项。
  final void Function(Txn txn)? onDelete;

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
        for (final entry in displayTxnEntries(txns, transferGroups))
          switch (entry) {
            TxnSingleEntry(:final txn) => _TxnTile(
              txn: txn,
              accountName: showAccountName ? accountNames[txn.accountId] : null,
              mergeCandidates: mergeGroups[txn.id] ?? const [],
              pathCandidates: pathGroups[txn.id] ?? const [],
              onTxnTap: onTxnTap,
              onMergeTap: onMergeTap,
              onPathTap: onPathTap,
              onSetFlow: onSetFlow,
              onMergeWith: onMergeWith,
              onDelete: onDelete,
            ),
            TxnGroupEntry(:final group, :final members) => _TransferGroupTile(
              group: group,
              members: members,
              accountNames: accountNames,
              showAccountName: showAccountName,
              mergeGroups: mergeGroups,
              pathGroups: pathGroups,
              onTxnTap: onTxnTap,
              onMergeTap: onMergeTap,
              onPathTap: onPathTap,
              onSetFlow: onSetFlow,
              onMergeWith: onMergeWith,
              onDelete: onDelete,
            ),
          },
      ],
    );
  }
}

sealed class TxnDisplayEntry {
  const TxnDisplayEntry();
}

final class TxnSingleEntry extends TxnDisplayEntry {
  const TxnSingleEntry(this.txn);

  final Txn txn;
}

final class TxnGroupEntry extends TxnDisplayEntry {
  const TxnGroupEntry(this.group, this.members);

  final TransferGroup group;
  final List<Txn> members;
}

/// 把已配对的转账腿收成一组；只有组内所有腿都在当前列表里才折叠，
/// 跨天或被筛选掉一侧时仍按单条显示。
List<TxnDisplayEntry> displayTxnEntries(
  List<Txn> txns,
  Map<String, TransferGroup> transferGroups,
) {
  final byId = {for (final txn in txns) txn.id: txn};
  final shown = <String>{};
  final entries = <TxnDisplayEntry>[];
  for (final txn in txns) {
    if (shown.contains(txn.id)) continue;
    final group = transferGroups[txn.id];
    if (group != null) {
      final members = <Txn>[];
      var complete = true;
      for (final id in group.txnIds) {
        final member = byId[id];
        if (member == null) {
          complete = false;
          break;
        }
        members.add(member);
      }
      if (complete) {
        shown.addAll(group.txnIds);
        entries.add(TxnGroupEntry(group, members));
        continue;
      }
    }
    shown.add(txn.id);
    entries.add(TxnSingleEntry(txn));
  }
  return entries;
}

/// 一笔资金转移的两条腿：收起时只显示「账户 A → 账户 B」与金额。
class _TransferGroupTile extends StatelessWidget {
  const _TransferGroupTile({
    required this.group,
    required this.members,
    required this.accountNames,
    required this.showAccountName,
    this.mergeGroups = const {},
    this.pathGroups = const {},
    this.onTxnTap,
    this.onMergeTap,
    this.onPathTap,
    this.onSetFlow,
    this.onMergeWith,
    this.onDelete,
  });

  final TransferGroup group;
  final List<Txn> members;
  final Map<String, String> accountNames;
  final bool showAccountName;
  final Map<String, List<Txn>> mergeGroups;
  final Map<String, List<List<String>>> pathGroups;
  final void Function(Txn txn)? onTxnTap;
  final void Function(List<Txn> candidates)? onMergeTap;
  final void Function(List<List<String>> candidatePaths)? onPathTap;
  final void Function(Txn txn, FlowKind flow)? onSetFlow;
  final void Function(Txn txn)? onMergeWith;
  final void Function(Txn txn)? onDelete;

  String _nameOf(Txn txn) =>
      accountNames[txn.accountId] ?? txn.accountId.replaceFirst('acct:', '');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final out = members
        .where((txn) => txn.direction == Direction.outflow)
        .firstOrNull;
    final incoming = members
        .where((txn) => txn.direction == Direction.inflow)
        .firstOrNull;
    final title = out != null && incoming != null
        ? '${_nameOf(out)} → ${_nameOf(incoming)}'
        : '资金转移';
    final amount = (out ?? members.first).amountCents;

    return ExpansionTile(
      key: ObjectKey(group.id),
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: colors.surfaceContainerHighest,
        child: Icon(Icons.swap_horiz, size: 18, color: colors.onSurfaceVariant),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          Text(
            '¥ ${Money(amount)}',
            style: theme.textTheme.titleSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
      subtitle: Text('资金转移', style: theme.textTheme.bodySmall),
      children: [
        for (final member in members)
          _TxnTile(
            txn: member,
            accountName: showAccountName
                ? accountNames[member.accountId]
                : null,
            mergeCandidates: mergeGroups[member.id] ?? const [],
            pathCandidates: pathGroups[member.id] ?? const [],
            onTxnTap: onTxnTap,
            onMergeTap: onMergeTap,
            onPathTap: onPathTap,
            onSetFlow: onSetFlow,
            onMergeWith: onMergeWith,
            onDelete: onDelete,
          ),
      ],
    );
  }
}

class _TxnTile extends StatelessWidget {
  const _TxnTile({
    required this.txn,
    required this.accountName,
    this.mergeCandidates = const [],
    this.pathCandidates = const [],
    this.onTxnTap,
    this.onMergeTap,
    this.onPathTap,
    this.onSetFlow,
    this.onMergeWith,
    this.onDelete,
  });

  final Txn txn;
  final String? accountName;
  final List<Txn> mergeCandidates;
  final List<List<String>> pathCandidates;
  final void Function(Txn txn)? onTxnTap;
  final void Function(List<Txn> candidates)? onMergeTap;
  final void Function(List<List<String>> candidatePaths)? onPathTap;
  final void Function(Txn txn, FlowKind flow)? onSetFlow;
  final void Function(Txn txn)? onMergeWith;
  final void Function(Txn txn)? onDelete;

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
    final sources = sourcesLabel(txn.sources);
    final details = [
      if (txn.counterparty.trim().isNotEmpty &&
          txn.description.trim().isNotEmpty)
        txn.description,
      ?accountName,
      ?flow,
      if (sources.isNotEmpty) sources,
      if (txn.isRefunded) '已退款',
      if (txn.isClosed) '已关闭',
    ];

    final amountColor = txnAmountColor(txn, colors);
    final platformBadge = _platformBadge(txn, theme);
    Widget subtitleText = Text(
      details.join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final fullSources = fullSourcesLabel(txn.sources);
    if (fullSources.isNotEmpty) {
      subtitleText = Tooltip(message: fullSources, child: subtitleText);
    }
    final chips = [
      if (mergeCandidates.isNotEmpty)
        ActionChip(
          label: const Text('疑似同一笔'),
          avatar: const Icon(Icons.call_merge, size: 16),
          labelStyle: theme.textTheme.labelSmall,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          onPressed: () => onMergeTap?.call(mergeCandidates),
        ),
      if (pathCandidates.isNotEmpty)
        ActionChip(
          label: const Text('路径待确认'),
          avatar: const Icon(Icons.alt_route, size: 16),
          labelStyle: theme.textTheme.labelSmall,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          onPressed: () => onPathTap?.call(pathCandidates),
        ),
    ];
    final subtitle = chips.isEmpty
        ? subtitleText
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              subtitleText,
              const SizedBox(height: 2),
              Wrap(spacing: 6, children: chips),
            ],
          );
    return ListTile(
      onTap: onTxnTap == null ? null : () => onTxnTap!(txn),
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
      subtitle: subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            txnAmountText(txn),
            style: theme.textTheme.titleSmall?.copyWith(
              color: amountColor,
              decoration: txn.isEffective ? null : TextDecoration.lineThrough,
            ),
          ),
          if (onSetFlow != null || onMergeWith != null) _rowMenu(txn),
        ],
      ),
    );
  }

  Widget _rowMenu(Txn txn) {
    final current = _manualFlowOf(txn);
    PopupMenuItem<_TxnRowAction> flowItem(FlowKind flow, _TxnRowAction action) {
      final selected = current == flow;
      return PopupMenuItem<_TxnRowAction>(
        value: action,
        height: 40,
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: selected ? const Icon(Icons.check, size: 18) : null,
            ),
            const SizedBox(width: 8),
            Text(_flowMenuLabel(flow)),
          ],
        ),
      );
    }

    return PopupMenuButton<_TxnRowAction>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert, size: 18),
      padding: EdgeInsets.zero,
      onSelected: (action) {
        switch (action) {
          case _TxnRowAction.flowExpense:
            onSetFlow?.call(txn, FlowKind.expense);
          case _TxnRowAction.flowIncome:
            onSetFlow?.call(txn, FlowKind.income);
          case _TxnRowAction.flowExcluded:
            onSetFlow?.call(txn, FlowKind.excluded);
          case _TxnRowAction.mergeWith:
            onMergeWith?.call(txn);
          case _TxnRowAction.delete:
            onDelete?.call(txn);
        }
      },
      itemBuilder: (context) => [
        if (onSetFlow != null) ...[
          const PopupMenuItem<_TxnRowAction>(
            enabled: false,
            height: 36,
            child: Text('修改状态'),
          ),
          flowItem(FlowKind.expense, _TxnRowAction.flowExpense),
          flowItem(FlowKind.income, _TxnRowAction.flowIncome),
          flowItem(FlowKind.excluded, _TxnRowAction.flowExcluded),
        ],
        if (onSetFlow != null && onMergeWith != null) const PopupMenuDivider(),
        if (onMergeWith != null)
          const PopupMenuItem<_TxnRowAction>(
            value: _TxnRowAction.mergeWith,
            height: 44,
            child: Row(
              children: [
                SizedBox(width: 20, child: Icon(Icons.call_merge, size: 18)),
                SizedBox(width: 8),
                Text('与其他流水合并…'),
              ],
            ),
          ),
        if (onDelete != null) ...[
          if (onSetFlow != null || onMergeWith != null)
            const PopupMenuDivider(),
          const PopupMenuItem<_TxnRowAction>(
            value: _TxnRowAction.delete,
            height: 44,
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Icon(Icons.delete_outline, size: 18),
                ),
                SizedBox(width: 8),
                Text('删除流水…'),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

enum _TxnRowAction { mergeWith, delete, flowExpense, flowIncome, flowExcluded }

/// 菜单里只有三种状态；自动分出的转账、理财等不显示勾选。
FlowKind? _manualFlowOf(Txn txn) => switch (txn.flow) {
  FlowKind.expense => FlowKind.expense,
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  _ => null,
};

String _flowMenuLabel(FlowKind flow) => switch (flow) {
  FlowKind.expense => '支出',
  FlowKind.income => '收入',
  FlowKind.excluded => '不计入',
  _ => flow.name,
};

String _dayLabel(DateTime day) {
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return '${day.month}月${day.day}日 ${weekdays[day.weekday - 1]}';
}

String txnAmountText(Txn txn) {
  final amount = Money(txn.amountCents);
  if (txn.flow == FlowKind.transfer ||
      txn.flow == FlowKind.investmentIn ||
      txn.flow == FlowKind.investmentOut ||
      txn.flow == FlowKind.adjustment ||
      txn.flow == FlowKind.excluded) {
    return '¥ $amount';
  }
  return txn.direction == Direction.inflow ? '+¥ $amount' : '-¥ $amount';
}

Color? txnAmountColor(Txn txn, ColorScheme colors) {
  if (!txn.isEffective) return colors.onSurfaceVariant;
  if (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome) {
    return colors.primary;
  }
  if (txn.flow == FlowKind.transfer ||
      txn.flow == FlowKind.investmentIn ||
      txn.flow == FlowKind.investmentOut ||
      txn.flow == FlowKind.adjustment ||
      txn.flow == FlowKind.excluded) {
    return colors.onSurfaceVariant;
  }
  return null;
}

String txnPlatformLabel(TxnPlatform platform) => switch (platform) {
  TxnPlatform.wechat => '微信',
  TxnPlatform.alipay => '支付宝',
  TxnPlatform.jd => '京东',
  TxnPlatform.meituan => '美团',
  TxnPlatform.douyin => '抖音',
  TxnPlatform.bank => '银行',
  TxnPlatform.manual => '手动',
};

Widget? _platformBadge(Txn txn, ThemeData theme) {
  if (txn.platforms.isEmpty) return null;
  final platforms = txn.platforms.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  final color = txnPlatformColor(platforms.first, theme.colorScheme);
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

Color txnPlatformColor(TxnPlatform platform, ColorScheme colors) =>
    switch (platform) {
      TxnPlatform.wechat => const Color(0xFF07C160),
      TxnPlatform.alipay => const Color(0xFF1677FF),
      TxnPlatform.jd => const Color(0xFFE1251B),
      TxnPlatform.meituan => const Color(0xFFFFB300),
      TxnPlatform.douyin => const Color(0xFF161823),
      TxnPlatform.bank => colors.onSurfaceVariant,
      TxnPlatform.manual => colors.tertiary,
    };

String? _flowLabel(Txn txn) => switch (txn.flow) {
  FlowKind.transfer => '转账',
  FlowKind.investmentIn => '理财赎回',
  FlowKind.investmentOut => '理财申购',
  FlowKind.yieldIncome => '收益',
  FlowKind.adjustment => '余额校准',
  FlowKind.excluded => '不计入',
  FlowKind.income || FlowKind.expense => null,
};

IconData _iconOf(Txn txn) => switch (txn.flow) {
  FlowKind.transfer => Icons.swap_horiz,
  FlowKind.investmentIn || FlowKind.investmentOut => Icons.trending_up,
  FlowKind.yieldIncome => Icons.savings_outlined,
  FlowKind.adjustment => Icons.tune,
  FlowKind.excluded => Icons.remove_circle_outline,
  FlowKind.income || FlowKind.expense =>
    txn.direction == Direction.inflow ? Icons.south_west : Icons.north_east,
};
