// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_funding.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/plan_recurrence_schedule.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_modal_sheet.dart';

/// 一条流水可以归属到的一个计划。
final class TxnPlanCandidate {
  const TxnPlanCandidate({
    required this.nodeId,
    required this.title,
    required this.periodStart,
    required this.periodEnd,
    required this.amountCents,
    required this.settledCents,
    required this.direction,
    this.recurrenceRuleId,
  });

  final String nodeId;

  /// 展示用名称；子节点带上祖先，形如「11 月支出 › 餐饮」。
  final String title;
  final DateTime periodStart;
  final DateTime periodEnd;
  final int amountCents;

  /// 计划已结算的金额（含后代节点的结算）。
  final int settledCents;
  final PlanBudgetDirection direction;

  /// 由周期规则生成的期次带规则 id；一次性计划为空。
  final String? recurrenceRuleId;

  bool get isRecurring => recurrenceRuleId != null;
}

/// 这条流水已经归属到的计划及占用金额。
final class TxnPlanLink {
  const TxnPlanLink({
    required this.nodeId,
    required this.title,
    required this.amountCents,
  });

  final String nodeId;
  final String title;
  final int amountCents;
}

/// 流水详情里「选计划」的写操作与查询。调用方已经绑定好当前会话。
final class TxnPlanLinkActions {
  const TxnPlanLinkActions({
    required this.candidates,
    required this.linksOf,
    required this.link,
    required this.replaceLinks,
  });

  /// 这条流水还能归属到的有效计划。
  final List<TxnPlanCandidate> Function(Txn txn) candidates;

  /// 这条流水已经归属到的计划。
  final List<TxnPlanLink> Function(Txn txn) linksOf;

  /// 占用流水的一部分金额归属到计划；只写结算记录，不写流水、不动余额。
  final Future<void> Function(Txn txn, String nodeId, int amountCents) link;

  /// 更换或取消整笔流水当前的计划归属。[nodeId] 为空表示全部取消。
  final Future<void> Function(Txn txn, String? nodeId, int amountCents)
  replaceLinks;
}

/// 把会话里的统一计划节点包成详情弹层要用的写操作。
TxnPlanLinkActions txnPlanLinkActionsFor(LedgerSession session) =>
    TxnPlanLinkActions(
      candidates: (txn) => txnPlanCandidates(session, txn),
      linksOf: (txn) => txnPlanLinks(session, txn),
      link: (txn, nodeId, amountCents) async {
        final funding = PlanFundingUseCase(session: session);
        if (session.planBudgetView.byId(nodeId) == null) {
          throw ArgumentError('计划不存在');
        }
        if (txn.flow == FlowKind.income) {
          await funding.linkExistingIncome(
            nodeId: nodeId,
            txnId: txn.id,
            amountCents: amountCents,
          );
        } else if (txn.flow == FlowKind.expense) {
          await funding.linkExistingExpense(
            nodeId: nodeId,
            txnId: txn.id,
            amountCents: amountCents,
          );
        } else {
          throw ArgumentError('这笔流水不能关联计划');
        }
      },
      replaceLinks: (txn, nodeId, amountCents) async {
        await PlanFundingUseCase(session: session).setExistingTxnPlan(
          txnId: txn.id,
          nodeId: nodeId,
          amountCents: amountCents,
        );
      },
    );

/// 所有未封存的计划。
///
/// 不按方向或日期筛计划：补录、提前结算和跨方向占用都可以直接选任意有效计划。
List<TxnPlanCandidate> txnPlanCandidates(LedgerSession session, Txn txn) {
  if (!_isLinkableTxn(txn)) return const [];
  return _planCandidates(session);
}

/// 「记一笔」取候选计划。
///
/// 真实收支可选任意有效计划；不计入与资金转移没有候选。
List<TxnPlanCandidate> planCandidatesForEntry(
  LedgerSession session, {
  required FlowKind flow,
  required DateTime occurredAt,
}) {
  if (flow != FlowKind.income && flow != FlowKind.expense) return const [];
  return _planCandidates(session);
}

