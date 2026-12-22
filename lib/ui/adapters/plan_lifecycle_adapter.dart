import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../domain/model/plan_budget.dart';

/// 计划节点的生命周期动作（页面共用）：删除、重新启用与封存。
///
/// - 删除：把节点连同子树从计划树移除（`PlanBudgetNodeDeleted`），列表里不再出现；
/// - 重新启用：把封存中的节点及子树恢复为仍在形成计划；
/// - 封存：保留节点与历史，只是不再形成计划。
DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

Future<void> deletePlanNode({
  required LedgerSession session,
  required String nodeId,
}) => PlanBudgetUseCase(session: session)
    .deleteTree(SealPlanBudget(nodeId: nodeId, effectiveOn: _day(session.now)));

Future<void> reopenPlanNode({
  required LedgerSession session,
  required String nodeId,
}) => PlanBudgetUseCase(
  session: session,
).reopenTree(ReopenPlanBudget(nodeId: nodeId, effectiveOn: _day(session.now)));
