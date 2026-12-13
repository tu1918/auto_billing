import 'model/budget.dart';
import 'model/budget_view.dart';
import 'model/category.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';

const _budgetOpenFlowStates = {
  FutureFlowState.planned,
  FutureFlowState.due,

  /// 到了该确认的时候：按设计，逾期的期次在结清、跳过、取消之前仍进预测。
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

BudgetView deriveBudgetView({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime at,
}) {
  final plans = _plansOf(evidence);
  final envelopes = <BudgetEnvelope>[];
  final normalizedAt = DateTime(at.year, at.month, at.day);

  for (final plan in plans) {
    // 自定义周期保留原始锚点日，不按日历边界归一化。
    final anchor = DateTime(
      plan.anchorDate.year,
      plan.anchorDate.month,
      plan.anchorDate.day,
    );
    if (normalizedAt.isBefore(anchor)) continue;
    final stop = plan.stoppedFrom;
    if (stop != null && !at.isBefore(stop)) continue;

    final version = plan.versionAt(at);
    final endDate = version.endDate;
    if (endDate != null && !at.isBefore(endDate)) continue;
    final period = budgetPeriodContaining(
      plan.anchorDate,
      plan.period,
      at,
      interval: plan.periodInterval,
    );
    final carriedCents =
        version.rolloverPolicy == BudgetRolloverPolicy.carryBalance
        ? _carryBalanceFromPriorPeriods(plan: plan, at: at, ledger: ledger)
        : 0;

    var actual = 0;
    for (final txn in ledger.txns) {
      if (!period.contains(txn.occurredAt)) continue;
      if (!_matchesCategory(
        tree: ledger.categories,
        actualId: txn.categoryId,
        budgetId: version.categoryId,
        scope: version.scope,
      )) {
        continue;
      }
      final effect = version.direction == PlanDirection.inflow
          ? txn.effects.economicIncomeCents
          : txn.effects.economicExpenseCents;
      if (effect > 0) actual += effect;
    }

    var committed = 0;
    var forecast = 0;
    for (final flow in planning.flows) {
      if (!_budgetOpenFlowStates.contains(flow.state)) continue;
      if (flow.spec.direction != version.direction) continue;
      if (!_matchesCategory(
        tree: ledger.categories,
        actualId: flow.spec.categoryId,
        budgetId: version.categoryId,
        scope: version.scope,
      )) {
        continue;
      }
      final scheduledAt =
          flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
      if (scheduledAt == null || !period.contains(scheduledAt)) continue;
      final remaining = flow.spec.amount.expectedCents - flow.settledCents;
      if (remaining <= 0) continue;
      if (flow.spec.commitment == CommitmentKind.committed) {
        committed += remaining;
      } else {
        forecast += remaining;
      }
    }

    envelopes.add(
      BudgetEnvelope(
        planId: plan.id,
        period: plan.period,
        periodInterval: plan.periodInterval,
        periodStart: period.start,
        periodEnd: period.end,
        direction: version.direction,
        scope: version.scope,
        categoryId: version.categoryId,
        allocatedCents: version.allocatedCents,
        actualCents: actual,
        committedCents: committed,
        forecastCents: forecast,
        rolloverPolicy: version.rolloverPolicy,
        carriedCents: carriedCents,
      ),
    );
  }

  envelopes.sort((a, b) {
    final byDirection = a.direction.index.compareTo(b.direction.index);
    if (byDirection != 0) return byDirection;
    final byScope = a.scope.index.compareTo(b.scope.index);
    if (byScope != 0) return byScope;
    return a.planId.compareTo(b.planId);
  });
  return BudgetView(at: at, envelopes: List.unmodifiable(envelopes));
}

/// 选定时间区间内的预算视图。
///
/// 与 [deriveBudgetView] 不同，这里会展开所有与区间相交的预算周期；
/// 实际 / 已承诺 / 预计只统计与区间的交集，周期额度仍按完整周期展示。
BudgetView deriveBudgetViewForRange({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime start,
  required DateTime end,
}) {
  if (!end.isAfter(start)) {
    throw ArgumentError.value(end, 'end', '区间终点必须晚于起点');
  }
  final rangeStart = DateTime(start.year, start.month, start.day);
  final rangeEnd = DateTime(end.year, end.month, end.day);
  final envelopes = <BudgetEnvelope>[];

  for (final plan in _plansOf(evidence)) {
    final anchor = DateTime(
      plan.anchorDate.year,
      plan.anchorDate.month,
      plan.anchorDate.day,
    );
    if (rangeEnd.isBefore(anchor)) continue;
    final stop = plan.stoppedFrom;
    var cursor = budgetPeriodContaining(
      plan.anchorDate,
      plan.period,
      rangeStart.isBefore(anchor) ? anchor : rangeStart,
      interval: plan.periodInterval,
    );

    while (cursor.start.isBefore(rangeEnd)) {
      final beforeStop = stop == null || cursor.start.isBefore(stop);
      final version = plan.versionAt(cursor.start);
      final endDate = version.endDate;
      final active =
          beforeStop && (endDate == null || cursor.start.isBefore(endDate));
      if (active) {
        final carriedCents =
            version.rolloverPolicy == BudgetRolloverPolicy.carryBalance
            ? _carryBalanceFromPriorPeriods(
                plan: plan,
                at: cursor.start,
                ledger: ledger,
              )
            : 0;

        var actual = 0;
        for (final txn in ledger.txns) {
          if (!cursor.contains(txn.occurredAt)) continue;
          if (txn.occurredAt.isBefore(rangeStart)) continue;
          if (!txn.occurredAt.isBefore(rangeEnd)) continue;
          if (!_matchesCategory(
            tree: ledger.categories,
            actualId: txn.categoryId,
            budgetId: version.categoryId,
            scope: version.scope,
          )) {
            continue;
          }
          final effect = version.direction == PlanDirection.inflow
              ? txn.effects.economicIncomeCents
              : txn.effects.economicExpenseCents;
          if (effect > 0) actual += effect;
        }

        var committed = 0;
        var forecast = 0;
        for (final flow in planning.flows) {
          if (!_budgetOpenFlowStates.contains(flow.state)) continue;
          if (flow.spec.direction != version.direction) continue;
          if (!_matchesCategory(
            tree: ledger.categories,
            actualId: flow.spec.categoryId,
            budgetId: version.categoryId,
            scope: version.scope,
          )) {
            continue;
          }
          final scheduledAt =
              flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
          if (scheduledAt == null || !cursor.contains(scheduledAt)) continue;
          if (scheduledAt.isBefore(rangeStart)) continue;
          if (!scheduledAt.isBefore(rangeEnd)) continue;
          final remaining = flow.spec.amount.expectedCents - flow.settledCents;
          if (remaining <= 0) continue;
          if (flow.spec.commitment == CommitmentKind.committed) {
            committed += remaining;
          } else {
            forecast += remaining;
          }
        }

        envelopes.add(
          BudgetEnvelope(
            planId: plan.id,
            period: plan.period,
            periodInterval: plan.periodInterval,
            periodStart: cursor.start,
            periodEnd: cursor.end,
            direction: version.direction,
            scope: version.scope,
            categoryId: version.categoryId,
            allocatedCents: version.allocatedCents,
            actualCents: actual,
            committedCents: committed,
            forecastCents: forecast,
            rolloverPolicy: version.rolloverPolicy,
            carriedCents: carriedCents,
          ),
        );
      }
      cursor = budgetPeriodContaining(
        plan.anchorDate,
        plan.period,
        cursor.end,
        interval: plan.periodInterval,
      );
    }
  }

  envelopes.sort((a, b) {
    final byPeriod = a.period.index.compareTo(b.period.index);
    if (byPeriod != 0) return byPeriod;
    final byStart = a.periodStart.compareTo(b.periodStart);
    if (byStart != 0) return byStart;
    final byScope = a.scope.index.compareTo(b.scope.index);
    if (byScope != 0) return byScope;
    return a.planId.compareTo(b.planId);
  });
  return BudgetView(at: rangeStart, envelopes: List.unmodifiable(envelopes));
}

/// 从计划锚点所在周期逐期回溯，把未超支周期剩下的额度累加到 [at] 所在周期。
///
/// 口径：
/// - 每期剩余 = 该期版本额度 − 该期实际支出，负数不扣（超支不吞后面周期的额度）；
/// - 每期用该期自己的版本取额度和类目范围；
/// - 已停用（stoppedFrom）或版本已到 endDate 的周期不再产出结转；
/// - [at] 所在周期本身不参与回溯。
int _carryBalanceFromPriorPeriods({
  required BudgetPlan plan,
  required DateTime at,
  required LedgerView ledger,
}) {
  var carry = 0;
  var cursor = budgetPeriodContaining(
    plan.anchorDate,
    plan.period,
    plan.anchorDate,
    interval: plan.periodInterval,
  );
  final current = budgetPeriodContaining(
    plan.anchorDate,
    plan.period,
    at,
    interval: plan.periodInterval,
  );
  final stop = plan.stoppedFrom;
  while (cursor.start.isBefore(current.start)) {
    final beforeStop = stop == null || cursor.start.isBefore(stop);
    if (beforeStop) {
      final version = plan.versionAt(cursor.start);
      final endDate = version.endDate;
      final active = endDate == null || cursor.start.isBefore(endDate);
      if (active) {
        final spent = _actualIn(
          ledger: ledger,
          period: cursor,
          version: version,
        );
        final leftover = version.allocatedCents - spent;
        if (leftover > 0) carry += leftover;
      }
    }
    // 周期左闭右开且首尾相接，下一期起点就是本期终点。
    cursor = budgetPeriodContaining(
      plan.anchorDate,
      plan.period,
      cursor.end,
      interval: plan.periodInterval,
    );
  }
  return carry;
}

int _actualIn({
  required LedgerView ledger,
  required BudgetPeriod period,
  required BudgetPlanVersion version,
}) {
  var actual = 0;
  for (final txn in ledger.txns) {
    if (!period.contains(txn.occurredAt)) continue;
    if (!_matchesCategory(
      tree: ledger.categories,
      actualId: txn.categoryId,
      budgetId: version.categoryId,
      scope: version.scope,
    )) {
      continue;
    }
    final effect = version.direction == PlanDirection.inflow
        ? txn.effects.economicIncomeCents
        : txn.effects.economicExpenseCents;
    if (effect > 0) actual += effect;
  }
  return actual;
}

bool _matchesCategory({
  required CategoryTree tree,
  required String? actualId,
  required String? budgetId,
  required BudgetScope scope,
}) {
  if (scope == BudgetScope.total) return true;
  if (actualId == null || budgetId == null) return false;
  var current = tree.byId(actualId);
  final seen = <String>{};
  while (current != null && seen.add(current.id)) {
    if (current.id == budgetId) return true;
    current = tree.byId(current.parentId);
  }
  return false;
}

List<BudgetPlan> _plansOf(Evidence evidence) {
  final builders = <String, _BudgetPlanBuilder>{};
  for (final op in evidence.decisions) {
    switch (op) {
      case BudgetPlanCreated(
        :final planId,
        :final period,
        :final anchorDate,
        :final periodInterval,
        :final version,
      ):
        (builders[planId] ??= _BudgetPlanBuilder(
          id: planId,
          period: period,
          anchorDate: anchorDate,
          periodInterval: periodInterval,
        )).versions.add(version);
      case BudgetPlanRevised(:final planId, :final version):
        builders[planId]?.versions.add(version);
      case BudgetPlanClosed(:final planId, :final effectiveFrom):
        builders[planId]?.stoppedFrom = effectiveFrom;
      default:
        break;
    }
  }
  return [for (final builder in builders.values) builder.build()];
}

final class _BudgetPlanBuilder {
  _BudgetPlanBuilder({
    required this.id,
    required this.period,
    required this.anchorDate,
    required this.periodInterval,
  });

  final String id;
  final BudgetPeriodUnit period;
  final DateTime anchorDate;
  final int periodInterval;
  final List<BudgetPlanVersion> versions = [];
  DateTime? stoppedFrom;

  BudgetPlan build() => BudgetPlan(
    id: id,
    period: period,
    anchorDate: anchorDate,
    periodInterval: periodInterval,
    versions: versions,
    stoppedFrom: stoppedFrom,
  );
}
