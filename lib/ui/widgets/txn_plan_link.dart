// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_funding.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/plan_recurrence_schedule.dart';

/// 一条流水可以归属到的一个计划。
///
/// 预算规则的期次就是各期预算（含下一期），也能在选计划里挑；周期事件
/// （detail）的期次只用于核销，不在这里出现。
final class TxnPlanCandidate {
  const TxnPlanCandidate({
    required this.nodeId,
    required this.title,
    required this.periodStart,
    required this.periodEnd,
    required this.amountCents,
    required this.settledCents,
    required this.direction,
    this.isIncomeGoal = false,
  });

  final String nodeId;

  /// 展示用名称；子节点带上祖先，形如「11 月支出 › 餐饮」。
  final String title;
  final DateTime periodStart;

  /// 最后一天；空 = 不设结束日（长期计划）。
  final DateTime? periodEnd;
  final int amountCents;

  /// 计划已结算的金额（含后代节点的结算）。
  final int settledCents;
  final PlanBudgetDirection direction;

  /// 收入目标：流入方向的预算型根节点（不是攒钱计划）。
  final bool isIncomeGoal;

  /// 选择器里展示的类型标签。
  String get kindLabel => isIncomeGoal
      ? '收入目标'
      : direction == PlanBudgetDirection.inflow
      ? '收入计划'
      : '支出预算';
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

/// 这条流水核销到的待核销物料：周期期次、待收待还或一次性明细。
final class TxnWriteOffMark {
  const TxnWriteOffMark({
    required this.nodeId,
    required this.title,
    required this.amountCents,
    required this.periodStart,
    required this.periodEnd,
  });

  final String nodeId;
  final String title;
  final int amountCents;
  final DateTime periodStart;
  final DateTime? periodEnd;

  /// 核销标记：期次名 + 发生日，比如「宠物医保 · 12.20」。
  String get label {
    final end = periodEnd;
    final period = end == null || end == periodStart
        ? _shortPlanDate(periodStart)
        : '${_shortPlanDate(periodStart)}–${_shortPlanDate(end)}';
    return '$title · $period';
  }
}

/// 流水详情里「选计划」的写操作与查询。调用方已经绑定好当前会话。
final class TxnPlanLinkActions {
  const TxnPlanLinkActions({
    required this.candidates,
    required this.linksOf,
    required this.link,
    required this.replaceLinks,
    required this.writeOffsOf,
    this.prepareCandidates,
  });

  /// 打开选计划弹层前先做的事：把预算规则下一期的期次补齐物化。
  final Future<void> Function()? prepareCandidates;

  /// 这条流水还能归属到的有效计划。
  final List<TxnPlanCandidate> Function(Txn txn) candidates;

  /// 这条流水已经归属到的计划。
  final List<TxnPlanLink> Function(Txn txn) linksOf;

  /// 占用流水的一部分金额归属到计划；只写结算记录，不写流水、不动余额。
  final Future<void> Function(Txn txn, String nodeId, int amountCents) link;

  /// 更换或取消整笔流水当前的计划归属。[nodeId] 为空表示全部取消。
  final Future<void> Function(Txn txn, String? nodeId, int amountCents)
  replaceLinks;

  /// 这条流水核销到的待核销物料（周期期次 / 待收待还 / 一次性明细）。
  final List<TxnWriteOffMark> Function(Txn txn) writeOffsOf;
}

/// 把会话里的统一计划节点包成详情弹层要用的写操作。
TxnPlanLinkActions txnPlanLinkActionsFor(LedgerSession session) =>
    TxnPlanLinkActions(
      prepareCandidates: () => ensureNextBudgetOccurrences(session),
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
      writeOffsOf: (txn) => txnWriteOffMarks(session, txn),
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
  final candidates = _planCandidates(session);
  if (flow != FlowKind.income) return candidates;
  // 收入记账时把收入目标排在前面，方便直接归属到目标。
  return [
    ...candidates.where((candidate) => candidate.isIncomeGoal),
    ...candidates.where((candidate) => !candidate.isIncomeGoal),
  ];
}

List<TxnPlanCandidate> _planCandidates(LedgerSession session) {
  final tree = session.planBudgetView;
  final closed = session.planBudgetLifecycleOn(session.now).closedNodeIds;
  final funding = session.planFunding;
  final projectionQueries = session.projectionQueries;
  // 周期事件（detail）物化出来的期次只用于核销，不进关联计划；预算规则的
  // 期次就是各期预算（含下一期），照常列出来。
  final occurrenceNodeIds = <String>{
    for (final entry in session.planRecurrences.occurrences.entries)
      if (session.planRecurrences.byId(entry.key)?.defaults.usage !=
          PlanUsage.budget)
        for (final occurrence in entry.value) occurrence.nodeId,
  };
  final candidates = <TxnPlanCandidate>[];
  for (final node in tree.nodes) {
    if (closed.contains(node.id)) continue;
    if (occurrenceNodeIds.contains(node.id)) continue;
    final policy = session.planSemantics.of(node.id);
    final savingPolicy =
        policy != null &&
        (policy.savingPlan ||
            policy.usage == PlanUsage.goal ||
            policy.periodicSaveCents != null ||
            policy.goalTargetCents != null ||
            policy.servesBudgetId != null);
    final isIncomeGoal =
        node.direction == PlanBudgetDirection.inflow &&
        node.parentId == null &&
        !savingPolicy &&
        (policy?.usage ?? PlanUsage.budget) == PlanUsage.budget;
    final net = funding.netSettledByNode(node.id);
    final received = projectionQueries.effectiveReceivedCentsOf(node.id);
    final paid = projectionQueries.effectivePaidCentsOf(node.id);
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
        isIncomeGoal: isIncomeGoal,
      ),
    );
  }
  candidates.sort((left, right) {
    final byStart = left.periodStart.compareTo(right.periodStart);
    if (byStart != 0) return byStart;
    final byEnd = _comparePlanEnd(left.periodEnd, right.periodEnd);
    if (byEnd != 0) return byEnd;
    final byTitle = left.title.compareTo(right.title);
    if (byTitle != 0) return byTitle;
    return left.nodeId.compareTo(right.nodeId);
  });
  return candidates;
}

