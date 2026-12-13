import 'derive_budget.dart';
import 'model/budget.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/plan.dart';
import 'model/plan_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/rolling_forecast_view.dart';
import 'plan_effects.dart';

export 'model/rolling_forecast_view.dart';

const _openStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

/// 时间线上的一个事件。[tier] 决定它进「只算已承诺」还是「全部计入」档。
final class _Event {
  const _Event(
    this.at,
    this.id,
    this.cents,
    this.tier,
    this.kind, {
    this.planId,
  });

  final DateTime at;
  final String id;
  final int cents;
  final CommitmentKind tier;
  final _EventKind kind;

  /// 提前留存规划：外部专款与支出要在自己的留存槽里结算。
  final String? planId;

  bool get drawsFree => kind != _EventKind.externalIn && cents != 0;
}

enum _EventKind {
  /// 普通流出：支出、应付、非留存目标的支出成员。
  out,

  /// 留存目标成员的流出：先扣目标 slot，超出部分才扣自由池。
  slotOut,

  /// 普通流入：收入、应收（非留存目标成员）。
  inFlow,

  /// 留存目标成员的专款流入：净变化 0，全部锁入目标 slot。
  externalIn,

  /// 每月留存占位：从自由池转入目标 slot。
  saving,

  /// 转移的转出 / 转入腿，按账户是否在总现金池内生效。
  transferOut,
  transferIn,

  /// 日常预算剩余限额占位。
  budget,
}

