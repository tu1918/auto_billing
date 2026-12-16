// lib/domain/derive_plan_state.dart
import 'derive_planning.dart';
import 'model/op.dart';
import 'model/plan.dart';
import 'model/plan_view.dart';
import 'model/planning.dart';
import 'plan_effects.dart';

const _openStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

/// 规划、归属与留存的折叠。只收集；解释在 [membership] 之后的派生里做。
final class PlanStateFold {
  final specs = <String, PlanSpec>{};
  final closed = <String>{};
  final paused = <String>{};

  /// 已删除的规划：不再出现在任何列表，也不参与资金推导。
  final deleted = <String>{};
  final savedByPlan = <String, int>{};

  /// 被成员引用过的规划：创建时带规划，或被移入过。
  final referenced = <String>{};
  final _memberPlans = <String, String?>{};
  final _ruleCreatedPlan = <String, String?>{};
  final _flowCreatedPlan = <String, String?>{};

  void apply(Op op) {
    switch (op) {
      case PlanCreated(:final planId, :final spec):
        specs[planId] = spec;
      case PlanRevised(:final planId, :final spec):
        specs[planId] = spec;
      case PlanClosed(:final planId):
        closed.add(planId);
      case PlanPaused(:final planId):
        paused.add(planId);
      case PlanResumed(:final planId):
        paused.remove(planId);
      case PlanDeleted(:final planId):
        deleted.add(planId);
        specs.remove(planId);
        paused.remove(planId);
        closed.remove(planId);
        savedByPlan.remove(planId);
      case PlanMemberMoved(:final memberKind, :final memberId, :final planId):
        _memberPlans['${memberKind.name}:$memberId'] = planId;
        if (planId != null) referenced.add(planId);
      case PlanSavedAdjusted(:final planId, :final deltaCents):
        savedByPlan[planId] = (savedByPlan[planId] ?? 0) + deltaCents;
      case RecurringRuleCreated(:final ruleId, :final planId):
        _ruleCreatedPlan[ruleId] = planId;
        if (planId != null) referenced.add(planId);
      case FutureFlowAdded(:final spec, :final planId):
        _flowCreatedPlan[spec.id] = planId;
        if (planId != null) referenced.add(planId);
      default:
        break;
    }
  }

  PlanMembership get membership =>
      PlanMembership._(specs, _memberPlans, _ruleCreatedPlan, _flowCreatedPlan);
}

/// 成员的有效归属：最近一次移动，没有则取创建时的规划；规划不存在视为未归组。
final class PlanMembership {
  const PlanMembership._(
    this._specs,
    this._memberPlans,
    this._ruleCreatedPlan,
    this._flowCreatedPlan,
  );

  final Map<String, PlanSpec> _specs;
  final Map<String, String?> _memberPlans;
  final Map<String, String?> _ruleCreatedPlan;
  final Map<String, String?> _flowCreatedPlan;

  Map<String, PlanSpec> get all => _specs;

  PlanSpec? spec(String? planId) => planId == null ? null : _specs[planId];

  String? ofRule(String ruleId) => _effective(
    '${PlanMemberKind.rule.name}:$ruleId',
    _ruleCreatedPlan[ruleId],
  );

  String? ofDirectFlow(String flowId) => _effective(
    '${PlanMemberKind.flow.name}:$flowId',
    _flowCreatedPlan[flowId],
  );

  String? _effective(String key, String? created) {
    final raw = _memberPlans.containsKey(key) ? _memberPlans[key] : created;
    return raw != null && _specs.containsKey(raw) ? raw : null;
  }
}

/// 结算关联按证据全量累计到规划，不受派生窗口限制。
Map<String, PlanSettledTotals> derivePlanSettledTotals({
  required PlanMembership membership,
  required Map<String, Map<String, int>> settlementAmounts,
  required Map<String, PlannedFlowSpec> directSpecs,
  required List<RecurringRule> rules,
}) {
  final totals = <String, PlanSettledTotals>{};
  for (final entry in settlementAmounts.entries) {
    final cents = entry.value.values.fold<int>(
      0,
      (sum, amount) => sum + amount,
    );
    if (cents == 0) continue;
    final flowId = entry.key;
    final direct = directSpecs[flowId];
    final PlanFlowEffects effects;
    final PlanCashEffects cash;
    final String? planId;
    if (direct != null) {
      planId = membership.ofDirectFlow(flowId);
      effects = plannedFlowEffects(direct, cents);
      cash = planCashEffects(
        targetDirection: membership.spec(planId)?.targetDirection,
        kind: direct.kind,
        cents: cents,
      );
    } else {
      final rule = _ruleOfOccurrence(flowId, rules);
      final date = _dateOfOccurrence(flowId);
      if (rule == null || date == null) continue;
      planId = membership.ofRule(rule.id);
      final spec = recurringOccurrenceSpec(rule, date);
      effects = plannedFlowEffects(spec, cents);
      cash = planCashEffects(
        targetDirection: membership.spec(planId)?.targetDirection,
        kind: spec.kind,
        cents: cents,
      );
    }
    if (planId == null) continue;
    final previous = totals[planId] ?? const PlanSettledTotals();
    totals[planId] = PlanSettledTotals(
      inCents: previous.inCents + cash.inCents,
      outCents: previous.outCents + cash.outCents,
      expenseCents: previous.expenseCents + effects.expenseCents,
      incomeCents: previous.incomeCents + effects.incomeCents,
      transferCents: previous.transferCents + effects.transferCents,
      repaymentCents: previous.repaymentCents + effects.repaymentCents,
    );
  }
  return Map.unmodifiable(totals);
}

