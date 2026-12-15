import 'model/budget.dart';
import 'model/budget_transfer.dart';
import 'model/budget_view.dart';
import 'model/category.dart';
import 'model/evidence.dart';
import 'model/funding_allocation.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'funding_allocation_effects.dart';
import 'plan_effects.dart';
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
  final plans = extractBudgetPlans(evidence);
  final transferView = extractBudgetTransfers(evidence);
  final allocations = effectiveFundingAllocationsAt(
    extractFundingAllocationStates(evidence.decisions),
    at,
  );
  final envelopes = <BudgetEnvelope>[];
  final normalizedAt = DateTime(at.year, at.month, at.day);
  final tree = ledger.categories;

  final activePlans = <(BudgetPlan, BudgetPlanVersion, BudgetPeriod)>[];
  for (final plan in plans) {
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
    activePlans.add((plan, version, period));
  }

  for (final (plan, version, period) in activePlans) {
    final carriedCents = version.rolloverPolicy == BudgetRolloverPolicy.none
        ? 0
        : _carryBalanceFromPriorPeriods(
            plan: plan,
            at: at,
            ledger: ledger,
            policy: version.rolloverPolicy,
          );
    final allocatedByPlan = <String, int>{};
    var allocatedToPlans = 0;
    for (final allocation in allocations) {
      final source = allocation.source;
      if (source is! SpendingAllowanceSource ||
          source.budgetPlanId != plan.id ||
          allocation.startsOn != period.start ||
          allocation.endsOn != period.end) {
        continue;
      }
      allocatedByPlan[allocation.demandId] =
          (allocatedByPlan[allocation.demandId] ?? 0) + allocation.amountCents;
      allocatedToPlans += allocation.amountCents;
    }
    final rawDays = period.end.difference(normalizedAt).inDays;
    final daysRemaining = rawDays > 0 ? rawDays : 1;

    var actual = 0;
    var todayActual = 0;
    for (final txn in ledger.txns) {
      if (!period.contains(txn.occurredAt)) continue;
      if (!_matchesCategory(
        tree: tree,
        actualId: txn.categoryId,
        budgetId: version.categoryId,
        scope: version.scope,
      )) {
        continue;
      }
      final effect = version.direction == PlanDirection.inflow
          ? txn.effects.economicIncomeCents
          : txn.effects.economicExpenseCents;
      if (effect > 0) {
        actual += effect;
        final occurredOn = DateTime(
          txn.occurredAt.year,
          txn.occurredAt.month,
          txn.occurredAt.day,
        );
        if (occurredOn == normalizedAt) todayActual += effect;
      }
    }

    var committed = 0;
    var forecast = 0;
    var committedIncomeCash = 0;
    var committedOutflowCash = 0;
    for (final flow in planning.flows) {
      if (!_budgetOpenFlowStates.contains(flow.state)) continue;
      final scheduledAt =
          flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
      if (scheduledAt == null || !period.contains(scheduledAt)) continue;
      final remaining = flow.spec.amount.expectedCents - flow.settledCents;
      if (remaining <= 0) continue;
      // 收入联动参考上限用现金口径：本金也真实离开 / 到达资金池，
      // 与本预算方向无关，收入与流出两个基数都要收。
      if (flow.spec.commitment == CommitmentKind.committed) {
        switch (flow.spec.kind) {
          case PlanKind.income || PlanKind.receivable:
            committedIncomeCash += remaining;
          case PlanKind.expense || PlanKind.payable:
            committedOutflowCash += remaining;
          case PlanKind.transfer:
            break;
        }
      }
      if (flow.spec.direction != version.direction) continue;
      if (!_matchesCategory(
        tree: tree,
        actualId: flow.spec.categoryId,
        budgetId: version.categoryId,
        scope: version.scope,
      )) {
        continue;
      }
      final effects = plannedFlowEffects(flow.spec, remaining);
      final statCents = version.direction == PlanDirection.inflow
          ? effects.incomeCents
          : effects.expenseCents;
      if (flow.spec.commitment == CommitmentKind.committed) {
        committed += statCents;
      } else {
        forecast += statCents;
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
        allocatedCents:
            version.allocatedCents +
            budgetTransferNetForPeriod(
              transfers: transferView,
              planId: plan.id,
              start: period.start,
              end: period.end,
            ),
        actualCents: actual,
        committedCents: committed,
        forecastCents: forecast,
        rolloverPolicy: version.rolloverPolicy,
        carriedCents: carriedCents,
        reservedForPlansCents: allocatedToPlans,
        reservedByPlan: Map.unmodifiable(allocatedByPlan),
        dailyPacingEnabled: version.dailyPacingEnabled,
        dailyPaceCents: version.dailyPaceCents,
        incomeLinked: version.incomeLinked,
        incomeLinkedReferenceCents:
            version.incomeLinked &&
                version.direction == PlanDirection.outflow &&
                version.scope == BudgetScope.total &&
                committedIncomeCash > 0
            ? committedIncomeCash - committedOutflowCash
            : null,
        daysRemaining: daysRemaining,
        todayActualCents: todayActual,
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
  DateTime? at,
}) {
  if (!end.isAfter(start)) {
    throw ArgumentError.value(end, 'end', '区间终点必须晚于起点');
  }
  final rangeStart = DateTime(start.year, start.month, start.day);
  final rangeEnd = DateTime(end.year, end.month, end.day);
  final normalizedAt = at == null ? null : DateTime(at.year, at.month, at.day);
  final transferView = extractBudgetTransfers(evidence);
  final envelopes = <BudgetEnvelope>[];

  for (final plan in extractBudgetPlans(evidence)) {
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
      // 当前周期采用今天已生效的最新修订；历史周期保留期末前最后版本，
      // 未来周期则从周期起点取版本。
      final versionAt = at == null
          ? cursor.start
          : at.isBefore(cursor.start)
          ? cursor.start
          : at.isBefore(cursor.end)
          ? at
          : cursor.end.subtract(const Duration(microseconds: 1));
      final version = plan.versionAt(versionAt);
      final endDate = version.endDate;
      final active =
          beforeStop && (endDate == null || cursor.start.isBefore(endDate));
      if (active) {
        final totalDays = cursor.end.difference(cursor.start).inDays;
        final periodDays = totalDays > 0 ? totalDays : 1;
        // 今日可用只按今天到周期结束的剩余自然日折算；未来周期从满周期开始。
        final int daysRemaining;
        if (normalizedAt == null || normalizedAt.isBefore(cursor.start)) {
          daysRemaining = periodDays;
        } else if (normalizedAt.isBefore(cursor.end)) {
          final left = cursor.end.difference(normalizedAt).inDays;
          daysRemaining = left > 0 ? left : 1;
        } else {
          daysRemaining = 1;
        }
        final carriedCents = version.rolloverPolicy == BudgetRolloverPolicy.none
            ? 0
            : _carryBalanceFromPriorPeriods(
                plan: plan,
                at: cursor.start,
                ledger: ledger,
                policy: version.rolloverPolicy,
              );

        var actual = 0;
        var todayActual = 0;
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
          if (effect > 0 &&
              normalizedAt != null &&
              DateTime(
                    txn.occurredAt.year,
                    txn.occurredAt.month,
                    txn.occurredAt.day,
                  ) ==
                  normalizedAt) {
            todayActual += effect;
          }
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
            allocatedCents:
                version.allocatedCents +
                budgetTransferNetForPeriod(
                  transfers: transferView,
                  planId: plan.id,
                  start: cursor.start,
                  end: cursor.end,
                ),
            actualCents: actual,
            committedCents: committed,
            forecastCents: forecast,
            rolloverPolicy: version.rolloverPolicy,
            carriedCents: carriedCents,
            dailyPacingEnabled: version.dailyPacingEnabled,
            dailyPaceCents: version.dailyPaceCents,
            daysRemaining: daysRemaining,
            todayActualCents: todayActual,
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
  required BudgetRolloverPolicy policy,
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
        if (policy == BudgetRolloverPolicy.carryBoth || leftover > 0) {
          carry += leftover;
        }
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

List<BudgetPlan> extractBudgetPlans(Evidence evidence) {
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

/// 从证据里提取预算调拨单。结清/豁免只是改状态，
/// 本身不改变额度（反向转移另起一条 BudgetTransferAdded）。
BudgetTransferView extractBudgetTransfers(Evidence evidence) {
  final added = <String, BudgetTransferAdded>{};
  final settledAt = <String, DateTime>{};
  final settledBy = <String, String>{};
  final forgivenAt = <String, DateTime>{};
  for (final op in evidence.decisions) {
    switch (op) {
      case BudgetTransferAdded():
        added[op.transferId] = op;
      case BudgetTransferSettled():
        settledAt[op.transferId] = op.recordedAt;
        settledBy[op.transferId] = op.viaTransferId;
      case BudgetTransferForgiven():
        forgivenAt[op.transferId] = op.recordedAt;
      default:
        break;
    }
  }
  final records = <BudgetTransferRecord>[];
  for (final op in added.values) {
    var status = BudgetTransferStatus.open;
    DateTime? settled;
    String? via;
    DateTime? forgiven;
    if (settledAt.containsKey(op.transferId)) {
      status = BudgetTransferStatus.settled;
      settled = settledAt[op.transferId];
      via = settledBy[op.transferId];
    } else if (forgivenAt.containsKey(op.transferId)) {
      status = BudgetTransferStatus.forgiven;
      forgiven = forgivenAt[op.transferId];
    }
    if (op.semantics == BudgetTransferSemantics.transfer) {
      // transfer 语义没有 open 状态，只有记录本身。
      status = BudgetTransferStatus.settled;
    }
    records.add(
      BudgetTransferRecord(
        id: op.transferId,
        fromBudgetId: op.fromBudgetId,
        toBudgetId: op.toBudgetId,
        amountCents: op.amountCents,
        occurredAt: op.occurredAt,
        semantics: op.semantics,
        status: status,
        note: op.note,
        settledAt: settled,
        settledByTransferId: via,
        forgivenAt: forgiven,
      ),
    );
  }
  records.sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
  return BudgetTransferView(
    at: evidence.decisions.isEmpty ? null : evidence.decisions.last.recordedAt,
    transfers: List.unmodifiable(records),
  );
}

/// 汇总某条预算在 [start, end) 区间内从调拨中获得的净额度变化。
int budgetTransferNetForPeriod({
  required BudgetTransferView transfers,
  required String planId,
  required DateTime start,
  required DateTime end,
}) {
  var net = 0;
  for (final record in transfers.transfers) {
    if (record.occurredAt.isBefore(start)) continue;
    if (!record.occurredAt.isBefore(end)) continue;
    if (record.toBudgetId == planId) net += record.amountCents;
    if (record.fromBudgetId == planId) net -= record.amountCents;
  }
  return net;
}
