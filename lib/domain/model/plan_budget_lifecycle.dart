import 'plan_budget.dart';

/// 某个日期之前已经生效的关闭决定。
///
/// 关闭保留节点、子项和历史；节点及后代只是从该日起不再形成计划。
final class PlanBudgetLifecycleView {
  PlanBudgetLifecycleView({required Iterable<String> closedNodeIds})
    : closedNodeIds = Set.unmodifiable(closedNodeIds);

  final Set<String> closedNodeIds;

  bool isActive(PlanBudgetView tree, String nodeId) {
    PlanBudgetNode? current = tree.byId(nodeId);
    while (current != null) {
      if (closedNodeIds.contains(current.id)) return false;
      current = current.parentId == null ? null : tree.byId(current.parentId!);
    }
    return tree.byId(nodeId) != null;
  }
}
