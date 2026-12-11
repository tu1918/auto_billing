import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/theme/theme_tokens.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import 'source_badge.dart';
import 'txn_edit_sheets.dart';
import 'txn_visuals.dart';
import './ledger_list_tile.dart';
import 'ledger_dropdown.dart';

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
class TxnDaySection extends StatefulWidget {
  const TxnDaySection({
    super.key,
    required this.day,
    required this.txns,
    required this.accountNames,
    this.showAccountName = true,
    this.includeTransfersInTotals = false,
    this.basis = StatsBasis.economic,
    this.mergeGroups = const {},
    this.pathGroups = const {},
    this.transferGroups = const {},
    this.refundPairs = const {},
    this.highlightIds = const {},
    this.currentTxnId,
    this.currentRowKey,
    this.reconcileDraggableIds = const {},
    this.onReconcileDrop,
    this.onReconcileDragStart,
    this.onReconcileDragUpdate,
    this.onReconcileDragEnd,
    this.onTxnTap,
    this.onMergeTap,
    this.onPathTap,
    this.onSetFlow,
    this.onMergeWith,
    this.rowActions,
    this.batchMode = false,
    this.selectedTxnIds = const {},
    this.onBatchSelect,
  });

  final DateTime day;
  final List<Txn> txns;
  final Map<String, String> accountNames;

  /// 账户详情页里所有流水都属于同一个账户，不再重复显示账户名。
  final bool showAccountName;

  /// 账户详情页里资金转移计入这个账户自己的收支合计；账本合计不计。
  final bool includeTransfersInTotals;

  /// 账本合计的统计口径；账户详情固定按现金流，不受这个字段影响。
  final StatsBasis basis;

  /// 每个候选流水 id → 整组候选（含自己）。空表示没有疑似同一笔。
  final Map<String, List<Txn>> mergeGroups;

  /// 每个路径候选流水 id → 整组候选路径。
  final Map<String, List<List<String>>> pathGroups;

  /// 每个已配对流水 id → 它所属的转账组；两侧齐全时折叠成一行。
  /// 点这一行打开详情看双方，不在列表里展开第二条流水。
  final Map<String, TransferGroup> transferGroups;

  /// 微信转账退款对：原支出 id → [原支出 id, 退款到账 id]。两条都显示时折叠。
  final Map<String, List<String>> refundPairs;

  /// 导入对账时临时高亮的流水 id；退出对账后为空。
  final Set<String> highlightIds;

  /// 对账模式下正在处理的那一条，高亮更强。
  final String? currentTxnId;

  /// 当前行的定位 key；对账跳转时把这一行吸顶。
  final GlobalKey? currentRowKey;

  /// 对账模式下可长按拖动的待对账行。
  final Set<String> reconcileDraggableIds;
  final void Function(String draggedId, String targetId)? onReconcileDrop;
  final void Function(String draggedId)? onReconcileDragStart;
  final void Function(Offset globalPosition)? onReconcileDragUpdate;
  final VoidCallback? onReconcileDragEnd;

  /// 点一行流水时交给调用方查看详情；为空时行不可点。
  /// 资金转移行整行可点，交给调用方打开转出侧的详情（详情里显示双方）。
  final void Function(Txn txn)? onTxnTap;

  /// 点「疑似同一笔」时把整组候选交给调用方。
  final void Function(List<Txn> candidates)? onMergeTap;

  /// 点「路径待确认」时把整组候选路径交给调用方。
  final void Function(List<List<String>> candidatePaths)? onPathTap;

  /// 行内「修改状态」菜单选中后回调；为空时不显示状态项。
  final void Function(Txn txn, FlowKind flow)? onSetFlow;

  /// 行内「与其他流水合并…」选中后回调；为空时不显示合并项。
  final void Function(Txn txn)? onMergeWith;

  /// 行内直接操作：点 icon 改类型、点金额改金额、长按待收/周期/删除。
  /// 为空时退回纯展示与单击进详情。
  final TxnRowActions? rowActions;

  final bool batchMode;
  final Set<String> selectedTxnIds;
  final void Function(String txnId)? onBatchSelect;

  @override
  State<TxnDaySection> createState() => _TxnDaySectionState();
}

