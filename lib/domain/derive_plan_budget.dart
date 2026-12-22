import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';
import 'model/plan_budget_lifecycle.dart';

PlanBudgetView derivePlanBudgetView(Evidence evidence) =>
    _derivePlanBudgetView(evidence, asOf: null);

/// 读取某一天当时已经生效的计划树。
///
/// 新决定保留在证据中，晚于这一天的修订、分配、移动和生命周期变化都不会回头
/// 改成这一天的历史。
PlanBudgetView derivePlanBudgetViewOn(Evidence evidence, DateTime day) =>
    _derivePlanBudgetView(evidence, asOf: planBudgetDay(day));

PlanBudgetView _derivePlanBudgetView(
  Evidence evidence, {
  required DateTime? asOf,
}) {
  final nodes = <String, PlanBudgetNode>{};
  for (final op in _orderedTreeOperations(evidence)) {
    if (!_appliesOn(op, asOf)) continue;
    switch (op) {
      case PlanBudgetNodeCreated(:final node):
        nodes[node.id] = node;
      case PlanBudgetNodeRevised(:final node):
        if (nodes.containsKey(node.id)) nodes[node.id] = node;
      case PlanBudgetOwnShareChanged(:final nodeId, :final ownAmountCents):
        final node = nodes[nodeId];
        if (node != null) {
          nodes[nodeId] = _withOwnAmount(node, ownAmountCents);
        }
      case PlanBudgetAllocationsRebalanced(:final parentId, :final children):
        for (final child in children) {
          if (nodes[child.id]?.parentId == parentId) {
            nodes[child.id] = child;
          }
        }
      case PlanBudgetNodeMoved(:final nodeId, :final parentId):
        final node = nodes[nodeId];
        if (node != null) {
          nodes[nodeId] = _withParent(node, parentId);
        }
      case PlanBudgetNodeDeleted(:final nodeId):
        // 永久删除：把节点连同它的整棵子树从计划树里移除。
        final removed = <String>{nodeId};
        var expanded = true;
        while (expanded) {
          expanded = false;
          for (final node in nodes.values.toList(growable: false)) {
            final parentId = node.parentId;
            if (parentId != null &&
                removed.contains(parentId) &&
                removed.add(node.id)) {
              expanded = true;
            }
          }
        }
        nodes.removeWhere((id, _) => removed.contains(id));
      default:
        break;
    }
  }
  return PlanBudgetView(nodes: nodes.values.toList(growable: false));
}

/// 结算时把节点自己与它全部祖先快照成一条路径。
///
/// 路径只记「走过哪些节点」，不记顺序：读侧只需要判断某个节点是否在这条路径上。
/// 之后移动节点不会改写已经发生的结算。
List<String> planSettlementPath(PlanBudgetView tree, String nodeId) {
  final path = <String>[];
  final seen = <String>{};
  PlanBudgetNode? current = tree.byId(nodeId);
  while (current != null && seen.add(current.id)) {
    path.add(current.id);
    final parentId = current.parentId;
    current = parentId == null ? null : tree.byId(parentId);
  }
  return List.unmodifiable(path);
}

List<Op> _orderedTreeOperations(Evidence evidence) {
  final indexed = evidence.decisions.indexed
      .where((entry) => _treeOrderDay(entry.$2) != null)
      .toList(growable: false);
  indexed.sort((left, right) {
    final byDay = _treeOrderDay(left.$2)!.compareTo(_treeOrderDay(right.$2)!);
    return byDay != 0 ? byDay : left.$1.compareTo(right.$1);
  });
  return indexed.map((entry) => entry.$2).toList(growable: false);
}

DateTime? _treeOrderDay(Op op) => switch (op) {
  PlanBudgetNodeCreated() => DateTime.utc(0),
  PlanBudgetNodeDeleted() => DateTime.utc(0),
  PlanBudgetNodeRevised(:final effectiveOn) => planBudgetDay(
    effectiveOn ?? op.recordedAt,
  ),
  PlanBudgetOwnShareChanged(:final effectiveOn) => planBudgetDay(
    effectiveOn ?? op.recordedAt,
  ),
  PlanBudgetAllocationsRebalanced(:final effectiveOn) => planBudgetDay(
    effectiveOn ?? op.recordedAt,
  ),
  PlanBudgetNodeMoved(:final effectiveOn) => planBudgetDay(effectiveOn),
  _ => null,
};

bool _appliesOn(Op op, DateTime? asOf) {
  if (asOf == null) return true;
  final effectiveOn = switch (op) {
    PlanBudgetNodeRevised(:final effectiveOn) => planBudgetDay(
      effectiveOn ?? op.recordedAt,
    ),
    PlanBudgetOwnShareChanged(:final effectiveOn) => planBudgetDay(
      effectiveOn ?? op.recordedAt,
    ),
    PlanBudgetAllocationsRebalanced(:final effectiveOn) => planBudgetDay(
      effectiveOn ?? op.recordedAt,
    ),
    PlanBudgetNodeMoved(:final effectiveOn) => planBudgetDay(effectiveOn),
    PlanBudgetNodeClosed(:final effectiveOn) => planBudgetDay(effectiveOn),
    PlanBudgetNodeReopened(:final effectiveOn) => planBudgetDay(effectiveOn),
    _ => null,
  };
  return effectiveOn == null || !effectiveOn.isAfter(asOf);
}

