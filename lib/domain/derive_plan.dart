// lib/domain/derive_plan.dart
import 'model/category.dart';
import 'model/ledger_view.dart';
import 'model/plan.dart';
import 'model/plan_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'plan_effects.dart';

const _openStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

const _inactiveStates = {
  FutureFlowState.skipped,
  FutureFlowState.cancelled,
  FutureFlowState.superseded,
};

PlanView derivePlanView({
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime now,
}) {
  final all = <PlanSummary>[];
  for (final plan in planning.plans) {
    final id = plan.id;
    final spec = plan.spec;
    final settled = planning.settledByPlan[id] ?? const PlanSettledTotals();

    var openIn = 0;
    var openOut = 0;
    var openExpense = 0;
    var openIncome = 0;
    var openTransfer = 0;
    var openRepayment = 0;
    DateTime? earliest;
    DateTime? latest;
    final openDirect = <String>[];
    final openRules = <String>{};
    final curveEvents = <_NetEvent>[];

    for (final flow in planning.flows) {
      if (flow.planId != id || _inactiveStates.contains(flow.state)) continue;
      final first = flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
      final last =
          flow.spec.expectedWindow?.to.subtract(const Duration(days: 1)) ??
          flow.spec.expectedAt;
      final firstDay = first == null
          ? null
          : DateTime(first.year, first.month, first.day);
      final lastDay = last == null
          ? null
          : DateTime(last.year, last.month, last.day);
      if (firstDay != null &&
          (earliest == null || firstDay.isBefore(earliest))) {
        earliest = firstDay;
      }
      if (lastDay != null && (latest == null || lastDay.isAfter(latest))) {
        latest = lastDay;
      }

      // 规划净额曲线：涵盖未结与已结成员，按保守落点（流出首日、流入末日）。
      final effectiveCents = flow.settledCents + flow.remainingCents;
      if (effectiveCents > 0) {
        final totalCash = planCashEffects(
          targetDirection: spec.targetDirection,
          kind: flow.spec.kind,
          cents: effectiveCents,
        );
        if (totalCash.outCents > 0 && firstDay != null) {
          curveEvents.add(
            _NetEvent(firstDay, -totalCash.outCents, flow.spec.id),
          );
        }
        if (totalCash.inCents > 0 && lastDay != null) {
          curveEvents.add(_NetEvent(lastDay, totalCash.inCents, flow.spec.id));
        }
      }

      if (!_openStates.contains(flow.state)) continue;
      if (flow.spec.sourceRuleId != null) {
        openRules.add(flow.spec.sourceRuleId!);
      } else {
        openDirect.add(flow.spec.id);
      }
      final remaining = flow.remainingCents;
      if (remaining <= 0) continue;
      final cash = planCashEffects(
        targetDirection: spec.targetDirection,
        kind: flow.spec.kind,
        cents: remaining,
      );
      openIn += cash.inCents;
      openOut += cash.outCents;
      final effects = plannedFlowEffects(flow.spec, remaining);
      openExpense += effects.expenseCents;
      openIncome += effects.incomeCents;
      openTransfer += effects.transferCents;
      openRepayment += effects.repaymentCents;
    }

    final collected = _collectedExpense(
      spec: spec,
      ledger: ledger,
      settledTxnIds: planning.settledTxnIds,
    );
    final rawSaved = planning.savedByPlan[id] ?? 0;
    final referenced = planning.referencedPlans.contains(id);
    final hidden = plan.closed && !referenced && rawSaved == 0;

    all.add(
      PlanSummary(
        plan: plan,
        phase: plan.phaseAt(now),
        effectiveStartAt: spec.startAt ?? earliest,
        effectiveEndAt: spec.endAt ?? latest,
        settled: settled,
        openInCents: openIn,
        openOutCents: openOut,
        openExpenseCents: openExpense,
        openIncomeCents: openIncome,
        openTransferCents: openTransfer,
        openRepaymentCents: openRepayment,
        netCurve: _netCurve(curveEvents),
        funding: planning.fundingOf(id),
        collectedExpenseCents: collected,
        openDirectFlowIds: List.unmodifiable(openDirect),
        openRuleIds: List.unmodifiable(openRules.toList()..sort()),
        hidden: hidden,
      ),
    );
  }

  final visible = [
    for (final item in all)
      if (!item.hidden) item,
  ]..sort(_compareSummary);

  return PlanView(
    summaries: List.unmodifiable(visible),
    allSummaries: List.unmodifiable(all),
  );
}

int _collectedExpense({
  required PlanSpec spec,
  required LedgerView ledger,
  required Set<String> settledTxnIds,
}) {
  if (spec.collect == PlanCollect.none) return 0;
  final start = spec.startAt;
  final end = spec.endAt;
  if (start == null || end == null) return 0;
  final endExclusive = DateTime(end.year, end.month, end.day + 1);
  var total = 0;
  for (final txn in ledger.txnsOf()) {
    if (!txn.isEffective || settledTxnIds.contains(txn.id)) continue;
    if (txn.occurredAt.isBefore(start) ||
        !txn.occurredAt.isBefore(endExclusive)) {
      continue;
    }
    if (spec.collect == PlanCollect.category &&
        !_matchesCategory(
          ledger.categories,
          txn.categoryId,
          spec.collectCategoryId,
        )) {
      continue;
    }
    final expense = txn.effects.economicExpenseCents;
    if (expense > 0) total += expense;
  }
  return total;
}

bool _matchesCategory(CategoryTree tree, String? actualId, String? targetId) {
  if (actualId == null || targetId == null) return false;
  var current = tree.byId(actualId);
  final seen = <String>{};
  while (current != null && seen.add(current.id)) {
    if (current.id == targetId) return true;
    current = tree.byId(current.parentId);
  }
  return false;
}

PlanNetCurve? _netCurve(List<_NetEvent> events) {
  if (events.isEmpty) return null;
  events.sort((a, b) {
    final byDate = a.at.compareTo(b.at);
    if (byDate != 0) return byDate;
    // 同日流出排在流入之前，保证最低点保守。
    if ((a.deltaCents < 0) != (b.deltaCents < 0)) {
      return a.deltaCents < 0 ? -1 : 1;
    }
    return a.id.compareTo(b.id);
  });
  var running = 0;
  int? minCents;
  DateTime? minAt;
  for (final event in events) {
    running += event.deltaCents;
    if (minCents == null || running < minCents) {
      minCents = running;
      minAt = event.at;
    }
  }
  return PlanNetCurve(minCents: minCents!, minAt: minAt!, endingCents: running);
}

int _compareSummary(PlanSummary a, PlanSummary b) {
  final order = _phaseRank(a.phase).compareTo(_phaseRank(b.phase));
  if (order != 0) return order;
  final aEnd = a.effectiveEndAt;
  final bEnd = b.effectiveEndAt;
  if (aEnd != null && bEnd != null) {
    final byEnd = aEnd.compareTo(bEnd);
    if (byEnd != 0) return byEnd;
  } else if (aEnd != null || bEnd != null) {
    return aEnd != null ? -1 : 1;
  }
  return a.plan.id.compareTo(b.plan.id);
}

int _phaseRank(PlanPhase phase) => switch (phase) {
  PlanPhase.active => 0,
  PlanPhase.paused => 1,
  PlanPhase.expired => 2,
  PlanPhase.upcoming => 3,
  PlanPhase.closed => 4,
};

final class _NetEvent {
  const _NetEvent(this.at, this.deltaCents, this.id);

  final DateTime at;
  final int deltaCents;
  final String id;
}