class _TxnDaySectionState extends State<TxnDaySection> {
  bool _expanded = true;

  @override
  void didUpdateWidget(TxnDaySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 去对账落到这一天时强制展开，否则高亮会被折叠藏起来。
    if (widget.highlightIds.isNotEmpty && oldWidget.highlightIds.isEmpty) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final txns = widget.txns;
    final income = txns.fold<int>(
      0,
      (sum, txn) =>
          sum +
          (widget.includeTransfersInTotals
              ? (txn.countsAsAccountIncome ? txn.amountCents : 0)
              : txn.countedIncomeCentsUnder(widget.basis)),
    );
    final expense = txns.fold<int>(
      0,
      (sum, txn) =>
          sum +
          (widget.includeTransfersInTotals
              ? (txn.countsAsAccountExpense ? txn.amountCents : 0)
              : txn.countedExpenseCentsUnder(widget.basis)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DayHeader(
          day: widget.day,
          income: income,
          expense: expense,
          expanded: _expanded,
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: _expanded
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    children: [
                      for (final entry in displayTxnEntries(
                        txns,
                        widget.transferGroups,
                        refundPairs: widget.refundPairs,
                      ))
                        switch (entry) {
                          TxnSingleEntry(:final txn) => _buildTxnRow(
                            context,
                            widget,
                            txn,
                          ),
                          TxnGroupEntry(:final group, :final members) =>
                            _TransferGroupTile(
                              group: group,
                              members: members,
                              accountNames: widget.accountNames,
                              highlighted: group.txnIds.any(
                                widget.highlightIds.contains,
                              ),
                              onTxnTap: widget.onTxnTap,
                              onSetFlow: widget.onSetFlow,
                              onMergeWith: widget.onMergeWith,
                              rowActions: widget.rowActions,
                            ),
                          TxnRefundEntry(:final original, :final refund) =>
                            _RefundGroupTile(
                              original: original,
                              refund: refund,
                              accountNames: widget.accountNames,
                              showAccountName: widget.showAccountName,
                              onTxnTap: widget.onTxnTap,
                              rowActions: widget.rowActions,
                            ),
                        },
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

Widget _buildTxnRow(BuildContext context, TxnDaySection widget, Txn txn) {
  final group = widget.transferGroups[txn.id];
  final tile = _TxnTile(
    txn: txn,
    accountName: widget.showAccountName
        ? widget.accountNames[txn.accountId]
        : null,
    highlighted: widget.highlightIds.contains(txn.id),
    current: txn.id == widget.currentTxnId,
    mergeCandidates: widget.mergeGroups[txn.id] ?? const [],
    pathCandidates: widget.pathGroups[txn.id] ?? const [],
    onTxnTap: widget.onTxnTap,
    onMergeTap: widget.onMergeTap,
    onPathTap: widget.onPathTap,
    onSetFlow: widget.onSetFlow,
    onMergeWith: widget.onMergeWith,
    rowActions: widget.rowActions,
    group: group,
    batchMode: widget.batchMode,
    selected: widget.selectedTxnIds.contains(txn.id),
    onBatchSelect: widget.onBatchSelect,
  );

  Widget marked(Widget child) =>
      widget.currentRowKey != null && widget.currentTxnId == txn.id
      ? KeyedSubtree(key: widget.currentRowKey, child: child)
      : child;
  final draggable = widget.reconcileDraggableIds.contains(txn.id);
  final dropEnabled = widget.onReconcileDrop != null;
  if (!draggable && !dropEnabled) return marked(tile);

  Widget body = tile;
  if (draggable) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    body = LongPressDraggable<String>(
      data: txn.id,
      onDragStarted: () => widget.onReconcileDragStart?.call(txn.id),
      onDragUpdate: widget.onReconcileDragUpdate == null
          ? null
          : (details) => widget.onReconcileDragUpdate!(details.globalPosition),
      onDragEnd: (_) => widget.onReconcileDragEnd?.call(),
      onDraggableCanceled: (_, _) => widget.onReconcileDragEnd?.call(),
      childWhenDragging: Opacity(opacity: 0.25, child: tile),
      feedback: Material(
        elevation: 10,
        color: colors.surface,
        borderRadius: context.ledgerShapes.chipRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    txn.displayTitle.isEmpty ? '这笔流水' : txn.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Text(txnAmountText(txn)),
              ],
            ),
          ),
        ),
      ),
      child: tile,
    );
  }

  if (!dropEnabled) return marked(body);

  return marked(
    DragTarget<String>(
      onWillAcceptWithDetails: (details) =>
          widget.onReconcileDrop != null &&
          details.data != txn.id &&
          widget.reconcileDraggableIds.contains(details.data),
      onAcceptWithDetails: (details) =>
          widget.onReconcileDrop?.call(details.data, txn.id),
      builder: (context, candidates, rejected) {
        return Stack(
          children: [
            body,
            if (candidates.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.primary
                        .withValues(alpha: 0.12),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// 日期头：左边一枚日期戳锚住这一天，右边是当日收支。
/// 戳的左沿与流水行的左侧栏线对齐，栏线在两天之间断开。
class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.day,
    required this.income,
    required this.expense,
    required this.expanded,
    required this.onTap,
  });

  final DateTime day;
  final int income;
  final int expense;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final totalStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: context.ledgerType(11.5),
      color: colors.onSurfaceVariant,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return InkWell(
      key: ValueKey('txn-day-header-${day.year}-${day.month}-${day.day}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 10, 6),
        child: Row(
          children: [
            _DayStamp(day: day),
            const SizedBox(width: 10),
            Text(
              _weekdayLabel(day),
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: context.ledgerType(12.5),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: colors.onSurface,
              ),
            ),
            const Spacer(),
            if (income > 0)
              Text(
                '收入 ¥ ${Money(income)}',
                style: totalStyle?.copyWith(color: colors.primary),
              ),
            if (income > 0 && expense > 0) const SizedBox(width: 8),
            if (expense > 0) Text('支出 ¥ ${Money(expense)}', style: totalStyle),
            if (income == 0 && expense == 0)
              Text('无收支，仅转账、理财或校准', style: totalStyle),
            const SizedBox(width: 2),
            Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// 账簿式的日期戳：描边方框里只放日号，与流水行的图标同宽同高。
class _DayStamp extends StatelessWidget {
  const _DayStamp({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(
          color: colors.primary.withValues(alpha: 0.45),
          width: 1.2,
        ),
        borderRadius: context.ledgerShapes.circular(9),
      ),
      child: Text(
        '${day.day}',
        // headlineMedium 的 -1 字距是为 34 号标题设的；带到这里，两位日号会
        // 被挤在一起，末位字距还会把整组数字推得偏右。日期戳只放一个数，
        // 用比例数字即可，不必为对齐金额保留等宽数字。
        style: ledgerMoneyStyle(
          context,
          size: 15,
          color: colors.primary,
        ).copyWith(height: 1, letterSpacing: 0, fontFeatures: const []),
      ),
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

/// 微信转账退还/过期：原支出与反向流入折叠成一行，展开仍是两条可点流水。
final class TxnRefundEntry extends TxnDisplayEntry {
  const TxnRefundEntry(this.original, this.refund);

  final Txn original;
  final Txn refund;
}

/// 把已配对的转账腿收成一组；只有组内所有腿都在当前列表里才折叠，
/// 跨天或被筛选掉一侧时仍按单条显示。退款对同理：两条都在才折叠。
List<TxnDisplayEntry> displayTxnEntries(
  List<Txn> txns,
  Map<String, TransferGroup> transferGroups, {
  Map<String, List<String>> refundPairs = const {},
}) {
  final byId = {for (final txn in txns) txn.id: txn};
  final shown = <String>{};
  final entries = <TxnDisplayEntry>[];
  for (final txn in txns) {
    if (shown.contains(txn.id)) continue;
    final pair = refundPairs[txn.id];
    if (pair != null && pair.length == 2) {
      final original = byId[pair[0]];
      final refund = byId[pair[1]];
      if (original != null && refund != null) {
        shown.addAll(pair);
        entries.add(TxnRefundEntry(original, refund));
        continue;
      }
    }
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

/// 按「转出端 → 中间腿 → 转入端」排列，列表标题与详情里的路径共用一个方向。
List<Txn> orderTransferMembers(TransferGroup group, List<Txn> members) {
  final fromId = group.fromAccountId;
  final toId = group.toAccountId;
  int rank(Txn txn) {
    if (txn.accountId == fromId && txn.direction == Direction.outflow) {
      return 0;
    }
    if (txn.accountId == toId && txn.direction == Direction.inflow) {
      return 2;
    }
    return 1;
  }

  return [...members]..sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : a.occurredAt.compareTo(b.occurredAt);
  });
}

/// 一笔资金转移在列表里只占一行：显示「账户 A → 账户 B」与金额，
/// 点开详情看双方，避免两条腿被读成两笔可分别修改的流水。
class _TransferGroupTile extends StatelessWidget {
  const _TransferGroupTile({
    required this.group,
    required this.members,
    required this.accountNames,
    this.highlighted = false,
    this.onTxnTap,
    this.onSetFlow,
    this.onMergeWith,
    this.rowActions,
  });

  final TransferGroup group;
  final List<Txn> members;
  final Map<String, String> accountNames;
  final bool highlighted;
  final void Function(Txn txn)? onTxnTap;
  final void Function(Txn txn, FlowKind flow)? onSetFlow;
  final void Function(Txn txn)? onMergeWith;
  final TxnRowActions? rowActions;

  String _nameOf(Txn txn) =>
      accountNames[txn.accountId] ?? txn.accountId.replaceFirst('acct:', '');

  String? _nameOfId(String? accountId) => accountId == null
      ? null
      : accountNames[accountId] ?? accountId.replaceFirst('acct:', '');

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
    final from =
        _nameOfId(group.fromAccountId) ?? (out == null ? null : _nameOf(out));
    final to =
        _nameOfId(group.toAccountId) ??
        (incoming == null ? null : _nameOf(incoming));
    final title = from != null && to != null ? '$from → $to' : '资金转移';
    final amount = (out ?? members.first).amountCents;
    final anchor = orderTransferMembers(group, members).first;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 8, 2),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: colors.primary.withValues(alpha: 0.45),
            width: 1.5,
          ),
        ),
      ),
      child: LedgerListTile(
        kind: ThemeComponentKind.txnRow,
        styleKind: ThemeComponentKind.txnRow,
        key: ObjectKey(group.id),
        tileColor: highlighted ? colors.primary.withValues(alpha: 0.09) : null,
        onTap: onTxnTap == null ? null : () => onTxnTap!(anchor),
        onLongPressAt: rowActions == null
            ? null
            : (position) => showTxnRowActionMenu(
                context,
                txn: anchor,
                actions: rowActions!,
                group: group,
                globalPosition: position,
              ),
        dense: true,
        visualDensity: VisualDensity.compact,
        minVerticalPadding: 6,
        contentPadding: const EdgeInsets.only(left: 10, right: 6),
        horizontalTitleGap: 10,
        minLeadingWidth: 34,
        leading: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: context.ledgerShapes.circular(10),
          ),
          child: Icon(
            Icons.swap_horiz,
            size: 18,
            color: colors.onSurfaceVariant,
          ),
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: context.ledgerType(14),
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          '资金转移',
          maxLines: 1,
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: context.ledgerType(11.5),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '¥ ${Money(amount)}',
              style: ledgerMoneyStyle(
                context,
                size: 15,
                color: colors.onSurfaceVariant,
                weight: FontWeight.w600,
              ),
            ),
            if (onSetFlow != null || onMergeWith != null)
              _TxnRowMenu(
                txn: anchor,
                onSetFlow: onSetFlow,
                onMergeWith: onMergeWith,
              ),
          ],
        ),
      ),
    );
  }
}

/// 一笔微信转账退还/过期：收起时一行，展开看到原支出与退款到账两条。
class _RefundGroupTile extends StatefulWidget {
  const _RefundGroupTile({
    required this.original,
    required this.refund,
    required this.accountNames,
    required this.showAccountName,
    this.onTxnTap,
    this.rowActions,
  });

