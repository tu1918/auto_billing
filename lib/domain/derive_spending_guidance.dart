import 'dart:math' as math;

import 'funding_allocation_effects.dart';
import 'model/budget.dart';
import 'model/budget_view.dart';
import 'model/evidence.dart';
import 'model/funding_allocation.dart';
import 'model/ledger_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/spending_guidance.dart';

SpendingGuidance deriveSpendingGuidance({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required BudgetView budget,
  required bool accountTrackingEnabled,
  required DateTime at,
}) {
  final expenses = budget.envelopes
      .where((envelope) => envelope.direction == PlanDirection.outflow)
      .toList();
  final totals = expenses
      .where((envelope) => envelope.scope == BudgetScope.total)
      .toList();
  final totalEnvelope = totals.firstOrNull;
  final totalAllowance = totalEnvelope == null
      ? const GuidanceValue.unlimited()
      : GuidanceValue.value(math.max(0, totalEnvelope.spendableAvailableCents));
  final categories = <String, GuidanceValue>{};
  for (final envelope in expenses) {
    final categoryId = envelope.categoryId;
    if (envelope.scope != BudgetScope.category || categoryId == null) continue;
    categories[categoryId] = GuidanceValue.value(
      math.max(0, envelope.spendableAvailableCents),
    );
  }

  final GuidanceValue freeFunds;
  if (!accountTrackingEnabled) {
    freeFunds = const GuidanceValue.unknown();
  } else {
    final saved = planning.fundings.fold<int>(
      0,
      (sum, funding) => sum + funding.savedCents,
    );
    final allocations =
        effectiveFundingAllocationsAt(
          extractFundingAllocationStates(evidence.decisions),
          at,
        ).fold<int>(
          0,
          (sum, allocation) => allocation.source is FreeFundsSource
              ? sum + allocation.amountCents
              : sum,
        );
    freeFunds = GuidanceValue.value(
      math.max(0, ledger.assetsCents - saved - allocations),
    );
  }

  final usableNow = switch ((freeFunds.state, totalAllowance.state)) {
    (GuidanceValueState.unknown, _) => const GuidanceValue.unknown(),
    (GuidanceValueState.value, GuidanceValueState.unlimited) => freeFunds,
    (GuidanceValueState.value, GuidanceValueState.value) => GuidanceValue.value(
      math.min(freeFunds.cents!, totalAllowance.cents!),
    ),
    _ => const GuidanceValue.unknown(),
  };

  return SpendingGuidance(
    period: totalEnvelope?.period == null
        ? null
        : BudgetPeriod(
            start: totalEnvelope!.periodStart,
            end: totalEnvelope.periodEnd,
          ),
    totalAllowance: totalAllowance,
    categories: Map.unmodifiable(categories),
    freeFunds: freeFunds,
    usableNow: usableNow,
  );
}
