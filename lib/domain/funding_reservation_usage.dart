import 'funding_allocation_effects.dart';
import 'model/draft.dart';
import 'model/evidence.dart';
import 'model/funding_allocation.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'model/planning_view.dart';

/// 每个目标仍未花掉的现有资金预留。
///
/// 只有已经结算关联到目标成员、且确实从账户流出的付款才会消耗预留。
/// 没有关联的付款仍只减少账户余额，不会猜测它花掉了哪一笔预留。
Map<String, int> remainingFreeFundsReservations({
  required Evidence evidence,
  required LedgerView ledger,
  required PlanningView planning,
  required DateTime at,
}) {
  final active = effectiveFundingAllocationsAt(
    extractFundingAllocationStates(evidence.decisions),
    at,
  ).where((allocation) => allocation.source is FreeFundsSource);
  final totals = <String, int>{};
  final firstStart = <String, DateTime>{};
  for (final allocation in active) {
    totals[allocation.demandId] =
        (totals[allocation.demandId] ?? 0) + allocation.amountCents;
    final existing = firstStart[allocation.demandId];
    if (existing == null || allocation.startsOn.isBefore(existing)) {
      firstStart[allocation.demandId] = allocation.startsOn;
    }
  }
  if (totals.isEmpty) return const {};

  final activeLinks = <String, ({String flowId, String txnId, int cents})>{};
  for (final op in evidence.decisions) {
    switch (op) {
      case FutureFlowSettlementLinked(:final futureFlowId, :final txnId):
        activeLinks['$futureFlowId:$txnId'] = (
          flowId: futureFlowId,
          txnId: txnId,
          cents: op.amountCents,
        );
      case FutureFlowSettlementUnlinked(:final futureFlowId, :final txnId):
        activeLinks.remove('$futureFlowId:$txnId');
      default:
        break;
    }
  }
  final flowPlan = {
    for (final flow in planning.flows) flow.spec.id: flow.planId,
  };
  final txns = {
    for (final txn in ledger.txnsOf())
      if (txn.isEffective) txn.id: txn,
  };
  final end = DateTime(at.year, at.month, at.day + 1);
  final consumed = <String, int>{};
  for (final link in activeLinks.values) {
    final planId = flowPlan[link.flowId];
    final start = planId == null ? null : firstStart[planId];
    final txn = txns[link.txnId];
    if (planId == null ||
        start == null ||
        txn == null ||
        txn.direction != Direction.outflow ||
        txn.occurredAt.isBefore(start) ||
        !txn.occurredAt.isBefore(end)) {
      continue;
    }
    consumed[planId] = (consumed[planId] ?? 0) + link.cents;
  }

  return {
    for (final entry in totals.entries)
      entry.key: entry.value - (consumed[entry.key] ?? 0) < 0
          ? 0
          : entry.value - (consumed[entry.key] ?? 0),
  };
}