/// 记一笔下拉面板的周期计划分页。
///
/// 「下一月」由周期规则计算，因而尚未物化的下一期也能在松手时按需生成；
/// 用户已经看过更远区间时，那些已物化期次仍会正常显示。
final class EntryPlanPaging {
  const EntryPlanPaging({required this.nextMonth, required this.loadMonth});

  final DateTime? Function(FlowKind flow, DateTime afterMonth) nextMonth;
  final Future<List<TxnPlanCandidate>> Function(
    FlowKind flow,
    DateTime occurredAt,
    DateTime month,
  )
  loadMonth;
}

EntryPlanPaging entryPlanPagingFor(LedgerSession session) => EntryPlanPaging(
  nextMonth: (flow, afterMonth) =>
      nextRecurringPlanMonth(session, flow: flow, afterMonth: afterMonth),
  loadMonth: (flow, occurredAt, month) async {
    final through = DateTime(month.year, month.month + 1, 0);
    await PlanRecurrenceUseCase(session: session)
        .materializeAllThrough(through);
    return planCandidatesForEntry(session, flow: flow, occurredAt: occurredAt);
  },
);

DateTime? nextRecurringPlanMonth(
  LedgerSession session, {
  required FlowKind flow,
  required DateTime afterMonth,
}) {
  if (flow != FlowKind.income && flow != FlowKind.expense) return null;
  final monthEnd = DateTime(afterMonth.year, afterMonth.month + 1, 0);
  final recurrence = session.planRecurrences;
  DateTime? next;
  for (final rule in recurrence.current.values) {
    final start = nextPlanRecurrenceStart(rule, monthEnd);
    if (start == null) continue;
    final stoppedOn = recurrence.stoppedOn[rule.id];
    if (stoppedOn != null && !stoppedOn.isAfter(start)) continue;
    final month = DateTime(start.year, start.month);
    if (next == null || month.isBefore(next)) next = month;
  }
  return next;
}

List<TxnPlanCandidate> _planCandidates(LedgerSession session) {
  final tree = session.planBudgetView;
  final closed = session.planBudgetLifecycleOn(session.now).closedNodeIds;
  final funding = session.planFunding;
  final recurrenceByNode = <String, String>{
    for (final entry in session.planRecurrences.occurrences.entries)
      for (final occurrence in entry.value) occurrence.nodeId: entry.key,
  };
  final candidates = <TxnPlanCandidate>[];
  for (final node in tree.nodes) {
    if (closed.contains(node.id)) continue;
    final net = funding.netSettledByNode(node.id);
    final received = funding.actualReceivedByNode(node.id);
    final paid = funding.actualPaidByNode(node.id);
    final amount = node.direction == PlanBudgetDirection.inflow
        ? node.amountCents - (net < 0 ? net : 0)
        : node.amountCents + received;
    final settled = node.direction == PlanBudgetDirection.inflow
        ? (net > 0 ? net : 0)
        : paid;
    candidates.add(
      TxnPlanCandidate(
        nodeId: node.id,
        title: _nodePathLabel(tree, node),
        periodStart: node.period.start,
        periodEnd: node.period.end,
        amountCents: amount,
        settledCents: settled,
        direction: node.direction,
        recurrenceRuleId: recurrenceByNode[node.id],
      ),
    );
  }
  candidates.sort((left, right) {
    final byStart = left.periodStart.compareTo(right.periodStart);
    if (byStart != 0) return byStart;
    final byEnd = left.periodEnd.compareTo(right.periodEnd);
    if (byEnd != 0) return byEnd;
    final byTitle = left.title.compareTo(right.title);
    if (byTitle != 0) return byTitle;
    return left.nodeId.compareTo(right.nodeId);
  });
  return candidates;
}

/// 把一笔流水归属到计划；只写结算记录，不写流水、不动余额。
///
/// 结算类型跟着流水方向走；目标计划方向任意，用来表达占用或扩充预算。
Future<void> linkTxnToPlan(
  LedgerSession session, {
  required Txn txn,
  required String nodeId,
  required int amountCents,
}) async {
  final node = session.planBudgetView.byId(nodeId);
  if (node == null) throw ArgumentError('计划不存在');
  final funding = PlanFundingUseCase(session: session);
  if (txn.flow == FlowKind.income) {
    await funding.linkExistingIncome(
      nodeId: nodeId,
      txnId: txn.id,
      amountCents: amountCents,
    );
  } else if (txn.flow == FlowKind.expense) {
    await funding.linkExistingExpense(
      nodeId: nodeId,
      txnId: txn.id,
      amountCents: amountCents,
    );
  } else {
    throw ArgumentError('这笔流水不能关联计划');
  }
}