/// 「选计划」可以选下一期的预算：先把每条预算规则下一期的期次补齐物化。
///
/// 预算规则创建时只物化到当前期；下一期要选了才有。物化按 key 去重，重
/// 复调用不会重复生成。
Future<void> ensureNextBudgetOccurrences(LedgerSession session) async {
  final today = planBudgetDay(session.now);
  for (final rule in session.planRecurrences.activeRules) {
    if (rule.defaults.usage != PlanUsage.budget) continue;
    final next = nextPlanRecurrenceStart(rule, today);
    if (next == null) continue;
    await PlanRecurrenceUseCase(session: session).materialize(
      MaterializePlanRecurrence(ruleId: rule.id, throughDay: next),
    );
  }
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

/// 这条流水归属到的计划（同一计划分几笔结算会合并）。
///
/// 核销到周期期次 / 待收待还这类待核销物料时，归属展示它挂靠的上级计划
/// （预算 / 收入计划）；期次本身只算核销标记，不进「关联的计划」。
List<TxnPlanLink> txnPlanLinks(LedgerSession session, Txn txn) {
  final tree = session.planBudgetView;
  final byNode = <String, int>{};
  for (final settlement in session.planFunding.settlements) {
    if (settlement.ledgerTxnId != txn.id) continue;
    final ownerId = _attributablePlanId(session, tree, settlement.nodeId);
    if (ownerId == null) continue;
    byNode.update(
      ownerId,
      (value) => value + settlement.amountCents,
      ifAbsent: () => settlement.amountCents,
    );
  }
  // 攒钱计划「攒一笔」生成的调拨流水挂在该攒钱计划的存入明细上：
  // 流水详情里也要显示它归属的计划。
  for (final record in session.planSavingLedger.all) {
    final goalId = record.goalId;
    if (record.ledgerTxnId != txn.id) continue;
    if (tree.byId(goalId) == null) continue;
    byNode.update(
      goalId,
      (value) => value + record.amountCents,
      ifAbsent: () => record.amountCents,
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

/// 这条流水核销到的待核销物料：周期期次、待收待还和一次性明细。
List<TxnWriteOffMark> txnWriteOffMarks(LedgerSession session, Txn txn) {
  final tree = session.planBudgetView;
  final byNode = <String, int>{};
  for (final settlement in session.planFunding.settlements) {
    if (settlement.ledgerTxnId != txn.id) continue;
    if (!_isEmptyWriteOffNode(session, settlement.nodeId)) continue;
    byNode.update(
      settlement.nodeId,
      (value) => value + settlement.amountCents,
      ifAbsent: () => settlement.amountCents,
    );
  }
  final marks = <TxnWriteOffMark>[];
  for (final entry in byNode.entries) {
    final node = tree.byId(entry.key);
    if (node == null) continue;
    marks.add(
      TxnWriteOffMark(
        nodeId: node.id,
        title: node.title,
        amountCents: entry.value,
        periodStart: node.period.start,
        periodEnd: node.period.end,
      ),
    );
  }
  marks.sort((a, b) => a.periodStart.compareTo(b.periodStart));
  return marks;
}

/// 待核销物料：一笔待收 / 待支出（含周期期次）或待收待还。
bool _isEmptyWriteOffNode(LedgerSession session, String nodeId) {
  final usage = session.planSemantics.of(nodeId)?.usage;
  return usage == PlanUsage.detail || usage == PlanUsage.due;
}

/// 归属展示用的计划节点：预算 / 子计划 / 攒钱目标就是它自己，待核销物料取
/// 最近的上级计划；没挂在任何计划下面的待核销物料返回空。
String? _attributablePlanId(
  LedgerSession session,
  PlanBudgetView tree,
  String nodeId,
) {
  var cursor = tree.byId(nodeId);
  final seen = <String>{};
  while (cursor != null && seen.add(cursor.id)) {
    if (!_isEmptyWriteOffNode(session, cursor.id)) return cursor.id;
    final parentId = cursor.parentId;
    cursor = parentId == null ? null : tree.byId(parentId);
  }
  return null;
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
  final txnsById = {for (final txn in session.view.txnsOf()) txn.id: txn};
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

  await ensureNextBudgetOccurrences(session);
  if (!context.mounted) return null;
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
            Text('这里只写归属关系，不新增流水，也不改动真实账目。', style: theme.textTheme.bodySmall),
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
                        '${candidate.kindLabel} · '
                        '${_planPeriodText(candidate.periodStart, candidate.periodEnd)} · '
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

String _shortPlanDate(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}.'
    '${value.day.toString().padLeft(2, '0')}';

String _planPeriodText(DateTime start, DateTime? end) => end == null
    ? '${_shortPlanDate(start)} 起'
    : '${_shortPlanDate(start)} – ${_shortPlanDate(end)}';

int _comparePlanEnd(DateTime? left, DateTime? right) {
  if (left == null && right == null) return 0;
  if (left == null) return 1;
  if (right == null) return -1;
  return left.compareTo(right);
}