/// 三条守恒下的滚动预测：
/// - 总现金池扣有效剩余留存得到自由现金池；
/// - 留存目标维护自己的 slot，专款与月留存锁入 slot、支出先扣 slot；
/// - 日常预算生成限额占位（有总支出预算时类目预算不叠加）；
/// - 两档最低值（已承诺 / 全部计入）与各规划可行性结论同一条时间线复算。
RollingForecastView deriveRollingForecast({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime now,
  required int days,
  required bool accountTrackingEnabled,
}) {
  if (days <= 0) throw ArgumentError.value(days, 'days', '滚动窗口必须大于 0');
  final today = DateTime(now.year, now.month, now.day);
  final windowEnd = DateTime(today.year, today.month, today.day + days);

  // ---- 现金池起点（5.1） --------------------------------------------
  final poolAccountIds = <String>{
    for (final account in ledger.accounts)
      if (!account.deleted &&
          account.countsAsAsset &&
          !account.isLiability &&
          !account.isInvestment)
        account.id,
  };
  var totalPool = 0;
  for (final accountId in poolAccountIds) {
    totalPool += ledger.balancesCents[accountId] ?? 0;
  }
  var reservedSaved = 0;
  final fundingById = <String, PlanFunding>{};
  for (final funding in planning.fundings) {
    fundingById[funding.planId] = funding;
    reservedSaved += funding.savedCents;
  }
  final freePool = totalPool - reservedSaved;
  final specById = {for (final plan in planning.plans) plan.id: plan.spec};

  // ---- 预算参与方（5.2 的 2、3 条） ----------------------------------
  final budgetPlans = extractBudgetPlans(evidence);
  final activeOutflowIds = <String>{};
  final totalOutflowIds = <String>{};
  for (final plan in budgetPlans) {
    if (today.isBefore(
      DateTime(
        plan.anchorDate.year,
        plan.anchorDate.month,
        plan.anchorDate.day,
      ),
    )) {
      continue;
    }
    final stop = plan.stoppedFrom;
    if (stop != null && !today.isBefore(stop)) continue;
    final version = plan.versionAt(today);
    if (version.direction != PlanDirection.outflow) continue;
    if (version.endDate != null && !today.isBefore(version.endDate!)) continue;
    activeOutflowIds.add(plan.id);
    if (version.scope == BudgetScope.total) totalOutflowIds.add(plan.id);
  }
  final defaultTotalOutflowId = totalOutflowIds.length == 1
      ? totalOutflowIds.single
      : null;
  final hasTotalOutflow = totalOutflowIds.isNotEmpty;
  String? assignedBudgetOf(PlanSpec spec) {
    final explicit = spec.fundedByBudgetId;
    if (explicit != null) {
      return activeOutflowIds.contains(explicit) ? explicit : null;
    }
    return defaultTotalOutflowId;
  }

  int reservedForPeriod(
    PlanFunding funding,
    BudgetPeriod period,
    BudgetPeriodUnit unit,
    int interval,
  ) {
    if (funding.monthlyContributionCents <= 0) return 0;
    final deadline = funding.deadline;
    final effectiveEnd = deadline == null
        ? null
        : (deadline.isBefore(today) ? today : deadline);
    if (!period.end.isAfter(funding.savingStart)) return 0;
    if (effectiveEnd != null && period.start.isAfter(effectiveEnd)) return 0;
    return scaleMonthlyToPeriod(
      funding.monthlyContributionCents,
      unit,
      interval,
    );
  }

  // ---- 预算限额占位 ---------------------------------------------------
  final currentEnvelopes = {
    for (final envelope in deriveBudgetView(
      evidence: evidence,
      ledger: ledger,
      planning: planning,
      at: now,
    ).envelopes)
      envelope.planId: envelope,
  };
  final events = <_Event>[];
  String budgetEventId(String planId, DateTime at) =>
      'budget:$planId@${at.toIso8601String()}';
  for (final plan in budgetPlans) {
    if (!activeOutflowIds.contains(plan.id)) continue;
    if (hasTotalOutflow && plan.versionAt(today).scope != BudgetScope.total) {
      continue;
    }
    var period = budgetPeriodContaining(
      plan.anchorDate,
      plan.period,
      today,
      interval: plan.periodInterval,
    );
    while (period.start.isBefore(windowEnd)) {
      final stop = plan.stoppedFrom;
      final version = plan.versionAt(period.start);
      final ended =
          version.endDate != null && !period.start.isBefore(version.endDate!);
      final stopped = stop != null && !period.start.isBefore(stop);
      final stillOutflow = version.direction == PlanDirection.outflow;
      if (!ended && !stopped && stillOutflow) {
        final reserved = [
          for (final funding in planning.fundings)
            if (specById[funding.planId] case final fundingSpec?
                when assignedBudgetOf(fundingSpec) == plan.id)
              reservedForPeriod(
                funding,
                period,
                plan.period,
                plan.periodInterval,
              ),
        ].fold(0, (sum, value) => sum + value);
        var placeholder = 0;
        final currentEnvelope = period.contains(today)
            ? currentEnvelopes[plan.id]
            : null;
        if (currentEnvelope != null) {
          final matched =
              currentEnvelope.committedCents + currentEnvelope.forecastCents;
          placeholder =
              currentEnvelope.spendableCents -
              currentEnvelope.actualCents -
              matched;
        } else {
          placeholder = version.allocatedCents - reserved;
        }
        if (placeholder > 0) {
          // 当期占位取今天；未来周期取周期首日。
          final anchor = period.start.isBefore(today) ? today : period.start;
          events.add(
            _Event(
              anchor,
              budgetEventId(plan.id, anchor),
              placeholder,
              CommitmentKind.committed,
              _EventKind.budget,
            ),
          );
        }
      }
      period = budgetPeriodContaining(
        plan.anchorDate,
        plan.period,
        period.end,
        interval: plan.periodInterval,
      );
    }
  }

  // ---- 月留存占位与成员事件 -------------------------------------------
  for (final funding in planning.fundings) {
    final monthly = funding.monthlyContributionCents;
    if (monthly <= 0) continue;
    var toSave = funding.dailyNeedCents;
    var anchor = funding.savingStart.isAfter(today)
        ? funding.savingStart
        : today;
    final deadline = funding.deadline;
    while (toSave > 0 && anchor.isBefore(windowEnd)) {
      if (deadline != null && anchor.isAfter(deadline)) break;
      final amount = monthly < toSave ? monthly : toSave;
      events.add(
        _Event(
          anchor,
          'saving:${funding.planId}@${anchor.toIso8601String()}',
          amount,
          CommitmentKind.discretionary,
          _EventKind.saving,
          planId: funding.planId,
        ),
      );
      toSave -= amount;
      anchor = DateTime(anchor.year, anchor.month + 1, 1);
    }
  }

  for (final flow in planning.flows) {
    if (!_openStates.contains(flow.state)) continue;
    final spec = flow.spec;
    final remaining = flow.remainingCents;
    if (remaining <= 0) continue;
    final firstDay = spec.expectedAt ?? spec.expectedWindow?.from;
    final lastDay = spec.expectedAt ?? spec.expectedWindow?.to;
    if (firstDay == null || lastDay == null) continue;
    final funding = flow.planId == null ? null : fundingById[flow.planId];
    final accumulates = funding != null;
    switch (spec.kind) {
      case PlanKind.expense || PlanKind.payable:
        final day = DateTime(firstDay.year, firstDay.month, firstDay.day);
        // 逾期期次在结清、跳过、取消之前照算：落点钳到今天。
        final at = day.isBefore(today) ? today : day;
        if (!at.isBefore(windowEnd)) break;
        events.add(
          _Event(
            at,
            'flow:${spec.id}',
            remaining,
            spec.commitment,
            accumulates ? _EventKind.slotOut : _EventKind.out,
            planId: flow.planId,
          ),
        );
      case PlanKind.income || PlanKind.receivable:
        final day = DateTime(lastDay.year, lastDay.month, lastDay.day);
        final at = day.isBefore(today) ? today : day;
        if (!at.isBefore(windowEnd)) break;
        events.add(
          _Event(
            at,
            'flow:${spec.id}',
            remaining,
            spec.commitment,
            accumulates ? _EventKind.externalIn : _EventKind.inFlow,
            planId: accumulates ? flow.planId : flow.planId,
          ),
        );
      case PlanKind.transfer:
        final outDay = DateTime(firstDay.year, firstDay.month, firstDay.day);
        final inDay = DateTime(lastDay.year, lastDay.month, lastDay.day);
        final outAt = outDay.isBefore(today) ? today : outDay;
        final inAt = inDay.isBefore(today) ? today : inDay;
        final fromInPool = poolAccountIds.contains(spec.fromAccountId);
        final toInPool = poolAccountIds.contains(spec.toAccountId);
        if (fromInPool && !outAt.isBefore(windowEnd)) {
          events.add(
            _Event(
              outAt,
              'flow:${spec.id}:out',
              remaining,
              spec.commitment,
              _EventKind.transferOut,
            ),
          );
        }
        if (toInPool && !inAt.isBefore(windowEnd)) {
          events.add(
            _Event(
              inAt,
              'flow:${spec.id}:in',
              remaining,
              spec.commitment,
              _EventKind.transferIn,
            ),
          );
        }
    }
  }

  // 同日先流出后流入，保证最低点保守；再按 id 稳定排序。
  events.sort((a, b) {
    final byDate = a.at.compareTo(b.at);
    if (byDate != 0) return byDate;
    final aOut = _isOutKind(a.kind) ? 0 : 1;
    final bOut = _isOutKind(b.kind) ? 0 : 1;
    if (aOut != bOut) return aOut - bOut;
    return a.id.compareTo(b.id);
  });

  // ---- 两档最低值（5.4） ---------------------------------------------
  final committedMin = _walkSeries(events, freePool, fundingById, (event) {
    final participating =
        event.kind == _EventKind.budget ||
        event.tier == CommitmentKind.committed;
    return participating;
  });
  final allInMin = _walkSeries(events, freePool, fundingById, (_) => true);

  var planMonthlySaving = 0;
  for (final funding in planning.fundings) {
    planMonthlySaving += funding.monthlyContributionCents;
  }

  var hasCommittedOut = false;
  var hasCommittedIn = false;
  for (final event in events) {
    if (event.tier != CommitmentKind.committed) continue;
    if (event.kind == _EventKind.externalIn) {
      hasCommittedIn = true;
    } else if (event.kind == _EventKind.inFlow ||
        event.kind == _EventKind.transferIn) {
      hasCommittedIn = true;
    } else if (event.drawsFree) {
      hasCommittedOut = true;
    }
  }

  // ---- 规划可行性结论（5.4） -----------------------------------------
  final conclusions = _concludePlans(
    events: events,
    freePool: freePool,
    fundingById: fundingById,
    committedMin: committedMin.cents,
    allInMin: allInMin.cents,
    specById: specById,
  );

  return RollingForecastView(
    from: today,
    to: windowEnd,
    accountTrackingEnabled: accountTrackingEnabled,
    totalPoolCents: totalPool,
    reservedSavedCents: reservedSaved,
    freePoolCents: freePool,
    committedMinCents: committedMin.cents,
    committedMinAt: committedMin.at,
    allInMinCents: allInMin.cents,
    allInMinAt: allInMin.at,
    planMonthlySavingCents: planMonthlySaving,
    incomeMissing: hasCommittedOut && !hasCommittedIn,
    conclusions: conclusions,
  );
}