/// 这条流水已经归属到的计划（同一计划分几笔结算会合并）。
List<TxnPlanLink> txnPlanLinks(LedgerSession session, Txn txn) {
  final tree = session.planBudgetView;
  final byNode = <String, int>{};
  for (final settlement in session.planFunding.settlements) {
    if (settlement.ledgerTxnId != txn.id) continue;
    byNode.update(
      settlement.nodeId,
      (value) => value + settlement.amountCents,
      ifAbsent: () => settlement.amountCents,
    );
  }
  return [
    for (final entry in byNode.entries)
      TxnPlanLink(
        nodeId: entry.key,
        title: tree.byId(entry.key)?.title ?? '已删除的计划',
        amountCents: entry.value,
      ),
  ];
}

/// 给多笔流水选择同一个计划，并批量写入归属。
///
/// 已归属的金额不会重复计算：每笔流水只把尚未归属的余额关联到目标计划。
/// 取消或没有可执行的关联时返回 null；保存成功返回实际关联的笔数。
Future<int?> linkSelectedTxnsToPlan({
  required BuildContext context,
  required LedgerSession session,
  required Iterable<String> txnIds,
}) async {
  final ids = txnIds.toSet();
  final txnsById = {for (final txn in session.view.txns) txn.id: txn};
  final selected = <Txn>[];
  for (final id in ids) {
    final txn = txnsById[id];
    if (txn != null) selected.add(txn);
  }
  if (selected.length != ids.length) {
    _showPlanLinkMessage(context, '部分流水已不存在，请重新选择');
    return null;
  }

  final remainingById = <String, int>{};
  for (final txn in selected) {
    final linked = txnPlanLinks(
      session,
      txn,
    ).fold(0, (sum, item) => sum + item.amountCents);
    final remaining = txn.amountCents - linked;
    if (remaining > 0) remainingById[txn.id] = remaining;
  }
  if (remainingById.isEmpty) {
    _showPlanLinkMessage(context, '所选流水已全部归属到计划');
    return null;
  }

  final pending = [
    for (final txn in selected)
      if (remainingById.containsKey(txn.id)) txn,
  ];
  if (pending.any((txn) => !_isLinkableTxn(txn))) {
    _showPlanLinkMessage(context, '只能批量关联收入和支出流水');
    return null;
  }

  final candidates = txnPlanCandidates(session, pending.first);
  if (candidates.isEmpty) {
    _showPlanLinkMessage(context, '没有可关联的计划');
    return null;
  }

  final totalRemainingCents = remainingById.values.fold(
    0,
    (sum, value) => sum + value,
  );
  final nodeId = await showDialog<String>(
    context: context,
    builder: (context) => _PickBatchPlanDialog(
      candidates: candidates,
      transactionCount: remainingById.length,
      totalRemainingCents: totalRemainingCents,
    ),
  );
  if (nodeId == null) return null;
  if (!context.mounted) return null;

  return PlanFundingUseCase(session: session)
      .linkExistingTransactions(nodeId: nodeId, txnIds: remainingById.keys);
}

bool _isLinkableTxn(Txn txn) =>
    (txn.flow == FlowKind.income && txn.direction == Direction.inflow) ||
    (txn.flow == FlowKind.expense && txn.direction == Direction.outflow);

void _showPlanLinkMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String _nodePathLabel(PlanBudgetView tree, PlanBudgetNode node) {
  final names = <String>[node.title];
  final seen = <String>{node.id};
  var parentId = node.parentId;
  while (parentId != null && seen.add(parentId)) {
    final parent = tree.byId(parentId);
    if (parent == null) break;
    names.insert(0, parent.title);
    parentId = parent.parentId;
  }
  return names.join(' › ');
}

