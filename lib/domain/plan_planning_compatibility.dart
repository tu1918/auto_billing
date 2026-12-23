import 'model/plan_budget.dart';
import 'model/plan_saving.dart';
import 'model/plan_semantics.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/plan_view.dart';
import 'model/time_window.dart';
import 'derive_plan_funding.dart';
import 'plan_goal_compatibility.dart';

/// 旧规划列表看到统一活动节点的只读投影。
///
/// 日常预算节点的 usage 是 budget，不会混进未来收支列表；活动节点仍以自身
/// 节点 ID 展示，实际进度来自统一结算记录。
PlanningView compatiblePlanningView({
  required PlanningView legacy,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanFundingView funding,
  required PlanSavingLedger ledger,
  required DateTime now,
  Set<String> migratedFlowIds = const {},
  Set<String> migratedRuleIds = const {},
  Set<String> closedNodeIds = const {},
  Set<String> pausedPlanIds = const {},
  Set<String> deletedPlanIds = const {},
}) {
  final flows = [
    for (final flow in legacy.flows)
      if (!migratedFlowIds.contains(flow.spec.id))
        if (flow.spec.sourceRuleId == null ||
            !migratedRuleIds.contains(flow.spec.sourceRuleId))
          flow,
  ];
  final goalFundings = <PlanFunding>[];
  final savedByPlan = {...legacy.savedByPlan};
  for (final node in tree.nodes) {
    if (closedNodeIds.contains(node.id)) continue;
    if (deletedPlanIds.contains(node.id)) continue;
    if (pausedPlanIds.contains(node.id)) continue;
    final policy = semantics.of(node.id);
    if (policy?.usage != PlanUsage.goal) continue;
    goalFundings.add(
      goalFundingFor(
        node,
        policy!,
        now,
        savedCents: ledger.savedCentsOf(node.id),
      ),
    );
    final saved = ledger.savedCentsOf(node.id);
    if (saved > 0) {
      savedByPlan[node.id] = saved;
    }
  }
  for (final node in tree.nodes) {
    if (closedNodeIds.contains(node.id)) continue;
    final policy = semantics.of(node.id);
    // 明细是一笔待收 / 待支出；子计划按自己负责的额度成条，额度全部落到明细上
    // 时不再单独成条，父子不会各算一遍。
    if (policy?.usage != PlanUsage.detail &&
        policy?.usage != PlanUsage.subPlan &&
        policy?.usage != PlanUsage.due) {
      continue;
    }
    final kind = node.direction == PlanBudgetDirection.inflow
        ? PlanKind.income
        : PlanKind.expense;
    final net = funding.netSettledByNode(node.id);
    final received = funding.actualReceivedByNode(node.id);
    final paid = funding.actualPaidByNode(node.id);
    final base = policy?.usage == PlanUsage.due
        ? node.amountCents
        : tree.ownAmountAt(node.id);
    final amountCents = node.direction == PlanBudgetDirection.inflow
        ? base + (net < 0 ? -net : 0)
        : base + received;
    if (amountCents <= 0) continue;
    final settled = node.direction == PlanBudgetDirection.inflow
        ? (net > 0 ? net : 0)
        : paid;
    final state = settled == 0
        ? FutureFlowState.planned
        : settled >= amountCents
        ? FutureFlowState.settled
        : FutureFlowState.partiallySettled;
    flows.add(
      FutureFlow(
        state: state,
        settledCents: settled,
        planId:
            node.parentId != null &&
                semantics.of(node.parentId!)?.usage == PlanUsage.goal
            ? node.parentId
            : null,
        spec: PlannedFlowSpec(
          id: node.id,
          kind: kind,
          title: node.title,
          amount: AmountPolicy.fixed(amountCents),
          timingCertainty: policy!.timingCertainty,
          commitment: policy.commitment,
          categoryId: policy.categoryId,
          accountId: policy.preferredAccountId,
          expectedAt: node.period.start,
          expectedWindow: policy.windowDays <= 0
              ? null
              : TimeWindow(
                  node.period.start,
                  DateTime(
                    node.period.start.year,
                    node.period.start.month,
                    node.period.start.day + policy.windowDays,
                  ),
                ),
        ),
      ),
    );
  }
  return PlanningView(
    rules: legacy.rules,
    flows: flows,
    plans: legacy.plans,
    savedByPlan: savedByPlan,
    settledByPlan: legacy.settledByPlan,
    fundings: [...legacy.fundings, ...goalFundings],
    settledTxnIds: legacy.settledTxnIds,
    referencedPlans: legacy.referencedPlans,
    pausedPlans: legacy.pausedPlans,
    deletedPlans: legacy.deletedPlans,
  );
}