bool _isOutKind(_EventKind kind) => switch (kind) {
  _EventKind.out ||
  _EventKind.slotOut ||
  _EventKind.saving ||
  _EventKind.transferOut ||
  _EventKind.budget => true,
  _EventKind.inFlow || _EventKind.externalIn || _EventKind.transferIn => false,
};

final class _SeriesPoint {
  const _SeriesPoint(this.cents, this.at);

  final int cents;
  final DateTime? at;
}

/// 沿时间线走一遍：slot 结算只在留存目标自己的事件之间生效。
_SeriesPoint _walkSeries(
  List<_Event> events,
  int freePool,
  Map<String, PlanFunding> fundingById,
  bool Function(_Event event) include,
) {
  final slots = <String, int>{
    for (final entry in fundingById.entries) entry.key: entry.value.savedCents,
  };
  var running = freePool;
  int? minCents;
  DateTime? minAt;
  for (final event in events) {
    if (!include(event)) continue;
    switch (event.kind) {
      case _EventKind.slotOut:
        final planId = event.planId!;
        final slot = slots[planId] ?? 0;
        final fromSlot = event.cents < slot ? event.cents : slot;
        slots[planId] = slot - fromSlot;
        final fromFree = event.cents - fromSlot;
        running -= fromFree;
      case _EventKind.externalIn:
        final planId = event.planId!;
        slots[planId] = (slots[planId] ?? 0) + event.cents;
      case _EventKind.saving:
        final planId = event.planId!;
        running -= event.cents;
        slots[planId] = (slots[planId] ?? 0) + event.cents;
      case _EventKind.out:
      case _EventKind.transferOut:
      case _EventKind.budget:
        running -= event.cents;
      case _EventKind.inFlow:
      case _EventKind.transferIn:
        running += event.cents;
    }
    if (minCents == null || running < minCents) {
      minCents = running;
      minAt = event.at;
    }
  }
  return _SeriesPoint(minCents ?? freePool, minAt);
}