typedef _PlanLinkChoice = ({
  String? nodeId,
  int amountCents,
  bool replaceExisting,
});

/// 从流水详情选一个计划、填占用金额；只收集选择，不写任何东西。
Future<({String? nodeId, int amountCents, bool replaceExisting})?>
choosePlanForTxn({
  required BuildContext context,
  required Txn txn,
  required TxnPlanLinkActions actions,
}) async {
  final candidates = actions.candidates(txn);
  final links = actions.linksOf(txn);
  if (candidates.isEmpty && links.isEmpty) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('这笔流水所在日期没有可选的计划')));
    return null;
  }
  return showLedgerModalBottomSheet<_PlanLinkChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _PickPlanSheet(
      candidates: candidates,
      links: links,
      txnAmountCents: txn.amountCents,
    ),
  );
}

class _PickBatchPlanDialog extends StatefulWidget {
  const _PickBatchPlanDialog({
    required this.candidates,
    required this.transactionCount,
    required this.totalRemainingCents,
  });

  final List<TxnPlanCandidate> candidates;
  final int transactionCount;
  final int totalRemainingCents;

  @override
  State<_PickBatchPlanDialog> createState() => _PickBatchPlanDialogState();
}

class _PickBatchPlanDialogState extends State<_PickBatchPlanDialog> {
  late String _nodeId = widget.candidates.first.nodeId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('关联到计划'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '将 ${widget.transactionCount} 笔流水尚未归属的金额'
              '（共 ¥ ${Money(widget.totalRemainingCents)}）分别全额关联到同一计划。',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 6),
            Text('这里只写归属关系，不新增流水，也不改变账户余额。', style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final candidate in widget.candidates)
                    ListTile(
                      key: ValueKey(
                        'txn-batch-plan-link-node:${candidate.nodeId}',
                      ),
                      selected: candidate.nodeId == _nodeId,
                      title: Text(candidate.title),
                      subtitle: Text(
                        '${_planDirectionLabel(candidate.direction)} · '
                        '${_shortPlanDate(candidate.periodStart)} – '
                        '${_shortPlanDate(candidate.periodEnd)} · '
                        '已结 ¥ ${Money(candidate.settledCents)} / '
                        '额度 ¥ ${Money(candidate.amountCents)}',
                      ),
                      onTap: () => setState(() => _nodeId = candidate.nodeId),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey('txn-batch-plan-link-confirm'),
          onPressed: () => Navigator.of(context).pop(_nodeId),
          child: Text('关联 ${widget.transactionCount} 笔'),
        ),
      ],
    );
  }
}

enum _PlanLinkEditMode { add, replace }

class _PickPlanSheet extends StatefulWidget {
  const _PickPlanSheet({
    required this.candidates,
    required this.links,
    required this.txnAmountCents,
  });

  final List<TxnPlanCandidate> candidates;
  final List<TxnPlanLink> links;
  final int txnAmountCents;

  @override
  State<_PickPlanSheet> createState() => _PickPlanSheetState();
}

class _PickPlanSheetState extends State<_PickPlanSheet> {
  late final int _existingTotalCents = widget.links.fold(
    0,
    (sum, link) => sum + link.amountCents,
  );
  int get _remainingCents {
    final remaining = widget.txnAmountCents - _existingTotalCents;
    return remaining > 0 ? remaining : 0;
  }

  bool get _hasExisting => widget.links.isNotEmpty;
  late _PlanLinkEditMode _mode = _hasExisting
      ? _PlanLinkEditMode.replace
      : _PlanLinkEditMode.add;
  late String? _nodeId = _initialNodeId;

  String? get _initialNodeId {
    if (_hasExisting && widget.links.length == 1) {
      final currentId = widget.links.single.nodeId;
      if (widget.candidates.any((candidate) => candidate.nodeId == currentId)) {
        return currentId;
      }
    }
    return widget.candidates.firstOrNull?.nodeId;
  }

  late final TextEditingController _amount = TextEditingController(
    text: _initialAmountText,
  );
  String? _error;

