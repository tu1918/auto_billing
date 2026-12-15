import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';

enum PlanBudgetHistoryAction {
  created,
  revised,
  ownShareChanged,
  allocationsRebalanced,
}

/// 某个节点的一次状态变化。快照取自当时已经应用该决定的树。
final class PlanBudgetHistoryEntry {
  const PlanBudgetHistoryEntry({
    required this.operationId,
    required this.recordedAt,
    required this.action,
    required this.node,
  });

  final String operationId;
  final DateTime recordedAt;
  final PlanBudgetHistoryAction action;
  final PlanBudgetNode node;
}

/// 按决定发生的顺序读取一个节点的历史，不另存一份修改表。
List<PlanBudgetHistoryEntry> planBudgetHistory(
  Evidence evidence,
  String targetNodeId,
) {
  final current = <String, PlanBudgetNode>{};
  final history = <PlanBudgetHistoryEntry>[];
  for (final op in evidence.decisions) {
    switch (op) {
      case PlanBudgetNodeCreated(:final node):
        current[node.id] = node;
        if (node.id == targetNodeId) {
          history.add(_entry(op, PlanBudgetHistoryAction.created, node));
        }
      case PlanBudgetNodeRevised(:final node):
        if (!current.containsKey(node.id)) continue;
        current[node.id] = node;
        if (node.id == targetNodeId) {
          history.add(_entry(op, PlanBudgetHistoryAction.revised, node));
        }
      case PlanBudgetOwnShareChanged(:final nodeId, :final ownAmountCents):
        final node = current[nodeId];
        if (node == null) continue;
        final changed = _withOwnAmount(node, ownAmountCents);
        current[nodeId] = changed;
        if (nodeId == targetNodeId) {
          history.add(
            _entry(op, PlanBudgetHistoryAction.ownShareChanged, changed),
          );
        }
      case PlanBudgetAllocationsRebalanced(:final parentId, :final children):
        for (final child in children) {
          if (current[child.id]?.parentId != parentId) continue;
          current[child.id] = child;
          if (child.id == targetNodeId) {
            history.add(
              _entry(op, PlanBudgetHistoryAction.allocationsRebalanced, child),
            );
          }
        }
      default:
        break;
    }
  }
  return history;
}

PlanBudgetHistoryEntry _entry(
  Op op,
  PlanBudgetHistoryAction action,
  PlanBudgetNode node,
) => PlanBudgetHistoryEntry(
  operationId: op.id,
  recordedAt: op.recordedAt,
  action: action,
  node: node,
);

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
