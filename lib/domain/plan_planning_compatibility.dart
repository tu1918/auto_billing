import 'model/plan_budget.dart';
import 'model/plan_semantics.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/time_window.dart';
import 'derive_plan_funding.dart';

/// 旧规划列表看到统一活动节点的只读投影。
///
/// 日常预算节点的 usage 是 budget，不会混进未来收支列表；活动节点仍以自身
/// 节点 ID 展示，实际进度来自统一结算记录。
PlanningView compatiblePlanningView({
  required PlanningView legacy,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanFundingView funding,
  Set<String> migratedFlowIds = const {},
}) {
  final flows = [
    for (final flow in legacy.flows)
      if (!migratedFlowIds.contains(flow.spec.id)) flow,
  ];
  for (final node in tree.nodes) {
    final policy = semantics.of(node.id);
    if (policy?.usage != PlanUsage.activity) continue;
    final kind = node.direction == PlanBudgetDirection.inflow
        ? PlanKind.income
        : PlanKind.expense;
    final settled = node.direction == PlanBudgetDirection.inflow
        ? funding.actualReceivedByNode(node.id)
        : funding.actualPaidByNode(node.id);
    final state = settled == 0
        ? FutureFlowState.planned
        : settled >= node.amountCents
        ? FutureFlowState.settled
        : FutureFlowState.partiallySettled;
    flows.add(
      FutureFlow(
        state: state,
        settledCents: settled,
        spec: PlannedFlowSpec(
          id: node.id,
          kind: kind,
          title: node.title,
          amount: AmountPolicy.fixed(node.amountCents),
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
    savedByPlan: legacy.savedByPlan,
    settledByPlan: legacy.settledByPlan,
    fundings: legacy.fundings,
    settledTxnIds: legacy.settledTxnIds,
    referencedPlans: legacy.referencedPlans,
  );
}
