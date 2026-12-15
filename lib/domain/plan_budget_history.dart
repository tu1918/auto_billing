import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';

enum PlanBudgetHistoryAction {
  created,
  revised,
  ownShareChanged,
  allocationsRebalanced,
  closed,
  reopened,
  moved,
}

/// 某个节点的一次状态变化。快照取自当时已经应用该决定的树。
final class PlanBudgetHistoryEntry {
  const PlanBudgetHistoryEntry({
    required this.operationId,
    required this.recordedAt,
    required this.effectiveOn,
    required this.action,
    required this.node,
  });

  final String operationId;
  final DateTime recordedAt;
  final DateTime effectiveOn;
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
          history.add(
            _entry(
              op,
              PlanBudgetHistoryAction.created,
              node,
              effectiveOn: node.period.start,
            ),
          );
        }
      case PlanBudgetNodeRevised(:final node, :final effectiveOn):
        if (!current.containsKey(node.id)) continue;
        current[node.id] = node;
        if (node.id == targetNodeId) {
          history.add(
            _entry(
              op,
              PlanBudgetHistoryAction.revised,
              node,
              effectiveOn: effectiveOn ?? op.recordedAt,
            ),
          );
        }
      case PlanBudgetOwnShareChanged(
        :final nodeId,
        :final ownAmountCents,
        :final effectiveOn,
      ):
        final node = current[nodeId];
        if (node == null) continue;
        final changed = _withOwnAmount(node, ownAmountCents);
        current[nodeId] = changed;
        if (nodeId == targetNodeId) {
          history.add(
            _entry(
              op,
              PlanBudgetHistoryAction.ownShareChanged,
              changed,
              effectiveOn: effectiveOn ?? op.recordedAt,
            ),
          );
        }
      case PlanBudgetAllocationsRebalanced(
        :final parentId,
        :final children,
        :final effectiveOn,
      ):
        for (final child in children) {
          if (current[child.id]?.parentId != parentId) continue;
          current[child.id] = child;
          if (child.id == targetNodeId) {
            history.add(
              _entry(
                op,
                PlanBudgetHistoryAction.allocationsRebalanced,
                child,
                effectiveOn: effectiveOn ?? op.recordedAt,
              ),
            );
          }
        }
      case PlanBudgetNodeClosed(:final nodeId, :final effectiveOn):
        final node = current[nodeId];
        if (node != null && nodeId == targetNodeId) {
          history.add(
            _entry(
              op,
              PlanBudgetHistoryAction.closed,
              node,
              effectiveOn: effectiveOn,
            ),
          );
        }
      case PlanBudgetNodeReopened(:final nodeId, :final effectiveOn):
        final node = current[nodeId];
        if (node != null && nodeId == targetNodeId) {
          history.add(
            _entry(
              op,
              PlanBudgetHistoryAction.reopened,
              node,
              effectiveOn: effectiveOn,
            ),
          );
        }
      case PlanBudgetNodeMoved(
        :final nodeId,
        :final parentId,
        :final effectiveOn,
      ):
        final node = current[nodeId];
        if (node == null) continue;
        final moved = _withParent(node, parentId);
        current[nodeId] = moved;
        if (nodeId == targetNodeId) {
          history.add(
            _entry(
              op,
              PlanBudgetHistoryAction.moved,
              moved,
              effectiveOn: effectiveOn,
            ),
          );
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
  PlanBudgetNode node, {
  required DateTime effectiveOn,
}) => PlanBudgetHistoryEntry(
  operationId: op.id,
  recordedAt: op.recordedAt,
  effectiveOn: planBudgetDay(effectiveOn),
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