  final Txn original;
  final Txn refund;
  final Map<String, String> accountNames;
  final bool showAccountName;
  final void Function(Txn txn)? onTxnTap;
  final TxnRowActions? rowActions;

  @override
  State<_RefundGroupTile> createState() => _RefundGroupTileState();
}

class _RefundGroupTileState extends State<_RefundGroupTile> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accountName = widget.showAccountName
        ? widget.accountNames[widget.original.accountId]
        : null;
    final isWechatTransfer =
        widget.original.description.contains('微信转账') ||
        widget.refund.description.contains('微信转账');
    final title = isWechatTransfer
        ? '微信转账 · 已退还'
        : '${widget.original.displayTitle} · 已退款';
    final note = isWechatTransfer
        ? '对方未领取，款项已原路退回'
        : widget.refund.description.trim().isEmpty
        ? '款项已退回原账户'
        : widget.refund.description.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: context.ledgerShapes.chipRadius,
        child: Column(
          children: [
            InkWell(
              borderRadius: context.ledgerShapes.chipRadius,
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Icon(Icons.replay_rounded, size: 18, color: colors.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleSmall),
                          Text(
                            note,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: context.ledgerType(11.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '¥${Money(widget.original.amountCents)}',
                      style: ledgerMoneyStyle(
                        context,
                        size: 14,
                        color: theme.textTheme.bodySmall?.color,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded)
              Padding(
                padding: const EdgeInsets.only(left: 12, right: 4, bottom: 6),
                child: Column(
                  children: [
                    _TxnTile(
                      txn: widget.original,
                      accountName: accountName,
                      onTxnTap: widget.onTxnTap,
                      rowActions: widget.rowActions,
                    ),
                    _TxnTile(
                      txn: widget.refund,
                      accountName: accountName,
                      onTxnTap: widget.onTxnTap,
                      rowActions: widget.rowActions,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TxnTile extends StatelessWidget {
  const _TxnTile({
    required this.txn,
    required this.accountName,
    this.highlighted = false,
    this.current = false,
    this.mergeCandidates = const [],
    this.pathCandidates = const [],
    this.onTxnTap,
    this.onMergeTap,
    this.onPathTap,
    this.onSetFlow,
    this.onMergeWith,
    this.rowActions,
    this.group,
    this.batchMode = false,
    this.selected = false,
    this.onBatchSelect,
  });

  final Txn txn;
  final String? accountName;

  /// 导入对账时临时高亮这一行。
  final bool highlighted;
  final bool current;
  final List<Txn> mergeCandidates;
  final List<List<String>> pathCandidates;
  final void Function(Txn txn)? onTxnTap;
  final void Function(List<Txn> candidates)? onMergeTap;
  final void Function(List<List<String>> candidatePaths)? onPathTap;
  final void Function(Txn txn, FlowKind flow)? onSetFlow;
  final void Function(Txn txn)? onMergeWith;
  final TxnRowActions? rowActions;

  /// 这笔流水所属的资金转移组；长按删除 / 周期事件要用。
  final TransferGroup? group;
  final bool batchMode;
  final bool selected;
  final void Function(String txnId)? onBatchSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final counterparty = txn.counterparty.trim();
    final description = txn.description.trim();

    /// 混合列表里，资金转移端点腿的金额符号属于这笔流水自己的账户。
    /// 用账户名当标题、把对方写进副标题，避免读成「对方账户的收入 / 支出」。
    final subject = txn.statFlow == null ? null : accountName?.trim();
    final displayTitle = txn.displayTitle;
    final title = subject != null && subject.isNotEmpty
        ? subject
        : displayTitle.isNotEmpty
        ? displayTitle
        : '无对方信息';

    final flow = _flowLabel(txn);
    final platforms = txn.platforms.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final platformLabel = platforms.isEmpty
        ? null
        : platforms.map(txnPlatformLabel).join('+');
    // 记录方式（来源）与平台标签重复时去掉：手动流水前面已经有「手动」，
    // 副标题末尾再写「手动记账」是同一信息。
    final platformLabels = {
      for (final platform in platforms) txnPlatformLabel(platform),
    };
    final visibleSources = txn.sources
        .where(
          (source) => !platformLabels.any(
            (label) => sourceLabel(source).startsWith(label),
          ),
        )
        .toSet();
    final sources = sourcesLabel(visibleSources);
    final details = [
      _timeLabel(txn.occurredAt),
      if (subject != null && subject.isNotEmpty)
        '${txn.direction == Direction.inflow ? '来自' : '转给'} '
            '${counterparty.isEmpty ? '未提供' : counterparty}'
      else ...[
        if (counterparty.isNotEmpty && description.isNotEmpty) description,
        ?accountName,
      ],
      if (subject != null &&
          subject.isNotEmpty &&
          description.isNotEmpty &&
          description != '资金转移')
        description,
      ?flow,
      if (txn.categoryPath != null && txn.categoryPath!.isNotEmpty)
        txn.categoryPath!,
      if (sources.isNotEmpty) sources,
      if (txn.status == TxnStatus.pending) '待对方确认',
      if (txn.isRefunded) '已退款',
      if (txn.isClosed) '已关闭',
    ];

    final amountColor = txnAmountColor(txn, colors);
    // 不要给副标题挂 Tooltip：移动端 Tooltip 靠长按触发，会吃掉这一行的
    // 长按操作（待收 / 周期事件 / 删除），并在时间、账户文字下面弹出一条
    // 与副标题重复的来源说明。完整来源在详情页里列。
    final subtitleText = Text(
      details.join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        fontSize: context.ledgerType(11.5),
      ),
    );
    final meta = Row(
      children: [
        if (platformLabel != null) ...[
          Text(
            platformLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: context.ledgerType(10.5),
              color: txnPlatformColor(
                platforms.first,
                colors,
                context.ledgerBrands,
              ),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(child: subtitleText),
      ],
    );
    final chips = [
      if (txn.isAccountUnread)
        Chip(
          key: ValueKey('txn-unread-${txn.id}'),
          label: const Text('未读'),
          avatar: const Icon(Icons.mark_email_unread_outlined, size: 16),
          labelStyle: theme.textTheme.labelSmall,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
      if (txn.advanceRole != AdvanceRole.none)
        Chip(
          key: ValueKey('txn-advance-${txn.id}'),
          label: Text(
            txn.advanceRole == AdvanceRole.origin
                ? [
                    '${advanceRoleLabel(txn.advanceRole, txn.advanceKind)} · '
                        '${advanceStateLabel(txn.advanceKind, txn.advanceState)}',
                    if (txn.personalExpenseCents > 0)
                      '个人承担 ¥ ${Money(txn.personalExpenseCents)}',
                  ].join(' · ')
                : advanceRoleLabel(txn.advanceRole, txn.advanceKind),
          ),
          avatar: Icon(
            txn.advanceRole == AdvanceRole.settlement
                ? Icons.assignment_turned_in_outlined
                : Icons.request_quote_outlined,
            size: 16,
          ),
          labelStyle: theme.textTheme.labelSmall,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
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
        ? meta
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              meta,
              const SizedBox(height: 2),
              Wrap(spacing: 6, children: chips),
            ],
          );
    return Container(
      key: highlighted ? ValueKey('txn-reveal-${txn.id}') : null,
      margin: const EdgeInsets.fromLTRB(16, 0, 8, 2),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: current
                ? colors.primary
                : colors.primary.withValues(alpha: 0.45),
            width: current ? 3 : 1.5,
          ),
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey('txn-row-${txn.id}'),
        child: LedgerListTile(
          kind: ThemeComponentKind.txnRow,
          styleKind: ThemeComponentKind.txnRow,
          onTap: batchMode
              ? (onBatchSelect == null ? null : () => onBatchSelect!(txn.id))
              : (onTxnTap == null ? null : () => onTxnTap!(txn)),
          onLongPressAt: batchMode || rowActions == null
              ? null
              : (position) => showTxnRowActionMenu(
                  context,
                  txn: txn,
                  actions: rowActions!,
                  group: group,
                  globalPosition: position,
                ),
          tileColor: current
              ? colors.primaryContainer.withValues(alpha: 0.22)
              : highlighted
              ? colors.primary.withValues(alpha: 0.09)
              : null,
          dense: true,
          visualDensity: VisualDensity.compact,
          minVerticalPadding: 6,
          contentPadding: const EdgeInsets.only(left: 10, right: 4),
          horizontalTitleGap: 10,
          minLeadingWidth: 34,
          leading: batchMode
              ? Checkbox(
                  key: ValueKey('txn-batch-select-${txn.id}'),
                  value: selected,
                  onChanged: onBatchSelect == null
                      ? null
                      : (_) => onBatchSelect!(txn.id),
                )
              : _TxnLeadingIcon(
                  txn: txn,
                  iconColor: amountColor ?? colors.onSurface,
                  onTap: rowActions == null
                      ? null
                      : () => rowActions!.classify(txn),
                  badges: _rowBadges(context),
                ),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: context.ledgerType(14),
              fontWeight: FontWeight.w500,
              color: txn.isEffective
                  ? colors.onSurface
                  : colors.onSurfaceVariant,
            ),
          ),
          subtitle: subtitle,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                key: ValueKey('txn-tap-amount-${txn.id}'),
                onTap: rowActions == null
                    ? null
                    : () => rowActions!.editAmount(txn),
                borderRadius: context.ledgerShapes.smallRadius,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Text(
                    txnAmountText(txn),
                    style:
                        ledgerMoneyStyle(
                          context,
                          size: 15,
                          color: amountColor,
                          weight: FontWeight.w600,
                        ).copyWith(
                          decoration: txn.isEffective
                              ? null
                              : TextDecoration.lineThrough,
                        ),
                  ),
                ),
              ),
              // 改类型已挪到点主 icon；这里只保留合并等次要入口。
              if (onMergeWith != null)
                _TxnRowMenu(
                  txn: txn,
                  onSetFlow: onSetFlow,
                  onMergeWith: onMergeWith,
                  flows: false,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 主 icon 下横排的副 icon：垫付与周期事件。
  List<Widget> _rowBadges(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final badges = <Widget>[];
    if (txn.advanceId != null) {
      final payable =
          txn.advanceKind == AdvanceKind.debt || txn.flow == FlowKind.income;
      badges.add(
        _TxnIconBadge(
          key: ValueKey('txn-badge-advance-${txn.id}'),
          icon: payable
              ? Icons.assignment_return_outlined
              : Icons.call_received_outlined,
          color: colors.tertiary,
          tooltip: payable ? '待还' : '待收',
        ),
      );
    }
    if (txnHasRecurringRule(txn, rowActions)) {
      badges.add(
        _TxnIconBadge(
          key: ValueKey('txn-badge-recurring-${txn.id}'),
          icon: Icons.event_repeat_outlined,
          color: colors.secondary,
          tooltip: '周期事件',
        ),
      );
    }
    return badges;
  }
}

/// 主 icon（可点改类型）+ 下方横排的副 icon 徽标。
class _TxnLeadingIcon extends StatelessWidget {
  const _TxnLeadingIcon({
    required this.txn,
    required this.iconColor,
    required this.onTap,
    required this.badges,
  });

  final Txn txn;
  final Color iconColor;
  final VoidCallback? onTap;
  final List<Widget> badges;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: context.ledgerShapes.circular(10),
      ),
      child: Icon(txnIconOf(txn), size: 18, color: iconColor),
    );
    final tappable = onTap == null
        ? icon
        : Semantics(
            button: true,
            label: '修改类型',
            child: InkWell(
              key: ValueKey('txn-tap-icon-${txn.id}'),
              onTap: onTap,
              borderRadius: context.ledgerShapes.circular(10),
              child: icon,
            ),
          );
    if (badges.isEmpty) return tappable;
    // 副 icon 横排挂在主 icon 下沿，像详情页图标角落的编辑徽标。
    return SizedBox(
      width: 34,
      height: 34,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: tappable),
          Positioned(
            left: 0,
            bottom: -4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface.withValues(alpha: 0.85),
                borderRadius: context.ledgerShapes.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: Row(mainAxisSize: MainAxisSize.min, children: badges),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 详情页大 icon 上那枚小编辑徽标的同款：深色圆底 + 白色细图标。
class _TxnIconBadge extends StatelessWidget {
  const _TxnIconBadge({
    super.key,
    required this.icon,
    required this.color,
    required this.tooltip,
  });

  final IconData icon;
  final Color color;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: colors.surface, width: 1.2),
        ),
        child: Icon(icon, size: 6.5, color: colors.onPrimary),
      ),
    );
  }
}

/// 行尾的三点菜单。普通流水只保留合并入口（改类型走点 icon、长按走操作单）；
/// 资金转移行仍以这里修改状态，以转出侧为操作对象。
class _TxnRowMenu extends StatelessWidget {
  const _TxnRowMenu({
    required this.txn,
    this.onSetFlow,
    this.onMergeWith,
    this.flows = true,
  });

  final Txn txn;
  final void Function(Txn txn, FlowKind flow)? onSetFlow;
  final void Function(Txn txn)? onMergeWith;
  final bool flows;

  @override
  Widget build(BuildContext context) {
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

    return LedgerPopupMenu<_TxnRowAction>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert, size: 16),
      iconSize: 16,
      padding: EdgeInsets.zero,
      onSelected: (action) {
        switch (action) {
          case _TxnRowAction.flowExpense:
            onSetFlow?.call(txn, FlowKind.expense);
          case _TxnRowAction.flowIncome:
            onSetFlow?.call(txn, FlowKind.income);
          case _TxnRowAction.flowExcluded:
            onSetFlow?.call(txn, FlowKind.excluded);
          case _TxnRowAction.flowTransfer:
            onSetFlow?.call(txn, FlowKind.transfer);
          case _TxnRowAction.mergeWith:
            onMergeWith?.call(txn);
        }
      },
      itemBuilder: (context) => [
        if (flows && onSetFlow != null) ...[
          const PopupMenuItem<_TxnRowAction>(
            enabled: false,
            height: 36,
            child: Text('修改状态'),
          ),
          flowItem(FlowKind.expense, _TxnRowAction.flowExpense),
          flowItem(FlowKind.income, _TxnRowAction.flowIncome),
          flowItem(FlowKind.excluded, _TxnRowAction.flowExcluded),
          flowItem(FlowKind.transfer, _TxnRowAction.flowTransfer),
        ],
        if (flows && onSetFlow != null && onMergeWith != null)
          const PopupMenuDivider(),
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
      ],
    );
  }
}

enum _TxnRowAction {
  mergeWith,
  flowExpense,
  flowIncome,
  flowExcluded,
  flowTransfer,
}

/// 菜单里的手动状态；理财申赎等仍由自动分类给出，不显示勾选。
FlowKind? _manualFlowOf(Txn txn) => switch (txn.flow) {
  FlowKind.expense => FlowKind.expense,
  FlowKind.income || FlowKind.yieldIncome => FlowKind.income,
  FlowKind.excluded => FlowKind.excluded,
  FlowKind.transfer => FlowKind.transfer,
  _ => null,
};

String _flowMenuLabel(FlowKind flow) => switch (flow) {
  FlowKind.expense => '支出',
  FlowKind.income => '收入',
  FlowKind.excluded => '不计入',
  FlowKind.transfer => '资金转移',
  _ => flow.name,
};

String _weekdayLabel(DateTime day) {
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return weekdays[day.weekday - 1];
}

String _timeLabel(DateTime at) {
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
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

Color txnPlatformColor(
  TxnPlatform platform,
  ColorScheme colors,
  LedgerBrandColors brands,
) => switch (platform) {
  TxnPlatform.wechat => brands.wechat,
  TxnPlatform.alipay => brands.alipay,
  TxnPlatform.jd => brands.jd,
  TxnPlatform.meituan => brands.meituan,
  TxnPlatform.douyin => brands.douyin,
  TxnPlatform.bank => colors.onSurfaceVariant,
  TxnPlatform.manual => colors.tertiary,
};

String? _flowLabel(Txn txn) => switch (txn.flow) {
  FlowKind.transfer => switch (txn.statFlow) {
    FlowKind.expense => '资金转移（支出）',
    FlowKind.income => '资金转移（收入）',
    _ => '资金转移',
  },
  FlowKind.investmentIn => '理财赎回',
  FlowKind.investmentOut => '理财申购',
  FlowKind.yieldIncome => '收益',
  FlowKind.adjustment => '余额校准',
  FlowKind.excluded => '不计入',
  FlowKind.income || FlowKind.expense => null,
};
