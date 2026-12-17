// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_funding.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';

/// 一条流水可以归属到的一个计划。
final class TxnPlanCandidate {
  const TxnPlanCandidate({
    required this.nodeId,
    required this.title,
    required this.periodStart,
    required this.periodEnd,
    required this.amountCents,
    required this.settledCents,
  });

  final String nodeId;

  /// 展示用名称；子节点带上祖先，形如「11 月支出 › 餐饮」。
  final String title;
  final DateTime periodStart;
  final DateTime periodEnd;
  final int amountCents;

  /// 计划已结算的金额（含后代节点的结算）。
  final int settledCents;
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
  });

  /// 这条流水所在日期还能归属到的计划。
  final List<TxnPlanCandidate> Function(Txn txn) candidates;

  /// 这条流水已经归属到的计划。
  final List<TxnPlanLink> Function(Txn txn) linksOf;

  /// 占用流水的一部分金额归属到计划；只写结算记录，不写流水、不动余额。
  final Future<void> Function(Txn txn, String nodeId, int amountCents) link;
}

/// 把会话里的统一计划节点包成详情弹层要用的写操作。
TxnPlanLinkActions txnPlanLinkActionsFor(LedgerSession session) =>
    TxnPlanLinkActions(
      candidates: (txn) => txnPlanCandidates(session, txn),
      linksOf: (txn) => txnPlanLinks(session, txn),
      link: (txn, nodeId, amountCents) async {
        final funding = PlanFundingUseCase(session: session);
        final node = session.planBudgetView.byId(nodeId);
        if (node == null) throw ArgumentError('计划不存在');
        if (node.direction == PlanBudgetDirection.inflow) {
          await funding.linkExistingIncome(
            nodeId: nodeId,
            txnId: txn.id,
            amountCents: amountCents,
          );
        } else {
          await funding.linkExistingExpense(
            nodeId: nodeId,
            txnId: txn.id,
            amountCents: amountCents,
          );
        }
      },
    );

/// 方向一致、未封存、期间包含流水日期的计划。
///
/// 预算实际只认落在节点期间里的结算，所以期间外的计划不列出来，
/// 免得选了也看不到效果。
List<TxnPlanCandidate> txnPlanCandidates(LedgerSession session, Txn txn) {
  final direction = switch (txn.flow) {
    FlowKind.income => PlanBudgetDirection.inflow,
    FlowKind.expense => PlanBudgetDirection.outflow,
    _ => null,
  };
  if (direction == null) return const [];
  final expectedTxnDirection = direction == PlanBudgetDirection.inflow
      ? Direction.inflow
      : Direction.outflow;
  if (txn.direction != expectedTxnDirection) return const [];
  return _planCandidates(
    session,
    direction: direction,
    day: planBudgetDay(txn.occurredAt),
  );
}

/// 「记一笔」按收支方向取候选计划。
///
/// 支出对应支出预算，收入对应收入计划；不计入与资金转移没有候选。
List<TxnPlanCandidate> planCandidatesForEntry(
  LedgerSession session, {
  required FlowKind flow,
  required DateTime occurredAt,
}) {
  final direction = switch (flow) {
    FlowKind.income => PlanBudgetDirection.inflow,
    FlowKind.expense => PlanBudgetDirection.outflow,
    _ => null,
  };
  if (direction == null) return const [];
  return _planCandidates(
    session,
    direction: direction,
    day: planBudgetDay(occurredAt),
  );
}

List<TxnPlanCandidate> _planCandidates(
  LedgerSession session, {
  required PlanBudgetDirection direction,
  required DateTime day,
}) {
  final tree = session.planBudgetView;
  final closed = session.planBudgetLifecycleOn(session.now).closedNodeIds;
  final funding = session.planFunding;
  final candidates = <TxnPlanCandidate>[];
  for (final node in tree.nodes) {
    if (node.direction != direction) continue;
    if (closed.contains(node.id)) continue;
    if (!node.period.containsDay(day)) continue;
    final settled = direction == PlanBudgetDirection.inflow
        ? funding.actualReceivedByNode(node.id)
        : funding.actualPaidByNode(node.id);
    candidates.add(
      TxnPlanCandidate(
        nodeId: node.id,
        title: _nodePathLabel(tree, node),
        periodStart: node.period.start,
        periodEnd: node.period.end,
        amountCents: node.amountCents,
        settledCents: settled,
      ),
    );
  }
  return candidates;
}