RecurringRule? _ruleOfOccurrence(String flowId, List<RecurringRule> rules) {
  if (!flowId.startsWith('future:')) return null;
  final raw = flowId.substring('future:'.length);
  final at = raw.lastIndexOf('@');
  if (at <= 0) return null;
  final ruleId = raw.substring(0, at);
  for (final rule in rules) {
    if (rule.id == ruleId) return rule;
  }
  return null;
}

DateTime? _dateOfOccurrence(String flowId) {
  if (!flowId.startsWith('future:')) return null;
  return DateTime.tryParse(flowId.substring(flowId.lastIndexOf('@') + 1));
}

/// 外部优先、剩余默认由日常承担；有截止日按剩余月数反推每月让出额，
/// 没有截止日按每月计划留存反推预计达成日。
List<PlanFunding> derivePlanFundings({
  required PlanMembership membership,
  required List<FutureFlow> flows,
  required Map<String, int> savedByPlan,
  required Map<String, PlanSettledTotals> settledByPlan,
  required Set<String> closedPlans,
  required Set<String> pausedPlans,
  required DateTime now,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final ids = membership.all.keys.toList()..sort();
  final fundings = <PlanFunding>[];
  for (final planId in ids) {
    final spec = membership.spec(planId)!;
    if (closedPlans.contains(planId) ||
        pausedPlans.contains(planId) ||
        !spec.accumulates) {
      continue;
    }
    final direction = spec.targetDirection;
    final settled = settledByPlan[planId] ?? const PlanSettledTotals();
    var openOut = 0;
    var expectedExternal = 0;
    final deadline = spec.fundingDeadline;
    // 攒钱型的首日是开始攒钱的日子；提前留存的支出型，首日是花钱那天（截止点），从今天开始攒。
    final savingStart =
        direction == PlanTargetDirection.inflow &&
            spec.startAt != null &&
            spec.startAt!.isAfter(today)
        ? spec.startAt!
        : today;
    for (final flow in flows) {
      if (flow.planId != planId || !_openStates.contains(flow.state)) continue;
      final cash = planCashEffects(
        targetDirection: direction,
        kind: flow.spec.kind,
        cents: flow.remainingCents,
      );
      openOut += cash.outCents;
      if (cash.inCents <= 0) continue;
      final last =
          flow.spec.expectedWindow?.to.subtract(const Duration(days: 1)) ??
          flow.spec.expectedAt;
      final lastDay = last == null
          ? null
          : DateTime(last.year, last.month, last.day);
      // 截止日之后才到、或没日期的专款不算外部；没截止日时全部计入。
      if (deadline != null && (lastDay == null || lastDay.isAfter(deadline))) {
        continue;
      }
      expectedExternal += cash.inCents;
    }
    var saved = (savedByPlan[planId] ?? 0) + settled.inCents;
    // 支出型的留存先付过成员的支出：已结算流出要从留存里扣掉。
    if (direction != PlanTargetDirection.inflow) saved -= settled.outCents;
    if (saved < 0) saved = 0;
    final need = direction == PlanTargetDirection.inflow
        ? spec.targetCents!
        : (spec.targetCents ?? settled.outCents + openOut);
    final gap = need - saved - expectedExternal;
    final dailyNeed = gap > 0 ? gap : 0;
    var monthly = 0;
    DateTime? expectedDate;
    if (deadline != null) {
      monthly = ceilDiv(dailyNeed, ceilMonthsBetween(savingStart, deadline));
    } else if (spec.periodicSaveCents case final periodic?) {
      monthly = periodic;
      expectedDate = addClampedMonths(today, ceilDiv(dailyNeed, periodic));
    }
    final external = saved + expectedExternal;
    fundings.add(
      PlanFunding(
        planId: planId,
        needCents: need,
        savedCents: saved,
        expectedExternalCents: expectedExternal,
        externalCents: external > need ? need : external,
        dailyNeedCents: dailyNeed,
        monthlyContributionCents: monthly,
        savingStart: savingStart,
        deadline: deadline,
        expectedDate: expectedDate,
      ),
    );
  }
  return List.unmodifiable(fundings);
}
