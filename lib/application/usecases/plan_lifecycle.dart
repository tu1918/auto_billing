// lib/application/usecases/plan_lifecycle.dart
import '../../domain/model/op.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_view.dart';
import '../session/ledger_session.dart';
import 'plan.dart';
import 'plan_budget.dart';

/// 计划的暂停、启动、结束与删除。
///
/// 列表里的「计划」有两种底层形态：老的规划（`PlanCreated`）和统一预算树里
/// 的目标节点（`PlanBudgetNodeCreated` + goal 语义）。对用户是同一张卡片，
/// 所以入口只留这一处，页面不再各自拼预算关闭逻辑。
final class PlanLifecycleUseCase {
  const PlanLifecycleUseCase({required this.session});

  final LedgerSession session;

  Future<void> pause(String planId) async {
    final summary = _requirePlan(planId);
    if (summary.plan.closed) throw ArgumentError('计划已结束');
    if (summary.plan.paused) return;
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanPaused(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
        ),
      );
    });
  }

  Future<void> resume(String planId) async {
    final summary = _requirePlan(planId);
    if (summary.plan.closed) throw ArgumentError('计划已结束');
    if (!summary.plan.paused) return;
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanResumed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
        ),
      );
    });
  }

  /// 结束：老规划还有未结成员且没指定 [mode] 时抛出，由页面再问一次。
  ///
  /// 统一目标没有独立成员，成员就是预算子节点，跟着子树一起关闭。
  Future<void> close(String planId, {PlanCloseMode? mode}) async {
    final summary = _requirePlan(planId);
    if (summary.plan.closed) return;
    if (session.planning.planById(planId) != null) {
      await PlanUseCase(session: session).close(planId, mode: mode);
      await _sealBudgetTree(planId);
      return;
    }
    await _sealBudgetTree(planId);
  }

  /// 删除：把计划从树 / 列表里真正移除。未结成员默认移出，预算子树一起删除。
  ///
  /// 不存在的真实流水、账户余额与结算记录都不动。
  Future<void> delete(String planId, {PlanCloseMode? mode}) async {
    final budgetNode = session.planBudgetView.byId(planId);
    final summary = session.planView.summaryById(planId);
    if (budgetNode == null && summary == null) {
      throw ArgumentError('计划不存在');
    }
    if (budgetNode != null) {
      await PlanBudgetUseCase(session: session)
          .deleteTree(SealPlanBudget(nodeId: planId, effectiveOn: session.now));
    }
    if (summary == null) return;
    final openFlows = summary.openDirectFlowIds;
    await session.run((tx) async {
      for (final flowId in openFlows) {
        if (mode == PlanCloseMode.cancelOpenFlows) {
          tx.append(
            (id, now) => FutureFlowCancelled(
              id: id,
              deviceId: tx.deviceId,
              recordedAt: now,
              futureFlowId: flowId,
            ),
          );
        } else {
          tx.append(
            (id, now) => PlanMemberMoved(
              id: id,
              deviceId: tx.deviceId,
              recordedAt: now,
              memberKind: PlanMemberKind.flow,
              memberId: flowId,
            ),
          );
        }
      }
      tx.append(
        (id, now) => PlanDeleted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
        ),
      );
    });
  }

  PlanSummary _requirePlan(String planId) {
    final summary = session.planView.summaryById(planId);
    if (summary == null) throw ArgumentError('计划不存在');
    return summary;
  }

  Future<void> _sealBudgetTree(String planId) async {
    if (session.planBudgetView.byId(planId) == null) return;
    await PlanBudgetUseCase(session: session)
        .sealTree(SealPlanBudget(nodeId: planId, effectiveOn: session.now));
  }
}
