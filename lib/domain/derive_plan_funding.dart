import 'dart:math' as math;

import 'derive_plan_budget.dart';
import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan_budget.dart';
import 'model/plan_funding.dart';

final class PlanFundingNeedProgress {
  const PlanFundingNeedProgress({
    required this.need,
    required this.paidCents,
    required this.reservedCents,
    required this.conditionalIncomeCents,
  });

  final PlanFundingNeed need;
  final int paidCents;
  final int reservedCents;
  final int conditionalIncomeCents;

  int get confirmedGapCents =>
      math.max(0, need.amountCents - paidCents - reservedCents);

  int get unbackedGapCents => math.max(
    0,
    need.amountCents - paidCents - reservedCents - conditionalIncomeCents,
  );
}

final class PlanFundingView {
  PlanFundingView({
    required Map<String, PlanFundingNeed> needs,
    required Map<String, AccountFundReservation> reservations,
    required Map<String, int> releasedByReservation,
    required Map<String, int> consumedByReservation,
    required Map<String, IncomeFundingCoverage> coverages,
    required Set<String> withdrawnCoverages,
    required List<PlanSettlementConfirmed> settlements,
    this._tree,
  }) : _needs = Map.unmodifiable(needs),
       _reservations = Map.unmodifiable(reservations),
       _releasedByReservation = Map.unmodifiable(releasedByReservation),
       _consumedByReservation = Map.unmodifiable(consumedByReservation),
       _coverages = Map.unmodifiable(coverages),
       _withdrawnCoverages = Set.unmodifiable(withdrawnCoverages),
       _settlements = List.unmodifiable(settlements);

  final Map<String, PlanFundingNeed> _needs;
  final Map<String, AccountFundReservation> _reservations;
  final Map<String, int> _releasedByReservation;
  final Map<String, int> _consumedByReservation;
  final Map<String, IncomeFundingCoverage> _coverages;
  final Set<String> _withdrawnCoverages;
  final List<PlanSettlementConfirmed> _settlements;

  /// 只在补算旧结算（没有路径快照）的祖先时使用。
  final PlanBudgetView? _tree;

  Iterable<PlanFundingNeed> get needs => _needs.values;
  Iterable<AccountFundReservation> get reservations => _reservations.values;
  Iterable<IncomeFundingCoverage> get coverages => _coverages.values;
  List<PlanSettlementConfirmed> get settlements => _settlements;

  PlanFundingNeed? needById(String id) => _needs[id];
  AccountFundReservation? reservationById(String id) => _reservations[id];

  int remainingReservation(String reservationId) {
    final reservation = _reservations[reservationId];
    if (reservation == null) return 0;
    return math.max(
      0,
      reservation.amountCents -
          (_releasedByReservation[reservationId] ?? 0) -
          (_consumedByReservation[reservationId] ?? 0),
    );
  }

  int reservedFromAccount(String accountId) => _reservations.values
      .where((reservation) => reservation.accountId == accountId)
      .fold(
        0,
        (sum, reservation) => sum + remainingReservation(reservation.id),
      );

  int usableBalance(String accountId, int ledgerBalanceCents) =>
      math.max(0, ledgerBalanceCents - reservedFromAccount(accountId));

  bool isCoverageActive(String coverageId) =>
      !_withdrawnCoverages.contains(coverageId);

  PlanFundingNeedProgress progressOf(String needId) {
    final need = _needs[needId];
    if (need == null) throw ArgumentError.value(needId, 'needId', '资金需求不存在');
    final paid = _settlements
        .where(
          (settlement) =>
              settlement.needId == needId &&
              settlement.kind == PlanSettlementKind.expensePaid,
        )
        .fold(0, (sum, settlement) => sum + settlement.amountCents);
    final reserved = _reservations.values
        .where((reservation) => reservation.needId == needId)
        .fold(
          0,
          (sum, reservation) => sum + remainingReservation(reservation.id),
        );
    final conditional = _coverages.values
        .where(
          (coverage) =>
              coverage.needId == needId &&
              !_withdrawnCoverages.contains(coverage.id),
        )
        .fold(0, (sum, coverage) => sum + coverage.amountCents);
    return PlanFundingNeedProgress(
      need: need,
      paidCents: paid,
      reservedCents: reserved,
      conditionalIncomeCents: conditional,
    );
  }

  int confirmedCoverageForNeed(String needId) {
    final progress = progressOf(needId);
    return progress.paidCents + progress.reservedCents;
  }

