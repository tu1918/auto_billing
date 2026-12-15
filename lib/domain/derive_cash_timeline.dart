import 'dart:math' as math;

import 'derive_spending_guidance.dart';
import 'funding_reservation_usage.dart';
import 'model/budget_view.dart';
import 'model/cash_timeline.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';

FinancialTimeline deriveCashTimeline({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required BudgetView budget,
  required bool accountTrackingEnabled,
  required DateTime now,
  required DateTime end,
}) {
  final start = DateTime(now.year, now.month, now.day);
  final endDay = DateTime(end.year, end.month, end.day);
  if (!endDay.isAfter(start)) {
    throw ArgumentError('时间线终点必须晚于开始日');
  }
  final guidance = deriveSpendingGuidance(
    evidence: evidence,
    ledger: ledger,
    planning: planning,
    budget: budget,
    accountTrackingEnabled: accountTrackingEnabled,
    at: now,
  );
  final startingFunds = guidance.freeFunds.cents;
  var projected = startingFunds;
  final remainingReserved = remainingFreeFundsReservations(
    evidence: evidence,
    ledger: ledger,
    planning: planning,
    at: now,
  );
  final flowsByDay = <DateTime, List<FutureFlow>>{};
  for (final flow in planning.flows) {
    if (!_open.contains(flow.state)) continue;
    final scheduled = flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
    if (scheduled == null) continue;
    final day = DateTime(scheduled.year, scheduled.month, scheduled.day);
    if (!day.isBefore(start) && day.isBefore(endDay)) {
      (flowsByDay[day] ??= []).add(flow);
    }
  }

  final points = <FinancialTimelinePoint>[];
  var conditionalTotal = 0;
  for (
    var day = start;
    day.isBefore(endDay);
    day = DateTime(day.year, day.month, day.day + 1)
  ) {
    var conditional = 0;
    for (final flow in flowsByDay[day] ?? const <FutureFlow>[]) {
      final remaining = flow.remainingCents;
      switch (flow.spec.kind) {
        case PlanKind.expense || PlanKind.payable:
          final planId = flow.planId;
          final reserved = planId == null ? 0 : remainingReserved[planId] ?? 0;
          final covered = math.min(reserved, remaining);
          if (projected != null) projected -= remaining - covered;
          if (planId != null && reserved > 0) {
            remainingReserved[planId] = reserved - covered;
          }
        case PlanKind.income:
          if (projected != null) projected += remaining;
        case PlanKind.receivable:
          conditional += remaining;
        case PlanKind.transfer:
          break;
      }
    }
    conditionalTotal += conditional;
    points.add(
      FinancialTimelinePoint(
        date: day,
        freeFundsCents: startingFunds,
        projectedFundsCents: projected,
        conditionalChangeCents: conditional,
      ),
    );
  }
  return FinancialTimeline(
    points: List.unmodifiable(points),
    conditionalIncomeCents: conditionalTotal,
  );
}

const _open = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};