PlanBudgetNode _withOwnAmount(PlanBudgetNode node, int ownAmountCents) =>
    PlanBudgetNode(
      id: node.id,
      parentId: node.parentId,
      title: node.title,
      direction: node.direction,
      amountCents: node.amountCents,
      ownAmountCents: ownAmountCents,
      period: node.period,
      projection: node.projection,
    );

PlanBudgetNode _withParent(PlanBudgetNode node, String? parentId) =>
    PlanBudgetNode(
      id: node.id,
      parentId: parentId,
      title: node.title,
      direction: node.direction,
      amountCents: node.amountCents,
      ownAmountCents: node.ownAmountCents,
      period: node.period,
      projection: node.projection,
    );

PlanBudgetLifecycleView derivePlanBudgetLifecycleView({
  required Evidence evidence,
  required DateTime day,
}) {
  final date = planBudgetDay(day);
  final closed = <String>{};
  final lifecycleOps = evidence.decisions.indexed
      .where((entry) {
        return entry.$2 is PlanBudgetNodeClosed ||
            entry.$2 is PlanBudgetNodeReopened;
      })
      .toList(growable: false);
  lifecycleOps.sort((left, right) {
    final byDay = _lifecycleDay(left.$2).compareTo(_lifecycleDay(right.$2));
    return byDay != 0 ? byDay : left.$1.compareTo(right.$1);
  });
  for (final indexed in lifecycleOps) {
    final op = indexed.$2;
    final effectiveOn = _lifecycleDay(op);
    if (effectiveOn.isAfter(date)) continue;
    switch (op) {
      case PlanBudgetNodeClosed(:final nodeId):
        closed.add(nodeId);
      case PlanBudgetNodeReopened(:final nodeId):
        closed.remove(nodeId);
      default:
        break;
    }
  }
  return PlanBudgetLifecycleView(closedNodeIds: closed);
}

DateTime _lifecycleDay(Op op) => switch (op) {
  PlanBudgetNodeClosed(:final effectiveOn) => planBudgetDay(effectiveOn),
  PlanBudgetNodeReopened(:final effectiveOn) => planBudgetDay(effectiveOn),
  _ => throw ArgumentError.value(op, 'op', '不是生命周期决定'),
};

PlanBudgetDayView derivePlanBudgetDayView({
  required Evidence evidence,
  required DateTime day,
}) {
  final date = planBudgetDay(day);
  final tree = derivePlanBudgetViewOn(evidence, date);
  final lifecycle = derivePlanBudgetLifecycleView(
    evidence: evidence,
    day: date,
  );
  final ownAmounts = <String, int>{};
  final amounts = <String, int>{};

  int rollup(PlanBudgetNode node) {
    final cached = amounts[node.id];
    if (cached != null) return cached;
    final children = tree.childrenOf(node.id).toList(growable: false);
    final ownAmount = lifecycle.isActive(tree, node.id)
        ? _ownAmountOn(
            node: node,
            ownAmountCents: tree.ownAmountAt(node.id),
            day: date,
            tree: tree,
          )
        : 0;
    ownAmounts[node.id] = ownAmount;
    final amount =
        ownAmount + children.fold<int>(0, (sum, child) => sum + rollup(child));
    amounts[node.id] = amount;
    return amount;
  }

  for (final node in tree.nodes) {
    rollup(node);
  }
  return PlanBudgetDayView(day: date, ownByNode: ownAmounts, byNode: amounts);
}

int _ownAmountOn({
  required PlanBudgetNode node,
  required int ownAmountCents,
  required DateTime day,
  required PlanBudgetView tree,
}) {
  if (!node.period.containsDay(day)) return 0;
  final projection = _resolvedProjection(node, tree);
  return switch (projection) {
    PlanBudgetByDayProjection(:final entries) =>
      entries
          .where((entry) => planBudgetDay(entry.day) == day)
          .fold(0, (sum, entry) => sum + entry.amountCents),
    PlanBudgetStraightLineProjection() => _straightLineAmountOn(
      amountCents: ownAmountCents,
      period: node.period,
      day: day,
    ),
    null => 0,
  };
}

PlanBudgetProjection? _resolvedProjection(
  PlanBudgetNode node,
  PlanBudgetView tree,
) {
  PlanBudgetNode? current = node;
  while (current != null) {
    final projection = current.projection;
    if (projection is PlanBudgetByDayProjection) return projection;
    if (projection is PlanBudgetStraightLineProjection) return projection;
    current = current.parentId == null ? null : tree.byId(current.parentId!);
  }
  return null;
}

int _straightLineAmountOn({
  required int amountCents,
  required PlanBudgetPeriod period,
  required DateTime day,
}) {
  final end = period.end;
  // 没有结束日就没有可平摊的区间：长期计划不把额度摊到具体某一天。
  if (end == null) return 0;
  final days = end.difference(period.start).inDays + 1;
  final index = day.difference(period.start).inDays;
  final base = amountCents ~/ days;
  final remainder = amountCents % days;

  // 余数统一由最后一天承接，保证任何额度都能精确投影回原总额。
  return index == days - 1 ? base + remainder : base;
}