  int activeIncomeCoverageOfNode(String inflowNodeId) => _coverages.values
      .where(
        (coverage) =>
            coverage.inflowNodeId == inflowNodeId &&
            !_withdrawnCoverages.contains(coverage.id),
      )
      .fold(0, (sum, coverage) => sum + coverage.amountCents);

  /// 这笔结算是否经过 [nodeId]：节点自己，或它的任意后代。
  bool settlementTouches(PlanSettlementConfirmed settlement, String nodeId) {
    if (settlement.path.isNotEmpty) return settlement.path.contains(nodeId);
    final tree = _tree;
    if (tree == null) return settlement.nodeId == nodeId;
    return planSettlementPath(tree, settlement.nodeId).contains(nodeId);
  }

  /// 路径上经过 [nodeId] 的全部结算。
  Iterable<PlanSettlementConfirmed> settlementsOf(String nodeId) =>
      _settlements.where((settlement) => settlementTouches(settlement, nodeId));

  int actualReceivedByNode(String nodeId) => settlementsOf(nodeId)
      .where(
        (settlement) => settlement.kind == PlanSettlementKind.incomeReceived,
      )
      .fold(0, (sum, settlement) => sum + settlement.amountCents);

  int actualPaidByNode(String nodeId) => settlementsOf(nodeId)
      .where((settlement) => settlement.kind == PlanSettlementKind.expensePaid)
      .fold(0, (sum, settlement) => sum + settlement.amountCents);

  /// 真实收支归属到节点后的有符号净额：收入为正，支出为负。
  ///
  /// 方向不要求与节点一致：
  /// - 支出关联收入计划时，负值占用收入计划的预算；
  /// - 收入关联支出计划时，正值扩充支出计划的可用额度。
  int netSettledByNode(String nodeId) =>
      actualReceivedByNode(nodeId) - actualPaidByNode(nodeId);
}

PlanFundingView derivePlanFundingView(Evidence evidence) {
  final needs = <String, PlanFundingNeed>{};
  final reservations = <String, AccountFundReservation>{};
  final released = <String, int>{};
  final consumed = <String, int>{};
  final coverages = <String, IncomeFundingCoverage>{};
  final withdrawn = <String>{};
  final settlements = <PlanSettlementConfirmed>[];
  final revokedSettlements = <String>{};
  final deletedTxns = <String>{};

  for (final op in evidence.decisions) {
    switch (op) {
      case PlanFundingNeedCreated(:final need):
        needs[need.id] = need;
      case AccountFundsReserved(:final reservation):
        reservations[reservation.id] = reservation;
      case AccountFundsReleasedOp(:final release):
        released.update(
          release.reservationId,
          (value) => value + release.amountCents,
          ifAbsent: () => release.amountCents,
        );
      case IncomeCoverageAdded(:final coverage):
        coverages[coverage.id] = coverage;
      case IncomeCoverageWithdrawn(:final coverageId):
        withdrawn.add(coverageId);
      case PlanFundingSettlementConfirmed(:final settlement):
        settlements.add(settlement);
      case PlanFundingSettlementRevoked(:final settlementId):
        revokedSettlements.add(settlementId);
      case TxnDeleted(:final txnId):
        deletedTxns.add(txnId);
      case TxnRestored(:final txnId):
        deletedTxns.remove(txnId);
      default:
        break;
    }
  }
  settlements.removeWhere(
    (settlement) =>
        revokedSettlements.contains(settlement.id) ||
        (settlement.ledgerTxnId.isNotEmpty &&
            deletedTxns.contains(settlement.ledgerTxnId)),
  );
  for (final settlement in settlements) {
    final reservationId = settlement.reservationId;
    if (reservationId == null) continue;
    consumed.update(
      reservationId,
      (value) => value + settlement.amountCents,
      ifAbsent: () => settlement.amountCents,
    );
  }
  // 旧结算没有路径快照，读侧要按当前树补出祖先；全部带路径时不必推导整棵树。
  final hasPathless = settlements.any((settlement) => settlement.path.isEmpty);
  return PlanFundingView(
    needs: needs,
    reservations: reservations,
    releasedByReservation: released,
    consumedByReservation: consumed,
    coverages: coverages,
    withdrawnCoverages: withdrawn,
    settlements: settlements,
    tree: hasPathless ? derivePlanBudgetView(evidence) : null,
  );
}
