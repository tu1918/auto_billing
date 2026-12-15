import 'model/budget.dart';
import 'model/budget_view.dart';
import 'model/plan_budget.dart';
import 'model/plan_funding.dart';
import 'model/plan_semantics.dart';
import 'model/planning.dart';
import 'derive_plan_funding.dart';

/// 旧预算页面读取统一计划预算时的兼容视图。
///
/// 这里只把已经存在的统一事实投影成旧卡片所需字段，不复制写模型。旧预算
/// 与新根节点分别保留来源 ID；同 ID 已经由迁移记录呈现时不会重复加入。
BudgetView compatibleBudgetView({
  required BudgetView legacy,
  required PlanBudgetView tree,
  required PlanSemanticsView semantics,
  required PlanFundingView funding,
  required DateTime from,
  required DateTime to,
  required DateTime now,
  Set<String> migratedBudgetSourceIds = const {},
  Set<String> closedNodeIds = const {},
}) {
  final start = _day(from);
  final endExclusive = _day(to);
  final today = _day(now);
  final knownIds = {for (final envelope in legacy.envelopes) envelope.planId};
  final envelopes = [
    for (final envelope in legacy.envelopes)
      if (!migratedBudgetSourceIds.contains(envelope.planId)) envelope,
  ];
  for (final node in tree.nodes) {
    if (node.parentId != null ||
        knownIds.contains(node.id) ||
        closedNodeIds.contains(node.id)) {
      continue;
    }
    final nodeEndExclusive = DateTime(
      node.period.end.year,
      node.period.end.month,
      node.period.end.day + 1,
    );
    if (!nodeEndExclusive.isAfter(start) ||
        node.period.start.isAfter(endExclusive)) {
      continue;
    }
    final direction = node.direction == PlanBudgetDirection.inflow
        ? PlanDirection.inflow
        : PlanDirection.outflow;
    final policy = semantics.of(node.id);
    final settlements = funding.settlements.where(
      (value) =>
          value.nodeId == node.id &&
          (direction == PlanDirection.inflow
              ? value.kind == PlanSettlementKind.incomeReceived
              : value.kind == PlanSettlementKind.expensePaid) &&
          !value.occurredOn.isBefore(node.period.start) &&
          !value.occurredOn.isAfter(node.period.end),
    );
    final actual = settlements.fold(
      0,
      (sum, settlement) => sum + settlement.amountCents,
    );
    final todayActual = settlements
        .where((settlement) => settlement.occurredOn == today)
        .fold(0, (sum, settlement) => sum + settlement.amountCents);
    final remaining = today.isAfter(node.period.end)
        ? 1
        : node.period.end.difference(today).inDays + 1;
    final categoryId = policy?.categoryId;
    envelopes.add(
      BudgetEnvelope(
        planId: node.id,
        period: _legacyPeriod(node.period),
        periodStart: node.period.start,
        periodEnd: nodeEndExclusive,
        direction: direction,
        scope: categoryId == null ? BudgetScope.total : BudgetScope.category,
        categoryId: categoryId,
        allocatedCents: node.amountCents,
        actualCents: actual,
        committedCents: 0,
        forecastCents: 0,
        rolloverPolicy: policy?.rolloverPolicy ?? BudgetRolloverPolicy.none,
        dailyPacingEnabled: policy?.dailyPacingEnabled ?? true,
        dailyPaceCents: policy?.dailyPaceCents,
        daysRemaining: remaining < 1 ? 1 : remaining,
        todayActualCents: todayActual,
      ),
    );
  }
  return BudgetView(at: legacy.at, envelopes: envelopes);
}

BudgetPeriodUnit _legacyPeriod(PlanBudgetPeriod period) {
  if (period.start == period.end) return BudgetPeriodUnit.day;
  if (period.start.day == 1 &&
      period.end.year == period.start.year &&
      period.end.month == period.start.month &&
      DateTime(period.end.year, period.end.month + 1, 0).day ==
          period.end.day) {
    return BudgetPeriodUnit.month;
  }
  return BudgetPeriodUnit.week;
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
