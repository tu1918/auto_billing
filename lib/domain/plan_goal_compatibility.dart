import 'derive_plan_funding.dart';
import 'model/plan.dart';
import 'model/plan_budget.dart';
import 'model/plan_budget_lifecycle.dart';
import 'model/plan_saving.dart';
import 'model/plan_semantics.dart';
import 'model/plan_view.dart';

PlanView compatibleGoalPlanView({
  required PlanView legacy,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanFundingView funding,
  required PlanSavingLedger ledger,
  required PlanBudgetLifecycleView lifecycle,
  required DateTime now,
  Set<String> pausedPlanIds = const {},
  Set<String> deletedPlanIds = const {},
}) {
  final existing = {for (final summary in legacy.allSummaries) summary.plan.id};
  final summaries = [...legacy.summaries];
  final all = [...legacy.allSummaries];
  final today = _day(now);
  for (final node in tree.nodes) {
    if (existing.contains(node.id)) continue;
    if (deletedPlanIds.contains(node.id)) continue;
    final policy = semantics.of(node.id);
    if (policy?.usage != PlanUsage.goal) continue;
    final spec = PlanSpec(
      title: node.title,
      startAt: node.period.start,
      endAt: policy!.periodicSaveCents == null ? node.period.end : null,
      targetCents: policy.goalTargetCents,
      targetDirection: node.direction == PlanBudgetDirection.inflow
          ? (policy.goalTargetCents != null || policy.periodicSaveCents != null
                ? PlanTargetDirection.inflow
                : null)
          : (policy.goalTargetCents == null && !policy.sinkingMode
                ? null
                : PlanTargetDirection.outflow),
      // 没有目标金额的攒钱计划也要认得出是攒钱型。
      savingPlan: policy.savingPlan,
      sinkingMode: policy.sinkingMode,
      periodicSaveCents: policy.periodicSaveCents,
      fundedByBudgetId: policy.fundedByBudgetId,
      priority: policy.priority,
      collect: policy.collect,
      collectCategoryId: policy.collectCategoryId,
    );
    final active = lifecycle.isActive(tree, node.id);
    final plan = Plan(
      id: node.id,
      spec: spec,
      closed: !active,
      paused: pausedPlanIds.contains(node.id),
    );
    final children = tree.childrenOf(node.id).toList(growable: false);
    final openOut = children
        .where((child) => child.direction == PlanBudgetDirection.outflow)
        .fold(0, (sum, child) => sum + child.amountCents);
    final actualOut = children.fold(
      0,
      (sum, child) => sum + funding.actualPaidByNode(child.id),
    );
    summaries.add(
      PlanSummary(
        plan: plan,
        phase: plan.phaseAt(today),
        settled: const PlanSettledTotals(),
        openInCents: 0,
        openOutCents: openOut,
        openExpenseCents: openOut,
        openIncomeCents: 0,
        openTransferCents: 0,
        openRepaymentCents: 0,
        collectedExpenseCents: actualOut,
        openDirectFlowIds: [for (final child in children) child.id],
        openRuleIds: const [],
        hidden: false,
        effectiveStartAt: node.period.start,
        effectiveEndAt: node.period.end,
        funding: plan.paused
            ? null
            : goalFundingFor(
                node,
                policy,
                today,
                savedCents: ledger.savedCentsOf(node.id),
              ),
      ),
    );
    all.add(summaries.last);
  }
  return PlanView(summaries: summaries, allSummaries: all);
}

PlanFunding goalFundingFor(
  PlanBudgetNode node,
  PlanSemantics policy,
  DateTime today, {
  required int savedCents,
}) {
  final need = node.amountCents;
  // 没填目标金额就是「随意攒 / 无目标」：已攒不按目标裁剪，也不算缺口。
  final hasTarget = need > 0;
  final saved = hasTarget ? savedCents.clamp(0, need) : savedCents;
  final gap = hasTarget && need > saved ? need - saved : 0;
  final periodic = policy.periodicSaveCents;
  final deadline = node.period.end;
  // 有截止日按剩余月数反推月留存；没截止日时只能沿用每月计划留存，
  // 两者都没有就不给月数（长期目标不瞎猜期限）。
  final months = deadline == null
      ? 0
      : _monthsBetween(today, deadline).clamp(1, 100000);
  final computedMonthly = months > 0 && hasTarget
      ? (gap + months - 1) ~/ months
      : 0;
  final monthly = periodic ?? computedMonthly;
  final expectedDate = hasTarget && periodic != null && periodic > 0
      ? _addMonths(today, (gap + periodic - 1) ~/ periodic)
      : null;
  return PlanFunding(
    planId: node.id,
    needCents: need,
    savedCents: saved,
    expectedExternalCents: 0,
    externalCents: saved,
    dailyNeedCents: gap,
    monthlyContributionCents: periodic ?? monthly,
    savingStart: today,
    deadline: deadline,
    expectedDate: expectedDate,
  );
}

int _monthsBetween(DateTime from, DateTime to) =>
    (to.year * 12 + to.month) - (from.year * 12 + from.month);

DateTime _addMonths(DateTime value, int months) {
  final total = value.month - 1 + months;
  final year = value.year + total ~/ 12;
  final month = total % 12 + 1;
  final last = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, value.day > last ? last : value.day);
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