  int get _maximumCents => _mode == _PlanLinkEditMode.replace
      ? widget.txnAmountCents
      : _remainingCents;

  String get _initialAmountText {
    final cents = _hasExisting && _mode == _PlanLinkEditMode.replace
        ? _existingTotalCents
        : _remainingCents;
    return (cents / 100).toStringAsFixed(2);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final replacing = _mode == _PlanLinkEditMode.replace && _hasExisting;
    return LedgerModalSheet(
      title: '关联计划',
      subtitle: replacing ? '更换当前计划归属' : '选择计划并填写归属金额',
      maxHeightFactor: 0.88,
      scrollable: false,
      contentPadding: EdgeInsets.zero,
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          const Spacer(),
          FilledButton(
            key: const ValueKey('txn-plan-link-confirm'),
            onPressed: widget.candidates.isEmpty ? null : _confirm,
            child: Text(
              replacing
                  ? '保存计划'
                  : _hasExisting
                  ? '追加归属'
                  : '关联计划',
            ),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasExisting)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '当前：${_existingSummary()}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('txn-plan-link-clear'),
                    onPressed: _clear,
                    child: const Text('取消关联'),
                  ),
                ],
              ),
            ),
          if (_hasExisting && _remainingCents > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: SegmentedButton<_PlanLinkEditMode>(
                segments: const [
                  ButtonSegment(
                    value: _PlanLinkEditMode.replace,
                    label: Text('更换计划'),
                    icon: Icon(Icons.swap_horiz_rounded),
                  ),
                  ButtonSegment(
                    value: _PlanLinkEditMode.add,
                    label: Text('再关联一个'),
                    icon: Icon(Icons.add_link_rounded),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (selection) {
                  setState(() {
                    _mode = selection.single;
                    _error = null;
                    _amount.text = _initialAmountText;
                  });
                },
              ),
            ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
              itemCount: widget.candidates.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (context, index) {
                final candidate = widget.candidates[index];
                final selected = candidate.nodeId == _nodeId;
                return ListTile(
                  key: ValueKey('txn-plan-link-node:${candidate.nodeId}'),
                  selected: selected,
                  shape: RoundedRectangleBorder(
                    borderRadius: context.ledgerShapes.circular(14),
                  ),
                  leading: Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                  ),
                  title: Text(candidate.title),
                  subtitle: Text(
                    '${_planDirectionLabel(candidate.direction)} · '
                    '${_shortPlanDate(candidate.periodStart)} – '
                    '${_shortPlanDate(candidate.periodEnd)}\n'
                    '已结 ¥ ${Money(candidate.settledCents)} / '
                    '额度 ¥ ${Money(candidate.amountCents)}',
                  ),
                  onTap: () => setState(() {
                    _nodeId = candidate.nodeId;
                    _error = null;
                  }),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: TextField(
              key: const ValueKey('txn-plan-link-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: replacing ? '更换后的归属金额（元）' : '归属金额（元）',
                errorText: _error,
                helperText: '最多 ¥ ${Money(_maximumCents)}',
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _existingSummary() {
    if (widget.links.length == 1) {
      final link = widget.links.single;
      return '${link.title} · ¥ ${Money(link.amountCents)}';
    }
    return '${widget.links.length} 个计划 · ¥ ${Money(_existingTotalCents)}';
  }

  void _clear() {
    Navigator.of(context)
        .pop((nodeId: null, amountCents: 0, replaceExisting: true));
  }

  void _confirm() {
    final cents = Money.tryParse(_amount.text)?.cents ?? 0;
    if (cents <= 0 || cents > _maximumCents) {
      setState(() {
        _error = '金额要在 0 和 ¥ ${Money(_maximumCents)} 之间';
      });
      return;
    }
    Navigator.of(context).pop((
      nodeId: _nodeId!,
      amountCents: cents,
      replaceExisting: _mode == _PlanLinkEditMode.replace && _hasExisting,
    ));
  }
}

String _shortPlanDate(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}.'
    '${value.day.toString().padLeft(2, '0')}';

String _planDirectionLabel(PlanBudgetDirection direction) =>
    direction == PlanBudgetDirection.inflow ? '收入计划' : '支出预算';
