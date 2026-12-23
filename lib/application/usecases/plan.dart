// lib/application/usecases/plan.dart
import '../../domain/derive_budget.dart';
import '../../domain/model/category.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan.dart';
import '../../domain/model/plan_saving.dart';
import '../../domain/model/planning.dart';
import '../session/ledger_session.dart';

final class PlanUseCase {
  const PlanUseCase({required this.session});

  final LedgerSession session;

  Future<String> create(
    PlanSpec spec, {
    int initialSavedCents = 0,
    String? initialSavedNote,
  }) async {
    _validateSpec(spec);
    if (initialSavedCents < 0) {
      throw ArgumentError.value(
        initialSavedCents,
        'initialSavedCents',
        '初始留存不能为负',
      );
    }
    if (initialSavedCents > 0 && !spec.accumulates) {
      throw ArgumentError('按期直付的规划不记录逻辑留存');
    }
    late String planId;
    await session.run((tx) async {
      tx.append((id, now) {
        planId = id;
        return PlanCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: id,
          spec: spec,
        );
      });
      if (initialSavedCents > 0) {
        final note = _optional(initialSavedNote);
        tx.append(
          (id, now) => PlanSavedAdjusted(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            planId: planId,
            deltaCents: initialSavedCents,
            note: note,
            source: const PlanSavingSource.opening(),
            trigger: PlanSavingTrigger.opening,
            occurredOn: spec.startAt ?? now,
          ),
        );
      }
    });
    return planId;
  }

  Future<void> revise(String planId, PlanSpec spec) async {
    _requireOpenPlan(planId);
    _validateSpec(spec);
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanRevised(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
          spec: spec,
        ),
      );
    });
  }

  Future<void> close(String planId, {PlanCloseMode? mode}) async {
    _requireOpenPlan(planId);
    final summary = session.planView.summaryById(planId);
    final openFlows = summary?.openDirectFlowIds ?? const <String>[];
    final openRules = summary?.openRuleIds ?? const <String>[];
    if ((openFlows.isNotEmpty || openRules.isNotEmpty) && mode == null) {
      throw ArgumentError('计划还有未结成员，请先选择移出或取消');
    }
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
      // 结束规划不停用规则，避免把挂欠条的还款排期停掉。
      for (final ruleId in openRules) {
        tx.append(
          (id, now) => PlanMemberMoved(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            memberKind: PlanMemberKind.rule,
            memberId: ruleId,
          ),
        );
      }
      tx.append(
        (id, now) => PlanClosed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
        ),
      );
    });
  }

  Future<void> moveFutureFlow(String futureFlowId, {String? planId}) async {
    final flow = session.planning.flows
        .where((item) => item.spec.id == futureFlowId)
        .firstOrNull;
    if (flow == null) throw ArgumentError('未来收支不存在');
    if (flow.spec.sourceRuleId != null) {
      throw ArgumentError('周期规则的单个期次不能单独归属，请移动整条规则');
    }
    final target = _optional(planId);
    if (target != null) _requireOpenPlan(target);
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanMemberMoved(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          memberKind: PlanMemberKind.flow,
          memberId: futureFlowId,
          planId: target,
        ),
      );
    });
  }

  Future<void> moveRecurringRule(String ruleId, {String? planId}) async {
    if (session.planning.ruleById(ruleId) == null) {
      throw ArgumentError('周期规则不存在');
    }
    final target = _optional(planId);
    if (target != null) _requireOpenPlan(target);
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanMemberMoved(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          memberKind: PlanMemberKind.rule,
          memberId: ruleId,
          planId: target,
        ),
      );
    });
  }

  Future<void> adjustSaved({
    required String planId,
    required int deltaCents,
    String? note,
  }) async {
    final plan = _requireOpenPlan(planId);
    if (!plan.spec.accumulates) {
      throw ArgumentError('按期直付的规划不记录逻辑留存');
    }
    if (deltaCents == 0) throw ArgumentError('留存变动金额不能为 0');
    final current = session.planning.savedByPlan[planId] ?? 0;
    if (current + deltaCents < 0) {
      throw ArgumentError('调出金额不能超过已留存金额');
    }
    final cleanNote = _optional(note);
    await session.run((tx) async {
      tx.append(
        (id, now) => PlanSavedAdjusted(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          planId: planId,
          deltaCents: deltaCents,
          note: cleanNote,
          source: const PlanSavingSource.freeFunds(),
          occurredOn: now,
        ),
      );
    });
  }

  Plan _requireOpenPlan(String planId) {
    final plan = session.planning.planById(planId);
    if (plan == null) throw ArgumentError('计划不存在');
    if (plan.closed) throw ArgumentError('计划已结束');
    return plan;
  }

  void _validateSpec(PlanSpec spec) {
    if (spec.collect == PlanCollect.category) {
      final categoryId = spec.collectCategoryId;
      final node = session.view.categories.byId(categoryId);
      if (node == null ||
          session.view.categories.isArchived(categoryId) ||
          node.kind != CategoryKind.expense) {
        throw ArgumentError('归集类目必须是未停用的支出类目');
      }
    }
    final budgetId = spec.fundedByBudgetId;
    if (budgetId != null) {
      final budget = extractBudgetPlans(session.evidence)
          .where((item) => item.id == budgetId)
          .firstOrNull;
      final stopped = budget?.stoppedFrom;
      if (budget == null ||
          (stopped != null && !session.now.isBefore(stopped)) ||
          budget.versionAt(session.now).direction != PlanDirection.outflow) {
        throw ArgumentError('承接预算必须是进行中的支出预算');
      }
    }
  }

  String? _optional(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }
}
