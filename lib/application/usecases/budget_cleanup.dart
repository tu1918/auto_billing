import '../../domain/derive_budget.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_semantics.dart';
import '../session/ledger_session.dart';

/// 预算已经并入计划，创建预算的入口也从界面移除了。
///
/// 这里在启动时把设备上遗留的预算一次性停用，避免旧数据继续出现在任何读取
/// 预算的界面里。事件日志只追加，因此用较早的生效日关闭，历史周期也一并
/// 不再产出预算。重复执行不会重复写入：已经停用的计划会被跳过。
final class BudgetCleanupUseCase {
  const BudgetCleanupUseCase({required this.session});

  final LedgerSession session;

  /// 关闭旧预算页写下的 `BudgetPlan`。
  ///
  /// 已经按「当时」停用、但当个周期还没走完的预算也要再关一次：停用日保
  /// 留在周期开始之前，界面才不会继续把这一期算成可用额度。
  Future<int> closeLegacyBudgets() async {
    final active = [
      for (final plan in extractBudgetPlans(session.evidence))
        if (plan.stoppedFrom == null ||
            !plan.stoppedFrom!.isBefore(plan.anchorDate))
          plan,
    ];
    if (active.isEmpty) return 0;
    await session.run((tx) async {
      for (final plan in active) {
        tx.append(
          (id, now) => BudgetPlanClosed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            planId: plan.id,
            effectiveFrom: DateTime(2000),
          ),
        );
      }
    });
    return active.length;
  }

  /// 封存「预算」用途的统一计划节点，并停止仍在产出的预算周期规则。
  ///
  /// 只看根节点：攒钱目标（[PlanUsage.goal]）、明细（[PlanUsage.detail]）和
  /// 子计划（[PlanUsage.subPlan]）都不受影响；没有语义记录的旧节点按预算处理，
  /// 因为这类节点在预算卡里就是按日常预算展示的。
  Future<int> closeRoutineBudgets() async {
    final semantics = session.planSemantics;
    final lifecycle = session.planBudgetLifecycleOn(session.now);
    final nodes = [
      for (final node in session.planBudgetView.nodes)
        if (node.parentId == null &&
            !lifecycle.closedNodeIds.contains(node.id) &&
            switch (semantics.of(node.id)?.usage) {
              PlanUsage.goal ||
              PlanUsage.detail ||
              PlanUsage.subPlan ||
              PlanUsage.due =>
                false,
              PlanUsage.budget || null => true,
            })
          node,
    ];
    final today = DateTime(session.now.year, session.now.month, session.now.day);
    final rules = [
      for (final rule in session.planRecurrences.current.values)
        if (rule.defaults.usage == PlanUsage.budget &&
            !session.planRecurrences.stoppedOn.containsKey(rule.id))
          rule,
    ];
    if (nodes.isEmpty && rules.isEmpty) return 0;
    await session.run((tx) async {
      for (final node in nodes) {
        tx.append(
          (id, now) => PlanBudgetNodeClosed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            nodeId: node.id,
            effectiveOn: DateTime(2000),
          ),
        );
      }
      for (final rule in rules) {
        final effectiveOn = today.isBefore(rule.effectiveFrom)
            ? rule.effectiveFrom
            : today;
        tx.append(
          (id, now) => PlanRecurrenceRuleStopped(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            ruleId: rule.id,
            effectiveOn: effectiveOn,
          ),
        );
      }
    });
    return nodes.length + rules.length;
  }
}
