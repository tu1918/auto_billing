import 'dart:math' as math;

import '../model/draft.dart';
import '../model/ledger_view.dart';
import '../model/planning.dart';

final class SettlementCandidate {
  const SettlementCandidate({
    required this.txn,
    required this.sameAccount,
    required this.sameAmount,
    required this.dayDistance,
  });

  final Txn txn;
  final bool sameAccount;
  final bool sameAmount;
  final int dayDistance;
}

List<SettlementCandidate> settlementCandidates({
  required FutureFlow flow,
  required Iterable<Txn> txns,
}) {
  final expectedAt = flow.spec.expectedAt ?? flow.spec.expectedWindow?.from;
  if (expectedAt == null) return const [];

  final expectedDirection = flow.spec.direction == PlanDirection.inflow
      ? Direction.inflow
      : Direction.outflow;
  final expectedCents = flow.spec.amount.expectedCents;
  final tolerance = math.max(10000, expectedCents * 5 ~/ 100);
  final candidates = <SettlementCandidate>[];

  for (final txn in txns) {
    if (!txn.isEffective || txn.direction != expectedDirection) continue;
    final sameAccount =
        flow.spec.accountId == null || flow.spec.accountId == txn.accountId;
    if (!sameAccount) continue;
    final dayDistance = _naturalDayDistance(expectedAt, txn.occurredAt);
    if (dayDistance > 3) continue;
    final difference = (txn.amountCents - expectedCents).abs();
    if (difference > tolerance) continue;
    candidates.add(
      SettlementCandidate(
        txn: txn,
        sameAccount: sameAccount,
        sameAmount: difference == 0,
        dayDistance: dayDistance,
      ),
    );
  }

  candidates.sort((a, b) {
    if (a.sameAmount != b.sameAmount) return a.sameAmount ? -1 : 1;
    final aRelated = _related(flow, a.txn);
    final bRelated = _related(flow, b.txn);
    if (aRelated != bRelated) return aRelated ? -1 : 1;
    final byDistance = a.dayDistance.compareTo(b.dayDistance);
    if (byDistance != 0) return byDistance;
    final byTime = a.txn.occurredAt.compareTo(b.txn.occurredAt);
    return byTime != 0 ? byTime : a.txn.id.compareTo(b.txn.id);
  });
  return List.unmodifiable(candidates);
}

int _naturalDayDistance(DateTime a, DateTime b) {
  final dayA = DateTime(a.year, a.month, a.day);
  final dayB = DateTime(b.year, b.month, b.day);
  return dayA.difference(dayB).inDays.abs();
}

bool _related(FutureFlow flow, Txn txn) {
  final planText = '${flow.spec.title} ${flow.spec.counterparty}'.trim();
  final txnTitle = txn.displayTitle.trim();
  final txnText = '$txnTitle ${txn.description} ${txn.counterparty}'.trim();
  if (planText.isEmpty || txnText.isEmpty) return false;
  return (txnTitle.isNotEmpty && planText.contains(txnTitle)) ||
      txnText.contains(flow.spec.title) ||
      (flow.spec.counterparty.isNotEmpty &&
          txnText.contains(flow.spec.counterparty));
}