List<PlanConclusion> _concludePlans({
  required List<_Event> events,
  required int freePool,
  required Map<String, PlanFunding> fundingById,
  required int committedMin,
  required int allInMin,
  required Map<String, PlanSpec> specById,
}) {
  final conclusions = <PlanConclusion>[];
  if (specById.isEmpty) return conclusions;
  final participating = <String>{};
  for (final event in events) {
    final planId = event.planId;
    if (planId == null) continue;
    final discretionaryOut =
        event.tier == CommitmentKind.discretionary &&
        (event.kind == _EventKind.out || event.kind == _EventKind.slotOut);
    if (discretionaryOut || event.kind == _EventKind.saving) {
      participating.add(planId);
    }
  }

  bool Function(_Event) ownEventsOf(String planId) =>
      (event) =>
          event.kind == _EventKind.budget ||
          event.tier == CommitmentKind.committed ||
          event.planId == planId;

  for (final planId in participating) {
    final spec = specById[planId];
    if (spec == null) continue;
    if (committedMin < 0) {
      conclusions.add(
        PlanConclusion(
          planId: planId,
          status: PlanFeasibility.baselineShortfall,
        ),
      );
      continue;
    }
    final single = _walkSeries(
      events,
      freePool,
      fundingById,
      ownEventsOf(planId),
    );
    if (single.cents < 0) {
      conclusions.add(
        PlanConclusion(
          planId: planId,
          status: PlanFeasibility.shortfall,
          shortfallCents: -single.cents,
          shortfallAt: single.at,
        ),
      );
    } else if (allInMin < 0) {
      conclusions.add(
        PlanConclusion(planId: planId, status: PlanFeasibility.conflict),
      );
    } else {
      conclusions.add(
        PlanConclusion(planId: planId, status: PlanFeasibility.feasible),
      );
    }
  }

  int severity(PlanFeasibility status) => switch (status) {
    PlanFeasibility.shortfall => 0,
    PlanFeasibility.conflict => 1,
    PlanFeasibility.baselineShortfall => 2,
    PlanFeasibility.feasible => 3,
  };
  conclusions.sort((a, b) {
    final bySeverity = severity(a.status).compareTo(severity(b.status));
    if (bySeverity != 0) return bySeverity;
    final priorityA = specById[a.planId]?.priority ?? PlanPriority.normal;
    final priorityB = specById[b.planId]?.priority ?? PlanPriority.normal;
    final byPriority = priorityB.index.compareTo(priorityA.index);
    if (byPriority != 0) return byPriority;
    return a.planId.compareTo(b.planId);
  });
  return conclusions;
}
