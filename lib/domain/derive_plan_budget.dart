import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';

PlanBudgetView derivePlanBudgetView(Evidence evidence) {
  final nodes = <String, PlanBudgetNode>{};
  for (final op in evidence.decisions) {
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
      default:
        break;
    }
  }
  return PlanBudgetView(nodes: nodes.values.toList(growable: false));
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

PlanBudgetDayView derivePlanBudgetDayView({
  required Evidence evidence,
  required DateTime day,
}) {
  final tree = derivePlanBudgetView(evidence);
  final date = planBudgetDay(day);
  final ownAmounts = <String, int>{};
  final amounts = <String, int>{};

  int rollup(PlanBudgetNode node) {
    final cached = amounts[node.id];
    if (cached != null) return cached;
    final children = tree.childrenOf(node.id).toList(growable: false);
    final ownAmount = _ownAmountOn(
      node: node,
      ownAmountCents: tree.ownAmountAt(node.id),
      day: date,
      tree: tree,
    );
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
  final days = period.end.difference(period.start).inDays + 1;
  final index = day.difference(period.start).inDays;
  final base = amountCents ~/ days;
  final remainder = amountCents % days;

  // 余数统一由最后一天承接，保证任何额度都能精确投影回原总额。
  return index == days - 1 ? base + remainder : base;
}