/// 把一笔流水归属到计划；只写结算记录，不写流水、不动余额。
///
/// 计划方向决定写入哪种结算：收入计划记「已收到」，支出预算记「已支付」。
Future<void> linkTxnToPlan(
  LedgerSession session, {
  required Txn txn,
  required String nodeId,
  required int amountCents,
}) async {
  final node = session.planBudgetView.byId(nodeId);
  if (node == null) throw ArgumentError('计划不存在');
  final funding = PlanFundingUseCase(session: session);
  if (node.direction == PlanBudgetDirection.inflow) {
    await funding.linkExistingIncome(
      nodeId: nodeId,
      txnId: txn.id,
      amountCents: amountCents,
    );
  } else {
    await funding.linkExistingExpense(
      nodeId: nodeId,
      txnId: txn.id,
      amountCents: amountCents,
    );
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

/// 从流水详情选一个计划、填占用金额；只收集选择，不写任何东西。
///
/// 没有可选计划或流水已经全部归属时给出提示并返回 null。
Future<({String nodeId, int amountCents})?> choosePlanForTxn({
  required BuildContext context,
  required Txn txn,
  required TxnPlanLinkActions actions,
}) async {
  final candidates = actions.candidates(txn);
  if (candidates.isEmpty) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('这笔流水所在日期没有可选的计划')));
    return null;
  }
  final alreadyLinked = actions
      .linksOf(txn)
      .fold(0, (sum, link) => sum + link.amountCents);
  final remainingCents = txn.amountCents - alreadyLinked;
  if (remainingCents <= 0) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('这笔流水已全部归属到计划')));
    return null;
  }
  return showDialog<({String nodeId, int amountCents})>(
    context: context,
    builder: (context) =>
        _PickPlanDialog(candidates: candidates, remainingCents: remainingCents),
  );
}

class _PickPlanDialog extends StatefulWidget {
  const _PickPlanDialog({
    required this.candidates,
    required this.remainingCents,
  });

  final List<TxnPlanCandidate> candidates;
  final int remainingCents;

  @override
  State<_PickPlanDialog> createState() => _PickPlanDialogState();
}

class _PickPlanDialogState extends State<_PickPlanDialog> {
  late String _nodeId = widget.candidates.first.nodeId;
  late final TextEditingController _amount = TextEditingController(
    text: (widget.remainingCents / 100).toStringAsFixed(2),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('选计划'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '这笔流水还有 ¥ ${Money(widget.remainingCents)} 没归属到计划',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final candidate in widget.candidates)
                    ListTile(
                      key: ValueKey('txn-plan-link-node:${candidate.nodeId}'),
                      selected: candidate.nodeId == _nodeId,
                      title: Text(candidate.title),
                      subtitle: Text(
                        '${_date(candidate.periodStart)} – '
                        '${_date(candidate.periodEnd)} · '
                        '已结 ¥ ${Money(candidate.settledCents)} / '
                        '额度 ¥ ${Money(candidate.amountCents)}',
                      ),
                      onTap: () => setState(() => _nodeId = candidate.nodeId),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('txn-plan-link-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '归属金额（元）'),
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
          key: const ValueKey('txn-plan-link-confirm'),
          onPressed: () {
            final cents = ((double.tryParse(_amount.text.trim()) ?? 0) * 100)
                .round();
            if (cents <= 0 || cents > widget.remainingCents) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    '金额要在 0 和 ¥ ${Money(widget.remainingCents)} 之间',
                  ),
                ),
              );
              return;
            }
            Navigator.of(context).pop((nodeId: _nodeId, amountCents: cents));
          },
          child: const Text('归属'),
        ),
      ],
    );
  }

  String _date(DateTime value) =>
      '${value.month.toString().padLeft(2, '0')}.'
      '${value.day.toString().padLeft(2, '0')}';
}
