import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';

PlanBudgetView derivePlanBudgetView(Evidence evidence) => PlanBudgetView(
  nodes: [
    for (final op in evidence.decisions)
      if (op is PlanBudgetNodeCreated) op.node,
  ],
);

PlanBudgetDayView derivePlanBudgetDayView({
  required Evidence evidence,
  required DateTime day,
}) {
  final tree = derivePlanBudgetView(evidence);
  final date = planBudgetDay(day);
  final amounts = <String, int>{};

  int rollup(PlanBudgetNode node) {
    final cached = amounts[node.id];
    if (cached != null) return cached;
    final children = tree.childrenOf(node.id).toList(growable: false);
    final amount = children.isEmpty
        ? _ownAmountOn(node: node, day: date, tree: tree)
        : children.fold(0, (sum, child) => sum + rollup(child));
    amounts[node.id] = amount;
    return amount;
  }

  for (final node in tree.nodes) {
    rollup(node);
  }
  return PlanBudgetDayView(day: date, byNode: amounts);
}

int _ownAmountOn({
  required PlanBudgetNode node,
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
      node: node,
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
  required PlanBudgetNode node,
  required DateTime day,
}) {
  final days = node.period.end.difference(node.period.start).inDays + 1;
  final index = day.difference(node.period.start).inDays;
  final base = node.amountCents ~/ days;
  final remainder = node.amountCents % days;

  // 余数统一由最后一天承接，保证任何额度都能精确投影回原总额。
  return index == days - 1 ? base + remainder : base;
}
